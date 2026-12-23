import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../../products/data/models/product_model.dart';

/// Raw dual-output prediction from MobileNetV2 (`probs[1000]` + `embedding[1280]`).
class VisualSearchModelOutput {
  const VisualSearchModelOutput({
    required this.probabilities,
    required this.embedding,
  });

  final List<double> probabilities;
  final List<double> embedding;
}

/// Single Top-K recognition result mapped to ReMarket marketplace semantics.
class VisualSearchCandidate {
  const VisualSearchCandidate({
    required this.rawLabel,
    required this.confidence,
    required this.displayNameVi,
    required this.searchKeyword,
    required this.categorySlug,
    required this.categoryLabelVi,
  });

  final String rawLabel;
  final double confidence;
  final String displayNameVi;
  final String searchKeyword;
  final String categorySlug;
  final String categoryLabelVi;

  int get confidencePercent => (confidence * 100).clamp(0, 100).round();
}

/// Complete on-device Visual Search inference result (labels + 1280-D L2 embedding).
class VisualSearchResult {
  const VisualSearchResult({
    required this.candidates,
    required this.inferenceTimeMs,
    this.embedding = const <double>[],
    this.imageBytes,
    this.isSupportedPlatform = true,
    this.unsupportedMessage,
  });

  final List<VisualSearchCandidate> candidates;
  final int inferenceTimeMs;
  final List<double> embedding;
  final Uint8List? imageBytes;
  final bool isSupportedPlatform;
  final String? unsupportedMessage;

  VisualSearchCandidate? get topPrediction =>
      candidates.isNotEmpty ? candidates.first : null;

  bool get hasEmbedding => embedding.length == 1280;
}

/// Matched product ranked by Hybrid Visual Similarity (Embedding Cosine + Keyword).
class VisualSimilarityMatch {
  const VisualSimilarityMatch({
    required this.product,
    required this.similarity,
    required this.hybridScore,
    this.keywordMatched = false,
  });

  final ProductModel product;
  final double similarity;
  final double hybridScore;
  final bool keywordMatched;

  int get similarityPercent => (similarity * 100).clamp(0, 100).round();
}

/// Pure-Dart Cosine Similarity helper for on-device / offline embedding matching.
abstract final class VisualSimilarityMath {
  static double cosineSimilarity(List<double> a, List<double> b) {
    if (a.isEmpty || a.length != b.length) return 0.0;
    var dot = 0.0;
    var normA = 0.0;
    var normB = 0.0;
    for (var i = 0; i < a.length; i++) {
      final va = a[i];
      final vb = b[i];
      dot += va * vb;
      normA += va * va;
      normB += vb * vb;
    }
    if (normA <= 1e-12 || normB <= 1e-12) return 0.0;
    final sim = dot / (math.sqrt(normA) * math.sqrt(normB));
    return sim.clamp(-1.0, 1.0);
  }

  /// Ranks cached products locally using cached embeddings + Top-K keyword fallback.
  static List<VisualSimilarityMatch> rankLocally({
    required List<ProductModel> products,
    required List<double> queryEmbedding,
    required Map<String, List<double>> cachedEmbeddings,
    List<String> keywords = const <String>[],
    double minSimilarity = 0.15,
  }) {
    final cleanedKeywords = keywords
        .map((k) => k.trim().toLowerCase())
        .where((k) => k.isNotEmpty)
        .toList(growable: false);

    final matches = <VisualSimilarityMatch>[];
    for (final product in products) {
      final prodEmb = cachedEmbeddings[product.id];
      final sim = (prodEmb != null && queryEmbedding.isNotEmpty)
          ? cosineSimilarity(queryEmbedding, prodEmb)
          : 0.0;

      final blob =
          '${product.title} ${product.description} ${product.tags.join(' ')}'
              .toLowerCase();
      final kwMatch = cleanedKeywords.any(blob.contains);
      final hybrid = sim + (kwMatch ? 0.12 : 0.0);

      if (sim >= minSimilarity || kwMatch) {
        matches.add(
          VisualSimilarityMatch(
            product: product,
            similarity: sim.clamp(0.0, 1.0),
            hybridScore: hybrid,
            keywordMatched: kwMatch,
          ),
        );
      }
    }

    matches.sort((a, b) => b.hybridScore.compareTo(a.hybridScore));
    return matches;
  }
}

class _MappedLabelRule {
  const _MappedLabelRule({
    required this.patterns,
    required this.displayNameVi,
    required this.searchKeyword,
    required this.categorySlug,
    required this.categoryLabelVi,
  });

  final List<String> patterns;
  final String displayNameVi;
  final String searchKeyword;
  final String categorySlug;
  final String categoryLabelVi;
}

/// Maps ImageNet-1K class labels from `visual_search_labels.txt` to
/// Vietnamese ReMarket product names, search keywords, and category slugs.
abstract final class VisualSearchLabelMapper {
  static const List<_MappedLabelRule> _rules = <_MappedLabelRule>[
    // Computers & Accessories
    _MappedLabelRule(
      patterns: <String>['laptop', 'notebook'],
      displayNameVi: 'Laptop / Máy tính xách tay',
      searchKeyword: 'laptop',
      categorySlug: 'computers-accessories',
      categoryLabelVi: 'Máy tính & Phụ kiện',
    ),
    _MappedLabelRule(
      patterns: <String>['desktop computer', 'personal computer'],
      displayNameVi: 'Máy tính để bàn / PC',
      searchKeyword: 'máy tính',
      categorySlug: 'computers-accessories',
      categoryLabelVi: 'Máy tính & Phụ kiện',
    ),
    _MappedLabelRule(
      patterns: <String>['computer keyboard', 'typewriter keyboard', 'space bar'],
      displayNameVi: 'Bàn phím máy tính',
      searchKeyword: 'bàn phím',
      categorySlug: 'computers-accessories',
      categoryLabelVi: 'Máy tính & Phụ kiện',
    ),
    _MappedLabelRule(
      patterns: <String>['mouse'],
      displayNameVi: 'Chuột máy tính',
      searchKeyword: 'chuột',
      categorySlug: 'computers-accessories',
      categoryLabelVi: 'Máy tính & Phụ kiện',
    ),
    _MappedLabelRule(
      patterns: <String>['monitor', 'screen', 'television', 'crt'],
      displayNameVi: 'Màn hình máy tính',
      searchKeyword: 'màn hình',
      categorySlug: 'computers-accessories',
      categoryLabelVi: 'Máy tính & Phụ kiện',
    ),
    _MappedLabelRule(
      patterns: <String>['printer', 'modem', 'hard disc', 'joystick', 'web site'],
      displayNameVi: 'Thiết bị ngoại vi máy tính',
      searchKeyword: 'phụ kiện',
      categorySlug: 'computers-accessories',
      categoryLabelVi: 'Máy tính & Phụ kiện',
    ),

    // Phones & Tablets
    _MappedLabelRule(
      patterns: <String>['cellular telephone', 'cellphone', 'smartphone', 'dial telephone', 'pay-phone'],
      displayNameVi: 'Điện thoại thông minh',
      searchKeyword: 'điện thoại',
      categorySlug: 'phones-tablets',
      categoryLabelVi: 'Điện thoại & Máy tính bảng',
    ),
    _MappedLabelRule(
      patterns: <String>['ipod', 'hand-held computer'],
      displayNameVi: 'Máy tính bảng / Thiết bị cầm tay',
      searchKeyword: 'ipad',
      categorySlug: 'phones-tablets',
      categoryLabelVi: 'Điện thoại & Máy tính bảng',
    ),

    // Electronics
    _MappedLabelRule(
      patterns: <String>['headphone', 'earphone', 'headset'],
      displayNameVi: 'Tai nghe',
      searchKeyword: 'tai nghe',
      categorySlug: 'electronics',
      categoryLabelVi: 'Đồ điện tử',
    ),
    _MappedLabelRule(
      patterns: <String>['loudspeaker', 'speaker', 'microphone', 'cassette player', 'cd player', 'radio', 'tape player'],
      displayNameVi: 'Loa / Thiết bị âm thanh',
      searchKeyword: 'loa',
      categorySlug: 'electronics',
      categoryLabelVi: 'Đồ điện tử',
    ),
    _MappedLabelRule(
      patterns: <String>['reflex camera', 'polaroid camera', 'digital watch', 'projector'],
      displayNameVi: 'Máy ảnh / Thiết bị điện tử',
      searchKeyword: 'máy ảnh',
      categorySlug: 'electronics',
      categoryLabelVi: 'Đồ điện tử',
    ),
    _MappedLabelRule(
      patterns: <String>['remote control', 'switch', 'electric'],
      displayNameVi: 'Phụ kiện điện tử',
      searchKeyword: 'điện tử',
      categorySlug: 'electronics',
      categoryLabelVi: 'Đồ điện tử',
    ),

    // Books & Stationery
    _MappedLabelRule(
      patterns: <String>['book jacket', 'comic book', 'bookcase', 'binder', 'notebook'],
      displayNameVi: 'Sách / Giáo trình',
      searchKeyword: 'sách',
      categorySlug: 'books',
      categoryLabelVi: 'Sách & Giáo trình',
    ),
    _MappedLabelRule(
      patterns: <String>['fountain pen', 'ballpoint', 'pencil', 'eraser', 'rule'],
      displayNameVi: 'Văn phòng phẩm / Dụng cụ học tập',
      searchKeyword: 'giáo trình',
      categorySlug: 'books',
      categoryLabelVi: 'Sách & Giáo trình',
    ),

    // Fashion
    _MappedLabelRule(
      patterns: <String>['backpack'],
      displayNameVi: 'Balo / Túi đựng laptop',
      searchKeyword: 'balo',
      categorySlug: 'fashion',
      categoryLabelVi: 'Quần áo & Thời trang',
    ),
    _MappedLabelRule(
      patterns: <String>['running shoe', 'sneaker', 'loafer', 'sandal', 'clog', 'cowboy boot'],
      displayNameVi: 'Giày thể thao / Giày dép',
      searchKeyword: 'giày',
      categorySlug: 'fashion',
      categoryLabelVi: 'Quần áo & Thời trang',
    ),
    _MappedLabelRule(
      patterns: <String>['sweatshirt', 'jersey', 'cardigan', 'trench coat', 'jacket', 'jean', 'suit', 'polo'],
      displayNameVi: 'Áo khoác / Thời trang',
      searchKeyword: 'áo',
      categorySlug: 'fashion',
      categoryLabelVi: 'Quần áo & Thời trang',
    ),
    _MappedLabelRule(
      patterns: <String>['sunglasses', 'sunglass', 'wristwatch', 'analog watch', 'handbag', 'purse', 'wallet', 'baseball cap'],
      displayNameVi: 'Phụ kiện thời trang / Đồng hồ',
      searchKeyword: 'đồng hồ',
      categorySlug: 'fashion',
      categoryLabelVi: 'Quần áo & Thời trang',
    ),

    // Home & Living
    _MappedLabelRule(
      patterns: <String>['desk', 'dining table', 'table lamp', 'lampshade'],
      displayNameVi: 'Bàn học / Đèn bàn',
      searchKeyword: 'bàn',
      categorySlug: 'home-living',
      categoryLabelVi: 'Đồ phòng trọ',
    ),
    _MappedLabelRule(
      patterns: <String>['chair', 'rocking chair', 'folding chair', 'barber chair', 'studio couch', 'sofa'],
      displayNameVi: 'Ghế ngồi / Nội thất phòng trọ',
      searchKeyword: 'ghế',
      categorySlug: 'home-living',
      categoryLabelVi: 'Đồ phòng trọ',
    ),
    _MappedLabelRule(
      patterns: <String>['electric fan', 'microwave', 'toaster', 'coffee maker', 'refrigerator', 'vacuum', 'iron'],
      displayNameVi: 'Đồ gia dụng phòng trọ',
      searchKeyword: 'quạt',
      categorySlug: 'home-living',
      categoryLabelVi: 'Đồ phòng trọ',
    ),
    _MappedLabelRule(
      patterns: <String>['mug', 'cup', 'teapot', 'water bottle', 'thermos', 'pillow', 'quilt'],
      displayNameVi: 'Đồ dùng sinh hoạt',
      searchKeyword: 'bình',
      categorySlug: 'home-living',
      categoryLabelVi: 'Đồ phòng trọ',
    ),

    // Sports & Hobbies
    _MappedLabelRule(
      patterns: <String>['bicycle', 'mountain bike', 'tandem bicycle'],
      displayNameVi: 'Xe đạp',
      searchKeyword: 'xe đạp',
      categorySlug: 'sports-hobbies',
      categoryLabelVi: 'Phụ kiện & Khác',
    ),
    _MappedLabelRule(
      patterns: <String>['acoustic guitar', 'electric guitar', 'piano', 'violin', 'flute', 'drum'],
      displayNameVi: 'Nhạc cụ',
      searchKeyword: 'guitar',
      categorySlug: 'sports-hobbies',
      categoryLabelVi: 'Phụ kiện & Khác',
    ),
    _MappedLabelRule(
      patterns: <String>['soccer ball', 'basketball', 'tennis ball', 'racket', 'dumbbell', 'barbell', 'skateboard'],
      displayNameVi: 'Dụng cụ thể thao',
      searchKeyword: 'thể thao',
      categorySlug: 'sports-hobbies',
      categoryLabelVi: 'Phụ kiện & Khác',
    ),
  ];

  static VisualSearchCandidate mapLabel(String rawLabel, double confidence) {
    final normalized = rawLabel.trim().toLowerCase();
    for (final rule in _rules) {
      for (final pattern in rule.patterns) {
        if (normalized.contains(pattern)) {
          return VisualSearchCandidate(
            rawLabel: rawLabel,
            confidence: confidence,
            displayNameVi: rule.displayNameVi,
            searchKeyword: rule.searchKeyword,
            categorySlug: rule.categorySlug,
            categoryLabelVi: rule.categoryLabelVi,
          );
        }
      }
    }

    // Fallback: return cleaned raw label so any recognized object remains searchable
    final fallbackKeyword = normalized.split(',').first.trim();
    return VisualSearchCandidate(
      rawLabel: rawLabel,
      confidence: confidence,
      displayNameVi: rawLabel,
      searchKeyword: fallbackKeyword,
      categorySlug: 'sports-hobbies',
      categoryLabelVi: 'Phụ kiện & Khác',
    );
  }

  /// Extracts Top-K predictions from raw model probabilities and maps them to ReMarket candidates.
  static List<VisualSearchCandidate> buildTopKCandidates({
    required List<double> probabilities,
    required List<String> labels,
    int topK = 3,
  }) {
    if (probabilities.isEmpty || labels.isEmpty) {
      return const <VisualSearchCandidate>[];
    }

    final count = math.min(probabilities.length, labels.length);
    final indexed = List<({int index, double score})>.generate(
      count,
      (i) => (index: i, score: probabilities[i]),
      growable: false,
    )..sort((a, b) => b.score.compareTo(a.score));

    final results = <VisualSearchCandidate>[];
    final seenKeywords = <String>{};

    for (final entry in indexed) {
      if (results.length >= topK) break;
      final label = labels[entry.index].trim();
      if (label.isEmpty) continue;
      final candidate = mapLabel(label, entry.score);
      // Keep the very first prediction always; deduplicate subsequent identical keywords
      if (results.isEmpty || seenKeywords.add(candidate.searchKeyword)) {
        seenKeywords.add(candidate.searchKeyword);
        results.add(candidate);
      }
    }

    return results;
  }
}

/// Decodes raw image bytes, center-crops to square, resizes to 224x224,
/// and normalizes RGB channels to `[-1.0, 1.0]` for MobileNetV2 TFLite input.
Float32List preprocessImageForMobileNetV2(
  Uint8List imageBytes, {
  int inputSize = 224,
}) {
  final decoded = img.decodeImage(imageBytes);
  if (decoded == null) {
    throw const FormatException('Không thể giải mã tệp ảnh đã chọn.');
  }

  final oriented = img.bakeOrientation(decoded);
  final minDim = math.min(oriented.width, oriented.height);
  final cropX = (oriented.width - minDim) ~/ 2;
  final cropY = (oriented.height - minDim) ~/ 2;
  final square = (oriented.width == oriented.height)
      ? oriented
      : img.copyCrop(
          oriented,
          x: cropX,
          y: cropY,
          width: minDim,
          height: minDim,
        );

  final resized = img.copyResize(
    square,
    width: inputSize,
    height: inputSize,
    interpolation: img.Interpolation.linear,
  );

  final input = Float32List(1 * inputSize * inputSize * 3);
  var offset = 0;
  for (var y = 0; y < inputSize; y++) {
    for (var x = 0; x < inputSize; x++) {
      final pixel = resized.getPixel(x, y);
      input[offset++] = (pixel.r.toDouble() / 127.5) - 1.0;
      input[offset++] = (pixel.g.toDouble() / 127.5) - 1.0;
      input[offset++] = (pixel.b.toDouble() / 127.5) - 1.0;
    }
  }
  return input;
}

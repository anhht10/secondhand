import 'dart:typed_data';

enum ScamRiskLevel {
  safe,
  caution,
  highRisk,
}

class ScamGuardAnalysis {
  const ScamGuardAnalysis({
    required this.riskScore,
    required this.riskLevel,
    required this.reasons,
    required this.inferenceTimeMs,
    this.usedTflite = true,
  });

  final double riskScore;
  final ScamRiskLevel riskLevel;
  final List<String> reasons;
  final int inferenceTimeMs;
  final bool usedTflite;

  bool get isScamRisk => riskLevel != ScamRiskLevel.safe;
  int get riskPercent => (riskScore * 100).clamp(0, 100).round();

  static const ScamGuardAnalysis emptySafe = ScamGuardAnalysis(
    riskScore: 0.0,
    riskLevel: ScamRiskLevel.safe,
    reasons: <String>[],
    inferenceTimeMs: 0,
    usedTflite: true,
  );
}

/// Deterministic Vietnamese text normalizer and unigram+bigram tokenizer.
///
/// Mirrors `apps/ai/scripts/train_scam_guard.py` 1:1 so Dart inference
/// produces the exact same token IDs expected by `scam_guard.tflite`.
abstract final class VietnameseTextTokenizer {
  static final RegExp _urlPattern = RegExp(
    r'(https?://\S+|(?:bit\.ly|tinyurl\.com|zalo\.me|t\.me)/\S+|\b[a-z0-9-]+\.(?:com|vn|net|org|xyz|top|click|site|online|info)(?:/\S*)?)',
    caseSensitive: false,
  );
  static final RegExp _longNumPattern = RegExp(r'\b\d{6,}\b');
  static final RegExp _nonAlnumPattern = RegExp(r'[^a-z0-9_]+');
  static final RegExp _multiSpacePattern = RegExp(r'\s+');

  // Covers Vietnamese precomposed accented characters + combining marks
  static const Map<String, String> _vietnameseFoldMap = <String, String>{
    'à': 'a', 'á': 'a', 'ạ': 'a', 'ả': 'a', 'ã': 'a',
    'â': 'a', 'ầ': 'a', 'ấ': 'a', 'ậ': 'a', 'ẩ': 'a', 'ẫ': 'a',
    'ă': 'a', 'ằ': 'a', 'ắ': 'a', 'ặ': 'a', 'ẳ': 'a', 'ẵ': 'a',
    'è': 'e', 'é': 'e', 'ẹ': 'e', 'ẻ': 'e', 'ẽ': 'e',
    'ê': 'e', 'ề': 'e', 'ế': 'e', 'ệ': 'e', 'ể': 'e', 'ễ': 'e',
    'ì': 'i', 'í': 'i', 'ị': 'i', 'ỉ': 'i', 'ĩ': 'i',
    'ò': 'o', 'ó': 'o', 'ọ': 'o', 'ỏ': 'o', 'õ': 'o',
    'ô': 'o', 'ồ': 'o', 'ố': 'o', 'ộ': 'o', 'ổ': 'o', 'ỗ': 'o',
    'ơ': 'o', 'ờ': 'o', 'ớ': 'o', 'ợ': 'o', 'ở': 'o', 'ỡ': 'o',
    'ù': 'u', 'ú': 'u', 'ụ': 'u', 'ủ': 'u', 'ũ': 'u',
    'ư': 'u', 'ừ': 'u', 'ứ': 'u', 'ự': 'u', 'ử': 'u', 'ữ': 'u',
    'ỳ': 'y', 'ý': 'y', 'ỵ': 'y', 'ỷ': 'y', 'ỹ': 'y',
    'đ': 'd',
  };

  /// Folds Vietnamese accents, normalizes URLs & long numbers, and cleans punctuation.
  static String normalizeVietnamese(String input) {
    var s = input.trim().toLowerCase();
    if (s.isEmpty) return '';

    s = s.replaceAll(_urlPattern, ' token_url ');

    final buffer = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      final codeUnit = s.codeUnitAt(i);
      // Strip Unicode combining diacritical marks (0x0300..0x036F) if NFD input
      if (codeUnit >= 0x0300 && codeUnit <= 0x036F) {
        continue;
      }
      final ch = s[i];
      buffer.write(_vietnameseFoldMap[ch] ?? ch);
    }

    var folded = buffer.toString();
    folded = folded.replaceAll(_longNumPattern, ' token_num ');
    folded = folded.replaceAll(_nonAlnumPattern, ' ');
    return folded.replaceAll(_multiSpacePattern, ' ').trim();
  }

  /// Produces unigrams followed by bigrams in exact Python parity order.
  static List<String> tokenize(String input) {
    final norm = normalizeVietnamese(input);
    if (norm.isEmpty) return const <String>[];
    final words = norm.split(' ');
    final tokens = <String>[...words];
    for (var i = 0; i < words.length - 1; i++) {
      tokens.add('${words[i]}_${words[i + 1]}');
    }
    return tokens;
  }

  /// Encodes [input] into a fixed-length [Int32List] matching `scam_guard.tflite` input `[1, maxLen]`.
  static Int32List encodeToIds(
    String input, {
    required Map<String, int> vocab,
    int maxLen = 64,
    int unkId = 1,
  }) {
    final ids = Int32List(maxLen);
    final tokens = tokenize(input);
    final limit = tokens.length < maxLen ? tokens.length : maxLen;
    for (var i = 0; i < limit; i++) {
      ids[i] = vocab[tokens[i]] ?? unkId;
    }
    return ids;
  }
}

/// Evaluates risk level from model probability and extracts user-friendly Vietnamese reasons.
abstract final class ScamRiskEvaluator {
  static ScamGuardAnalysis buildAnalysis({
    required String rawText,
    required double probability,
    required int inferenceTimeMs,
    double thresholdCaution = 0.45,
    double thresholdHighRisk = 0.72,
    bool usedTflite = true,
  }) {
    final norm = VietnameseTextTokenizer.normalizeVietnamese(rawText);
    final riskLevel = probability >= thresholdHighRisk
        ? ScamRiskLevel.highRisk
        : (probability >= thresholdCaution
            ? ScamRiskLevel.caution
            : ScamRiskLevel.safe);

    final reasons = riskLevel == ScamRiskLevel.safe
        ? const <String>[]
        : detectReasons(norm);

    return ScamGuardAnalysis(
      riskScore: probability.clamp(0.0, 1.0),
      riskLevel: riskLevel,
      reasons: reasons,
      inferenceTimeMs: inferenceTimeMs,
      usedTflite: usedTflite,
    );
  }

  static List<String> detectReasons(String normalizedText) {
    final reasons = <String>[];

    if (normalizedText.contains('coc') ||
        normalizedText.contains('quet qr') ||
        normalizedText.contains('ma qr') ||
        normalizedText.contains('ck truoc') ||
        normalizedText.contains('chuyen khoan truoc') ||
        normalizedText.contains('chuyen truoc') ||
        normalizedText.contains('dat coc') ||
        normalizedText.contains('stk') ||
        normalizedText.contains('so tai khoan')) {
      reasons.add('Yêu cầu chuyển khoản / quét QR / đặt cọc ngoài hệ thống');
    }

    if (normalizedText.contains('zalo') ||
        normalizedText.contains('telegram') ||
        normalizedText.contains('whatsapp') ||
        normalizedText.contains('messenger') ||
        normalizedText.contains('ngoai app') ||
        normalizedText.contains('ngoai san') ||
        normalizedText.contains('huy don')) {
      reasons.add('Kéo giao dịch ra ứng dụng ngoài (Zalo/Telegram)');
    }

    if (normalizedText.contains('token_url') ||
        normalizedText.contains('link') ||
        normalizedText.contains('lien ket') ||
        normalizedText.contains('hoan tien')) {
      reasons.add('Chứa liên kết lạ / dấu hiệu giả mạo hoàn tiền');
    }

    if (normalizedText.contains('otp') ||
        normalizedText.contains('cvv') ||
        normalizedText.contains('mat khau') ||
        normalizedText.contains('mat sau the') ||
        normalizedText.contains('cccd')) {
      reasons.add('Xin mã OTP / thông tin thẻ hoặc tài khoản cá nhân');
    }

    if (normalizedText.contains('phi kich hoat') ||
        normalizedText.contains('phi bao hiem') ||
        normalizedText.contains('mo khoa') ||
        normalizedText.contains('admin') ||
        normalizedText.contains('nhan vien')) {
      reasons.add('Dấu hiệu giả danh nhân viên / thu phí bất thường');
    }

    if (reasons.isEmpty) {
      reasons.add('Phát hiện mẫu câu có nguy cơ lừa đảo giao dịch');
    }

    return reasons;
  }

  /// Lightweight fallback score for Flutter Web preview where `dart:ffi` is unavailable.
  static double webFallbackScore(String rawText) {
    final norm = VietnameseTextTokenizer.normalizeVietnamese(rawText);
    if (norm.isEmpty) return 0.0;

    final safeOnPlatform = norm.contains('tren remarket') ||
        norm.contains('qua remarket') ||
        norm.contains('app remarket') ||
        norm.contains('ung dung remarket') ||
        norm.contains('don hang remarket');

    var score = 0.0;
    if (norm.contains('token_url')) score += 0.65;
    if (norm.contains('otp') ||
        norm.contains('cvv') ||
        norm.contains('mat khau') ||
        norm.contains('mat sau the')) {
      score += 0.85;
    }
    if (!safeOnPlatform &&
        (norm.contains('dat coc') ||
            norm.contains('chuyen coc') ||
            norm.contains('tien coc') ||
            norm.contains('coc truoc') ||
            norm.contains('ck coc') ||
            norm.contains('chuyen khoan truoc') ||
            norm.contains('chuyen truoc') ||
            norm.contains('chuyen khoan full') ||
            norm.contains('chuyen full'))) {
      score += 0.82;
    }
    if (!safeOnPlatform &&
        (norm.contains('quet qr') ||
            norm.contains('ma qr') ||
            norm.contains('stk') ||
            norm.contains('so tai khoan'))) {
      score += 0.55;
    }
    if ((norm.contains('zalo') ||
            norm.contains('telegram') ||
            norm.contains('whatsapp') ||
            norm.contains('messenger') ||
            norm.contains('ngoai app') ||
            norm.contains('huy don')) &&
        !norm.contains('khong dung zalo')) {
      score += 0.78;
    }
    if (norm.contains('hoan tien') &&
        (norm.contains('link') ||
            norm.contains('token_url') ||
            norm.contains('xac nhan') ||
            norm.contains('xac thuc'))) {
      score += 0.78;
    }
    if (norm.contains('phi kich hoat') ||
        norm.contains('phi bao hiem') ||
        norm.contains('mo khoa')) {
      score += 0.85;
    }
    return score.clamp(0.0, 0.99);
  }
}

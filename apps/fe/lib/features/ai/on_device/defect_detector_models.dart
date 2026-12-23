import '../../products/data/models/product_model.dart';

enum DefectClass {
  clean('clean', 'Bề mặt sạch đẹp, không lỗi rõ'),
  cracked('cracked', 'Cảnh báo nứt / vỡ kính'),
  scratch('scratch', 'Phát hiện vết trầy xước'),
  stainOil('stain_oil', 'Phát hiện vết ố / bám bẩn');

  const DefectClass(this.modelKey, this.labelVi);

  final String modelKey;
  final String labelVi;

  bool get isDefect => this != DefectClass.clean;

  ProductCondition get suggestedCondition => switch (this) {
        DefectClass.clean => ProductCondition.likeNew,
        DefectClass.cracked => ProductCondition.fair,
        DefectClass.scratch => ProductCondition.good,
        DefectClass.stainOil => ProductCondition.good,
      };

  String? get suggestedDisclosureText => switch (this) {
        DefectClass.clean => null,
        DefectClass.cracked =>
          'Có dấu hiệu nứt/vỡ bề mặt kính (đã kiểm tra từ ảnh chụp thực tế).',
        DefectClass.scratch =>
          'Có vết trầy xước nhẹ ở bề mặt vỏ/màn hình (hoạt động bình thường).',
        DefectClass.stainOil =>
          'Có vết ố / bám bẩn nhẹ ngoài bề mặt, không ảnh hưởng chức năng.',
      };

  static DefectClass fromModelKey(String raw) {
    switch (raw.trim().toLowerCase()) {
      case 'cracked':
        return DefectClass.cracked;
      case 'scratch':
        return DefectClass.scratch;
      case 'stain_oil':
      case 'stain':
      case 'oil':
        return DefectClass.stainOil;
      case 'clean':
      default:
        return DefectClass.clean;
    }
  }
}

class DefectScanResult {
  const DefectScanResult({
    required this.detectedClass,
    required this.confidence,
    required this.probabilities,
    required this.inferenceTimeMs,
    this.isSupportedPlatform = true,
    this.unsupportedMessage,
  });

  final DefectClass detectedClass;
  final double confidence;
  final Map<DefectClass, double> probabilities;
  final int inferenceTimeMs;
  final bool isSupportedPlatform;
  final String? unsupportedMessage;

  int get confidencePercent => (confidence * 100).clamp(0, 100).round();
  bool get hasDefect => detectedClass.isDefect;
}

/// Pure-Dart mapper converting `defect_detector.tflite` softmax outputs into [DefectScanResult].
abstract final class DefectPredictionMapper {
  static DefectScanResult fromProbabilities({
    required List<double> probabilities,
    required List<String> classKeys,
    required int inferenceTimeMs,
  }) {
    if (probabilities.isEmpty || classKeys.isEmpty) {
      return DefectScanResult(
        detectedClass: DefectClass.clean,
        confidence: 1.0,
        probabilities: const <DefectClass, double>{DefectClass.clean: 1.0},
        inferenceTimeMs: inferenceTimeMs,
      );
    }

    final probMap = <DefectClass, double>{};
    var bestClass = DefectClass.clean;
    var bestScore = -1.0;

    final limit = probabilities.length < classKeys.length
        ? probabilities.length
        : classKeys.length;

    for (var i = 0; i < limit; i++) {
      final cls = DefectClass.fromModelKey(classKeys[i]);
      final score = probabilities[i];
      probMap[cls] = score;
      if (score > bestScore) {
        bestScore = score;
        bestClass = cls;
      }
    }

    return DefectScanResult(
      detectedClass: bestClass,
      confidence: bestScore.clamp(0.0, 1.0),
      probabilities: probMap,
      inferenceTimeMs: inferenceTimeMs,
    );
  }
}

import 'dart:typed_data';

/// Abstract runner for On-Device Surface Defect Detection TFLite inference.
abstract class DefectDetectorInterpreterRunner {
  bool get isSupported;

  Future<void> ensureLoaded(String modelAssetPath);

  Future<List<double>> predict(Uint8List imageBytes, {int numClasses = 4});

  Future<void> dispose();
}

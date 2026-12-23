import 'dart:typed_data';

import 'defect_detector_interpreter.dart';

DefectDetectorInterpreterRunner createDefectDetectorInterpreterRunner() =>
    _DefectDetectorInterpreterStub();

/// Web / non-FFI stub so `dart:ffi` never breaks Flutter Web compilation.
class _DefectDetectorInterpreterStub implements DefectDetectorInterpreterRunner {
  @override
  bool get isSupported => false;

  @override
  Future<void> ensureLoaded(String modelAssetPath) async {}

  @override
  Future<List<double>> predict(
    Uint8List imageBytes, {
    int numClasses = 4,
  }) async {
    throw UnsupportedError(
      'On-device TFLite defect detection is not supported on Flutter Web.',
    );
  }

  @override
  Future<void> dispose() async {}
}

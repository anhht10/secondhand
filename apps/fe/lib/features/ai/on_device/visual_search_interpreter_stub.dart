import 'dart:typed_data';

import 'visual_search_interpreter.dart';
import 'visual_search_models.dart';

VisualSearchInterpreterRunner createVisualSearchInterpreterRunner() =>
    _VisualSearchInterpreterStub();

/// Web / non-FFI stub implementation so `dart:ffi` never breaks Flutter Web builds.
class _VisualSearchInterpreterStub implements VisualSearchInterpreterRunner {
  @override
  bool get isSupported => false;

  @override
  Future<void> ensureLoaded(String modelAssetPath) async {}

  @override
  Future<VisualSearchModelOutput> predict(
    Uint8List imageBytes, {
    int numClasses = 1000,
    int embeddingDim = 1280,
  }) async {
    throw UnsupportedError(
      'On-device TFLite inference is not supported on Flutter Web.',
    );
  }

  @override
  Future<void> dispose() async {}
}

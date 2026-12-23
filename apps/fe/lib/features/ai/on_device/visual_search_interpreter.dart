import 'dart:typed_data';

import 'visual_search_models.dart';

/// Abstract runner for On-Device Visual Search Dual-Output TFLite inference.
abstract class VisualSearchInterpreterRunner {
  bool get isSupported;

  Future<void> ensureLoaded(String modelAssetPath);

  Future<VisualSearchModelOutput> predict(
    Uint8List imageBytes, {
    int numClasses = 1000,
    int embeddingDim = 1280,
  });

  Future<void> dispose();
}

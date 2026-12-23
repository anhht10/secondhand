import 'dart:typed_data';

/// Abstract runner for On-Device Anti-Scam TFLite inference.
abstract class ScamGuardInterpreterRunner {
  bool get isSupported;

  Future<void> ensureLoaded(String modelAssetPath);

  Future<double> predict(Int32List tokenIds);

  Future<void> dispose();
}

import 'dart:typed_data';

import 'package:tflite_flutter/tflite_flutter.dart';

import 'scam_guard_interpreter.dart';

ScamGuardInterpreterRunner createScamGuardInterpreterRunner() =>
    _ScamGuardInterpreterIo();

/// Native FFI `tflite_flutter` runner for `scam_guard.tflite` (<2ms latency).
class _ScamGuardInterpreterIo implements ScamGuardInterpreterRunner {
  Interpreter? _interpreter;
  Future<void>? _loadingFuture;
  String? _loadedAssetPath;

  @override
  bool get isSupported => true;

  @override
  Future<void> ensureLoaded(String modelAssetPath) async {
    if (_interpreter != null && _loadedAssetPath == modelAssetPath) {
      return;
    }
    if (_loadingFuture != null) {
      return _loadingFuture;
    }

    _loadingFuture = _loadInternal(modelAssetPath);
    try {
      await _loadingFuture;
    } finally {
      _loadingFuture = null;
    }
  }

  Future<void> _loadInternal(String modelAssetPath) async {
    await dispose();
    final options = InterpreterOptions()..threads = 2;
    _interpreter = await Interpreter.fromAsset(
      modelAssetPath,
      options: options,
    );
    _loadedAssetPath = modelAssetPath;
  }

  @override
  Future<double> predict(Int32List tokenIds) async {
    final interpreter = _interpreter;
    if (interpreter == null) {
      throw StateError('Scam Guard TFLite interpreter is not loaded.');
    }

    final output = Float32List(1);
    interpreter.run(
      tokenIds.buffer.asUint8List(),
      output.buffer,
    );
    return output[0].toDouble();
  }

  @override
  Future<void> dispose() async {
    _interpreter?.close();
    _interpreter = null;
    _loadedAssetPath = null;
  }
}

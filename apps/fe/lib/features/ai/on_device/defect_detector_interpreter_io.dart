import 'dart:isolate';
import 'dart:typed_data';

import 'package:tflite_flutter/tflite_flutter.dart';

import 'defect_detector_interpreter.dart';
import 'visual_search_models.dart';

DefectDetectorInterpreterRunner createDefectDetectorInterpreterRunner() =>
    _DefectDetectorInterpreterIo();

/// Native FFI `tflite_flutter` runner for `defect_detector.tflite`
/// running image preprocessing in `Isolate.run` and inference in `IsolateInterpreter`.
class _DefectDetectorInterpreterIo implements DefectDetectorInterpreterRunner {
  Interpreter? _interpreter;
  IsolateInterpreter? _isolateInterpreter;
  Future<void>? _loadingFuture;
  String? _loadedAssetPath;

  @override
  bool get isSupported => true;

  @override
  Future<void> ensureLoaded(String modelAssetPath) async {
    if (_isolateInterpreter != null && _loadedAssetPath == modelAssetPath) {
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
    final interpreter = await Interpreter.fromAsset(
      modelAssetPath,
      options: options,
    );
    final isolateInterpreter = await IsolateInterpreter.create(
      address: interpreter.address,
      debugName: 'ReMarketDefectDetectorIsolate',
    );
    _interpreter = interpreter;
    _isolateInterpreter = isolateInterpreter;
    _loadedAssetPath = modelAssetPath;
  }

  @override
  Future<List<double>> predict(
    Uint8List imageBytes, {
    int numClasses = 4,
  }) async {
    final isolateInterpreter = _isolateInterpreter;
    if (isolateInterpreter == null) {
      throw StateError('Defect Detector TFLite interpreter is not loaded.');
    }

    final Float32List inputTensor = await Isolate.run(
      () => preprocessImageForMobileNetV2(imageBytes, inputSize: 224),
    );

    final outputTensor = Float32List(numClasses);
    await isolateInterpreter.run(
      inputTensor.buffer.asUint8List(),
      outputTensor.buffer,
    );

    return outputTensor.toList(growable: false);
  }

  @override
  Future<void> dispose() async {
    final iso = _isolateInterpreter;
    final interp = _interpreter;
    _isolateInterpreter = null;
    _interpreter = null;
    _loadedAssetPath = null;
    if (iso != null) {
      await iso.close();
    }
    interp?.close();
  }
}

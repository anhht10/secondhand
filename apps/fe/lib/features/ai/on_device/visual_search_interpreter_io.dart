import 'dart:isolate';
import 'dart:typed_data';

import 'package:tflite_flutter/tflite_flutter.dart';

import 'visual_search_interpreter.dart';
import 'visual_search_models.dart';

VisualSearchInterpreterRunner createVisualSearchInterpreterRunner() =>
    _VisualSearchInterpreterIo();

/// Native FFI `tflite_flutter` implementation executing image preprocessing
/// in `Isolate.run` and dual-output inference (`probs[1000]` + `embedding[1280]`)
/// in `IsolateInterpreter`.
class _VisualSearchInterpreterIo implements VisualSearchInterpreterRunner {
  Interpreter? _interpreter;
  IsolateInterpreter? _isolateInterpreter;
  Future<void>? _loadingFuture;
  String? _loadedAssetPath;
  int _probsTensorIndex = 1;
  int _embeddingTensorIndex = 0;
  int _outputTensorCount = 2;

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

    // Match output tensor indices dynamically by last dimension (1000 vs 1280)
    final outTensors = interpreter.getOutputTensors();
    _outputTensorCount = outTensors.length;
    var probsIdx = 0;
    var embIdx = -1;
    for (var i = 0; i < outTensors.length; i++) {
      final shape = outTensors[i].shape;
      final lastDim = shape.isNotEmpty ? shape.last : 0;
      if (lastDim == 1000) {
        probsIdx = i;
      } else if (lastDim == 1280) {
        embIdx = i;
      }
    }

    final isolateInterpreter = await IsolateInterpreter.create(
      address: interpreter.address,
      debugName: 'ReMarketVisualSearchIsolate',
    );
    _interpreter = interpreter;
    _isolateInterpreter = isolateInterpreter;
    _probsTensorIndex = probsIdx;
    _embeddingTensorIndex = embIdx;
    _loadedAssetPath = modelAssetPath;
  }

  @override
  Future<VisualSearchModelOutput> predict(
    Uint8List imageBytes, {
    int numClasses = 1000,
    int embeddingDim = 1280,
  }) async {
    final isolateInterpreter = _isolateInterpreter;
    if (isolateInterpreter == null) {
      throw StateError('Visual Search TFLite interpreter is not loaded.');
    }

    // Decode & resize image 224x224 on a worker Isolate to keep UI 60fps smooth
    final Float32List inputTensor = await Isolate.run(
      () => preprocessImageForMobileNetV2(imageBytes, inputSize: 224),
    );

    final probsBuffer = Float32List(numClasses);
    final embBuffer = Float32List(embeddingDim);

    if (_outputTensorCount >= 2 && _embeddingTensorIndex >= 0) {
      final outputs = <int, Object>{
        _probsTensorIndex: probsBuffer.buffer,
        _embeddingTensorIndex: embBuffer.buffer,
      };
      await isolateInterpreter.runForMultipleInputs(
        <Object>[inputTensor.buffer.asUint8List()],
        outputs,
      );
      return VisualSearchModelOutput(
        probabilities: probsBuffer.toList(growable: false),
        embedding: embBuffer.toList(growable: false),
      );
    } else {
      await isolateInterpreter.run(
        inputTensor.buffer.asUint8List(),
        probsBuffer.buffer,
      );
      return VisualSearchModelOutput(
        probabilities: probsBuffer.toList(growable: false),
        embedding: const <double>[],
      );
    }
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

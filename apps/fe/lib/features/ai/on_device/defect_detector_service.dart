import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'defect_detector_interpreter.dart';
import 'defect_detector_interpreter_stub.dart'
    if (dart.library.ffi) 'defect_detector_interpreter_io.dart';
import 'defect_detector_models.dart';

/// On-Device Surface Defect Detection service backed by `defect_detector.tflite`.
///
/// Trained on PKU-Market-Phone (`mobile-defect-detection`), `Cracked-Screen-Image-Dataset`,
/// and clean surface data (`clean`, `cracked`, `scratch`, `stain_oil`).
class OnDeviceDefectDetectorService {
  OnDeviceDefectDetectorService({
    DefectDetectorInterpreterRunner? runner,
    this.modelAssetPath = 'assets/models/defect_detector.tflite',
    this.labelsAssetPath = 'assets/models/defect_labels.json',
  }) : _runner = runner ?? createDefectDetectorInterpreterRunner();

  final DefectDetectorInterpreterRunner _runner;
  final String modelAssetPath;
  final String labelsAssetPath;

  List<String>? _classes;
  Future<void>? _initFuture;

  bool get isSupported => !kIsWeb && _runner.isSupported;

  Future<void> initialize() async {
    if (!isSupported) return;
    if (_classes != null) return;
    if (_initFuture != null) return _initFuture;

    _initFuture = _initializeInternal();
    try {
      await _initFuture;
    } finally {
      _initFuture = null;
    }
  }

  Future<void> _initializeInternal() async {
    final rawJson = await rootBundle.loadString(labelsAssetPath);
    final decoded = jsonDecode(rawJson) as Map<String, dynamic>;
    final rawClasses = (decoded['classes'] as List?)
            ?.map((e) => e.toString())
            .toList(growable: false) ??
        const <String>['clean', 'cracked', 'scratch', 'stain_oil'];

    await _runner.ensureLoaded(modelAssetPath);
    _classes = rawClasses;
  }

  Future<DefectScanResult> scanImageBytes(Uint8List imageBytes) async {
    if (kIsWeb || !_runner.isSupported) {
      return const DefectScanResult(
        detectedClass: DefectClass.clean,
        confidence: 0,
        probabilities: <DefectClass, double>{},
        inferenceTimeMs: 0,
        isSupportedPlatform: false,
        unsupportedMessage:
            'Quét lỗi ngoại hình On-Device (.tflite) hỗ trợ trên ứng dụng Android/iOS.',
      );
    }

    final stopwatch = Stopwatch()..start();
    await initialize();
    final classes = _classes ??
        const <String>['clean', 'cracked', 'scratch', 'stain_oil'];
    final probs = await _runner.predict(
      imageBytes,
      numClasses: classes.length,
    );
    stopwatch.stop();

    return DefectPredictionMapper.fromProbabilities(
      probabilities: probs,
      classKeys: classes,
      inferenceTimeMs: stopwatch.elapsedMilliseconds,
    );
  }

  Future<void> dispose() async {
    await _runner.dispose();
  }
}

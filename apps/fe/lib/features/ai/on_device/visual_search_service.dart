import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'visual_search_interpreter.dart';
import 'visual_search_interpreter_stub.dart'
    if (dart.library.ffi) 'visual_search_interpreter_io.dart';
import 'visual_search_models.dart';

/// On-Device Visual Search inference service backed by MobileNetV2 (`visual_search.tflite`).
///
/// - Loads model & labels once and reuses them across queries.
/// - Decodes/resizes images and runs TFLite inference off the UI thread.
/// - Guards Flutter Web (`kIsWeb`) via both runtime check and conditional imports.
class OnDeviceVisualSearchService {
  OnDeviceVisualSearchService({
    VisualSearchInterpreterRunner? runner,
    this.modelAssetPath = 'assets/models/visual_search.tflite',
    this.labelsAssetPath = 'assets/models/visual_search_labels.txt',
  }) : _runner = runner ?? createVisualSearchInterpreterRunner();

  final VisualSearchInterpreterRunner _runner;
  final String modelAssetPath;
  final String labelsAssetPath;

  List<String>? _labels;
  Future<void>? _initFuture;

  bool get isSupported => !kIsWeb && _runner.isSupported;

  /// Loads `visual_search.tflite` and `visual_search_labels.txt` once.
  Future<void> initialize() async {
    if (!isSupported) return;
    if (_labels != null) return;
    if (_initFuture != null) return _initFuture;

    _initFuture = _initializeInternal();
    try {
      await _initFuture;
    } finally {
      _initFuture = null;
    }
  }

  Future<void> _initializeInternal() async {
    final rawLabels = await rootBundle.loadString(labelsAssetPath);
    final parsedLabels = rawLabels
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList(growable: false);

    await _runner.ensureLoaded(modelAssetPath);
    _labels = parsedLabels;
  }

  /// Classifies [imageBytes] locally on device and returns Top-K ReMarket search candidates.
  Future<VisualSearchResult> classifyImage(
    Uint8List imageBytes, {
    int topK = 3,
  }) async {
    if (kIsWeb || !_runner.isSupported) {
      return VisualSearchResult(
        candidates: const <VisualSearchCandidate>[],
        inferenceTimeMs: 0,
        imageBytes: imageBytes,
        isSupportedPlatform: false,
        unsupportedMessage:
            'Tìm kiếm bằng ảnh On-Device (.tflite) chỉ khả dụng trên ứng dụng Android/iOS. Trên trình duyệt Web, vui lòng nhập từ khóa vào thanh tìm kiếm.',
      );
    }

    final stopwatch = Stopwatch()..start();
    await initialize();
    final labels = _labels ?? const <String>[];
    final output = await _runner.predict(
      imageBytes,
      numClasses: labels.isNotEmpty ? labels.length : 1000,
    );
    stopwatch.stop();

    final candidates = VisualSearchLabelMapper.buildTopKCandidates(
      probabilities: output.probabilities,
      labels: labels,
      topK: topK,
    );

    return VisualSearchResult(
      candidates: candidates,
      inferenceTimeMs: stopwatch.elapsedMilliseconds,
      embedding: output.embedding,
      imageBytes: imageBytes,
      isSupportedPlatform: true,
    );
  }

  Future<void> dispose() async {
    await _runner.dispose();
  }
}

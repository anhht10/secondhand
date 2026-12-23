import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'scam_guard_interpreter.dart';
import 'scam_guard_interpreter_stub.dart'
    if (dart.library.ffi) 'scam_guard_interpreter_io.dart';
import 'scam_guard_tokenizer.dart';

/// On-Device Anti-Scam Chat Guard service backed by `scam_guard.tflite` + `scam_vocab.json`.
///
/// - Scans incoming & outgoing Vietnamese chat messages privately on-device (<10ms).
/// - Guards `kIsWeb` cleanly with a non-crashing fallback while running full `.tflite` on Android/iOS.
class OnDeviceScamGuardService {
  OnDeviceScamGuardService({
    ScamGuardInterpreterRunner? runner,
    this.modelAssetPath = 'assets/models/scam_guard.tflite',
    this.vocabAssetPath = 'assets/models/scam_vocab.json',
  }) : _runner = runner ?? createScamGuardInterpreterRunner();

  final ScamGuardInterpreterRunner _runner;
  final String modelAssetPath;
  final String vocabAssetPath;

  Map<String, int>? _vocab;
  int _maxLen = 64;
  int _unkId = 1;
  double _thresholdCaution = 0.45;
  double _thresholdHighRisk = 0.72;
  Future<void>? _initFuture;

  final Map<String, ScamGuardAnalysis> _cache = <String, ScamGuardAnalysis>{};

  bool get isTfliteSupported => !kIsWeb && _runner.isSupported;

  Future<void> initialize() async {
    if (!isTfliteSupported) return;
    if (_vocab != null) return;
    if (_initFuture != null) return _initFuture;

    _initFuture = _initializeInternal();
    try {
      await _initFuture;
    } finally {
      _initFuture = null;
    }
  }

  Future<void> _initializeInternal() async {
    final rawJson = await rootBundle.loadString(vocabAssetPath);
    final decoded = jsonDecode(rawJson) as Map<String, dynamic>;
    final rawVocab = decoded['vocab'] as Map<String, dynamic>;

    final parsedVocab = <String, int>{};
    rawVocab.forEach((key, value) {
      if (value is num) {
        parsedVocab[key] = value.toInt();
      }
    });

    final maxLen = (decoded['maxLen'] as num?)?.toInt() ?? 64;
    final thresholdCaution =
        (decoded['thresholdCaution'] as num?)?.toDouble() ?? 0.45;
    final thresholdHighRisk =
        (decoded['thresholdHighRisk'] as num?)?.toDouble() ?? 0.72;
    final unkToken = (decoded['unkToken'] as String?) ?? '<UNK>';

    await _runner.ensureLoaded(modelAssetPath);

    _vocab = parsedVocab;
    _maxLen = maxLen;
    _unkId = parsedVocab[unkToken] ?? 1;
    _thresholdCaution = thresholdCaution;
    _thresholdHighRisk = thresholdHighRisk;
  }

  /// Analyzes a single chat message locally on device (<10ms).
  Future<ScamGuardAnalysis> analyzeMessage(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      return ScamGuardAnalysis.emptySafe;
    }

    final cached = _cache[trimmed];
    if (cached != null) {
      return cached;
    }

    final stopwatch = Stopwatch()..start();
    if (kIsWeb || !_runner.isSupported) {
      final score = ScamRiskEvaluator.webFallbackScore(trimmed);
      stopwatch.stop();
      final analysis = ScamRiskEvaluator.buildAnalysis(
        rawText: trimmed,
        probability: score,
        inferenceTimeMs: stopwatch.elapsedMilliseconds,
        thresholdCaution: _thresholdCaution,
        thresholdHighRisk: _thresholdHighRisk,
        usedTflite: false,
      );
      _cache[trimmed] = analysis;
      return analysis;
    }

    try {
      await initialize();
      final vocab = _vocab ?? const <String, int>{};
      final tokenIds = VietnameseTextTokenizer.encodeToIds(
        trimmed,
        vocab: vocab,
        maxLen: _maxLen,
        unkId: _unkId,
      );
      final prob = await _runner.predict(tokenIds);
      stopwatch.stop();

      final analysis = ScamRiskEvaluator.buildAnalysis(
        rawText: trimmed,
        probability: prob,
        inferenceTimeMs: stopwatch.elapsedMilliseconds,
        thresholdCaution: _thresholdCaution,
        thresholdHighRisk: _thresholdHighRisk,
        usedTflite: true,
      );
      _cache[trimmed] = analysis;
      return analysis;
    } catch (_) {
      // Safe fallback if native TFLite runtime is unavailable (e.g. host unit tests)
      final score = ScamRiskEvaluator.webFallbackScore(trimmed);
      stopwatch.stop();
      final analysis = ScamRiskEvaluator.buildAnalysis(
        rawText: trimmed,
        probability: score,
        inferenceTimeMs: stopwatch.elapsedMilliseconds,
        thresholdCaution: _thresholdCaution,
        thresholdHighRisk: _thresholdHighRisk,
        usedTflite: false,
      );
      _cache[trimmed] = analysis;
      return analysis;
    }
  }

  Future<void> dispose() async {
    _cache.clear();
    await _runner.dispose();
  }
}

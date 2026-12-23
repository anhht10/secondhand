import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'defect_detector_service.dart';
import 'scam_guard_service.dart';
import 'visual_search_service.dart';

/// Singleton provider for On-Device Visual Search (`.tflite` MobileNetV2 Dual-Output).
final visualSearchServiceProvider = Provider<OnDeviceVisualSearchService>((ref) {
  final service = OnDeviceVisualSearchService();
  ref.onDispose(() {
    service.dispose();
  });
  return service;
});

/// Singleton provider for On-Device Vietnamese Anti-Scam Chat Guard (`.tflite`).
final scamGuardServiceProvider = Provider<OnDeviceScamGuardService>((ref) {
  final service = OnDeviceScamGuardService();
  ref.onDispose(() {
    service.dispose();
  });
  return service;
});

/// Singleton provider for On-Device Surface Defect Detector (`.tflite`).
final defectDetectorServiceProvider = Provider<OnDeviceDefectDetectorService>((ref) {
  final service = OnDeviceDefectDetectorService();
  ref.onDispose(() {
    service.dispose();
  });
  return service;
});

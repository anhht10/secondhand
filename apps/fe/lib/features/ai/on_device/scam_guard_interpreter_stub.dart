import 'dart:typed_data';

import 'scam_guard_interpreter.dart';

ScamGuardInterpreterRunner createScamGuardInterpreterRunner() =>
    _ScamGuardInterpreterStub();

/// Web / non-FFI stub so `dart:ffi` never breaks Flutter Web builds.
class _ScamGuardInterpreterStub implements ScamGuardInterpreterRunner {
  @override
  bool get isSupported => false;

  @override
  Future<void> ensureLoaded(String modelAssetPath) async {}

  @override
  Future<double> predict(Int32List tokenIds) async {
    throw UnsupportedError(
      'On-device TFLite inference is not supported on Flutter Web.',
    );
  }

  @override
  Future<void> dispose() async {}
}

import 'package:flutter/foundation.dart';

import 'audio_output.dart';

/// Arm state (safety-engine.md §4). Disarmed on start; nothing is output
/// until the user arms. Disarmed again on focus loss, output-device change,
/// Stop, and after [idleTimeout] with no output.
class ArmController extends ChangeNotifier {
  static const Duration defaultIdleTimeout = Duration(minutes: 10);

  final AudioOutput output;
  final DateTime Function() _now;
  final Duration idleTimeout;

  ArmController(
    this.output, {
    DateTime Function()? clock,
    this.idleTimeout = defaultIdleTimeout,
  }) : _now = clock ?? DateTime.now {
    _lastOutput = _now();
  }

  bool _armed = false;
  bool get armed => _armed;

  /// Why the last disarm happened (for the UI), or null.
  String? get disarmReason => _disarmReason;
  String? _disarmReason;

  late DateTime _lastOutput;

  /// Set by the player while it is producing output.
  bool outputActive = false;

  Future<void> arm() async {
    if (_armed) return;
    await output.setArmed(true);
    _armed = true;
    _disarmReason = null;
    _lastOutput = _now();
    notifyListeners();
  }

  Future<void> disarm(String reason) async {
    // Always tell the native side, even if we think we're disarmed.
    await output.setArmed(false);
    if (!_armed && _disarmReason != null) return;
    _armed = false;
    _disarmReason = reason;
    notifyListeners();
  }

  /// Called while output is running.
  void markOutput() => _lastOutput = _now();

  /// Disarms after [idleTimeout] without output. Call periodically.
  Future<void> checkIdle() async {
    if (outputActive) {
      _lastOutput = _now();
      return;
    }
    if (_armed && _now().difference(_lastOutput) >= idleTimeout) {
      await disarm('No output for ${idleTimeout.inMinutes} minutes.');
    }
  }
}

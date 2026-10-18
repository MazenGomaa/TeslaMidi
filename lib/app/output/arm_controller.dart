import 'package:flutter/foundation.dart';

import 'audio_output.dart';

/// Arm state (safety-engine.md §4). Disarmed on start; nothing is output
/// until the user arms. Disarmed again on focus loss, output-device change,
/// Stop, and after [idleTimeout] with no output (Settings → Output →
/// Auto-disarm; user decision 2026-10-18: default 20 s, 10 s – 10 min, no
/// "never").
class ArmController extends ChangeNotifier {
  static const Duration defaultIdleTimeout = Duration(seconds: 20);
  static const Duration minIdleTimeout = Duration(seconds: 10);
  static const Duration maxIdleTimeout = Duration(minutes: 10);

  final AudioOutput output;
  final DateTime Function() _now;
  Duration _idleTimeout;
  Duration get idleTimeout => _idleTimeout;

  /// Clamped to [minIdleTimeout]…[maxIdleTimeout].
  set idleTimeout(Duration d) => _idleTimeout = _clampIdle(d);

  static Duration _clampIdle(Duration d) => d < minIdleTimeout
      ? minIdleTimeout
      : (d > maxIdleTimeout ? maxIdleTimeout : d);

  ArmController(
    this.output, {
    DateTime Function()? clock,
    Duration idleTimeout = defaultIdleTimeout,
  }) : _now = clock ?? DateTime.now,
       _idleTimeout = _clampIdle(idleTimeout) {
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
      await disarm('No output for ${idleText(idleTimeout)}.');
    }
  }
}

/// "20 s", "1 min", "10 min".
String idleText(Duration d) =>
    d.inSeconds < 60 ? '${d.inSeconds} s' : '${d.inMinutes} min';

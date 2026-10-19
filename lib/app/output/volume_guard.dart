import 'dart:async';

import 'package:flutter/foundation.dart';

import 'audio_output.dart';

/// Volume warning (user decision 2026-10-14, option a): codec noise grows
/// with volume while the interrupter threshold is fixed, so high phone
/// volume can fire extra, uncounted bursts (device test 1b). The app warns;
/// it does not change the volume.
class VolumeGuard extends ChangeNotifier {
  static const String levelKey = 'volumeWarnLevel';

  /// Default: warn only at maximum volume.
  static const double defaultLevel = 1.0;

  final AudioOutput output;
  final SettingsStore? settings;
  VolumeGuard(this.output, {this.settings});

  /// Warn when volume / max ≥ [level] (0 < level ≤ 1).
  double level = defaultLevel;
  int current = 0;
  int max = 1;
  Timer? _timer;

  bool get warning => max > 0 && current / max >= level - 1e-9;

  /// The step at which the warning starts, e.g. 11 of 15.
  int get warnStep => (level * max - 1e-9).ceil().clamp(1, max);

  Future<void> load() async {
    final v = double.tryParse(await settings?.getString(levelKey) ?? '');
    if (v != null && v > 0 && v <= 1) level = v;
    await check();
  }

  Future<void> setLevel(double value) async {
    level = value.clamp(0.05, 1.0).toDouble();
    notifyListeners();
    await settings?.setString(levelKey, '$level');
    await check();
  }

  /// Sets the level so the warning starts at [step] of the maximum.
  Future<void> setWarnStep(int step) => setLevel(step / max);

  Future<void> check() async {
    final ({int current, int max}) v;
    try {
      v = await output.mediaVolume();
    } on Object {
      return; // no reading this time (platform error); try again later
    }
    if (v.max <= 0) return;
    final changed = v.current != current || v.max != max;
    current = v.current;
    max = v.max;
    if (changed) notifyListeners();
  }

  /// Polls while the app is visible (no volume broadcast is public).
  void start({Duration every = const Duration(seconds: 1)}) {
    _timer ??= Timer.periodic(every, (_) => check());
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}

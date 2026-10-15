/// Developer options state (music-and-profiles.md §4): hidden until the
/// version is tapped 7 times. While anything differs from its default, every
/// screen shows a warning.
library;

import 'package:flutter/foundation.dart';

import '../../core/render/waveform_renderer.dart';
import '../output/audio_output.dart';

enum SampleRateChoice { native, rate44100, rate48000 }

class DevOptions extends ChangeNotifier {
  static const String unlockedKey = 'devUnlocked';
  static const String sampleRateKey = 'devSampleRate';
  static const String waveformKey = 'devWaveform';
  static const int tapsToUnlock = 7;

  final SettingsStore? settings;
  DevOptions({this.settings});

  bool unlocked = false;
  int _taps = 0;

  /// Output sample rate override (default: the device's native rate).
  SampleRateChoice sampleRate = SampleRateChoice.native;

  /// Forced rate, or null for native.
  int? get forcedRate => switch (sampleRate) {
    SampleRateChoice.native => null,
    SampleRateChoice.rate44100 => 44100,
    SampleRateChoice.rate48000 => 48000,
  };

  /// Test waveform instead of the pulse train (signal-design.md §5).
  TestWaveform waveform = TestWaveform.none;

  /// True when any developer option differs from its default.
  bool get changed =>
      sampleRate != SampleRateChoice.native || waveform != TestWaveform.none;

  Future<void> load() async {
    unlocked = await settings?.getString(unlockedKey) == 'true';
    final r = await settings?.getString(sampleRateKey);
    sampleRate = SampleRateChoice.values.firstWhere(
      (c) => c.name == r,
      orElse: () => SampleRateChoice.native,
    );
    final w = await settings?.getString(waveformKey);
    waveform = TestWaveform.values.firstWhere(
      (x) => x.name == w,
      orElse: () => TestWaveform.none,
    );
    if (!unlocked) {
      sampleRate = SampleRateChoice.native;
      waveform = TestWaveform.none;
    }
    notifyListeners();
  }

  /// A tap on the version. Returns taps still needed (0 = unlocked).
  int tap() {
    if (unlocked) return 0;
    _taps++;
    if (_taps >= tapsToUnlock) {
      unlocked = true;
      settings?.setString(unlockedKey, 'true');
      notifyListeners();
      return 0;
    }
    return tapsToUnlock - _taps;
  }

  Future<void> lock() async {
    unlocked = false;
    _taps = 0;
    sampleRate = SampleRateChoice.native;
    waveform = TestWaveform.none;
    await settings?.setString(unlockedKey, 'false');
    await settings?.setString(sampleRateKey, sampleRate.name);
    await settings?.setString(waveformKey, waveform.name);
    notifyListeners();
  }

  Future<void> setSampleRate(SampleRateChoice c) async {
    sampleRate = c;
    notifyListeners();
    await settings?.setString(sampleRateKey, c.name);
  }

  Future<void> setWaveform(TestWaveform w) async {
    waveform = w;
    notifyListeners();
    await settings?.setString(waveformKey, w.name);
  }
}

/// Output options that change how everything is rendered (Settings →
/// Output). Saved on the device. While one differs from its default, every
/// screen shows the warning strip.
library;

import 'package:flutter/foundation.dart';

import 'audio_output.dart';

enum SampleRateChoice { native, rate44100, rate48000 }

class OutputOptions extends ChangeNotifier {
  static const String sampleRateKey = 'devSampleRate';

  final SettingsStore? settings;
  OutputOptions({this.settings});

  /// Output sample rate override (default: the device's native rate).
  SampleRateChoice sampleRate = SampleRateChoice.native;

  /// Forced rate, or null for native.
  int? get forcedRate => switch (sampleRate) {
    SampleRateChoice.native => null,
    SampleRateChoice.rate44100 => 44100,
    SampleRateChoice.rate48000 => 48000,
  };

  /// True when an option differs from its default.
  bool get changed => sampleRate != SampleRateChoice.native;

  Future<void> load() async {
    final r = await settings?.getString(sampleRateKey);
    sampleRate = SampleRateChoice.values.firstWhere(
      (c) => c.name == r,
      orElse: () => SampleRateChoice.native,
    );
    notifyListeners();
  }

  Future<void> setSampleRate(SampleRateChoice c) async {
    sampleRate = c;
    notifyListeners();
    await settings?.setString(sampleRateKey, c.name);
  }
}

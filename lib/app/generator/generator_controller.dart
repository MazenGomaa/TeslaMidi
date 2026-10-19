/// Generator tab (M6): runs [GeneratorSynth] in real time on the
/// low-latency output, like live mode. Every setting and the user's presets
/// are saved; output still needs Arm and starts with the lead-in of exact
/// zero (Silence before playing, 0.5–2 s).
/// Generator, player and live mode never output at the same time.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../core/generator/generator_settings.dart';
import '../../core/generator/generator_synth.dart';
import '../../core/profile/profile.dart';
import '../../core/safety/safety_engine.dart';
import '../../core/safety/safety_settings.dart';
import '../output/audio_output.dart';
import '../output/realtime_source.dart';

class GeneratorController extends RealtimeSource<GeneratorSynth> {
  static const String settingsKey = 'generatorSettings';
  static const String presetsKey = 'generatorPresets';

  final SettingsStore? store;

  GeneratorController({
    required super.output,
    required super.arm,
    required super.player,
    this.store,
  }) {
    player.addListener(_followPlayer);
  }

  GeneratorSettings settings = const GeneratorSettings();
  List<GeneratorPreset> userPresets = const [];
  List<GeneratorPreset> get presets => [...builtinPresets, ...userPresets];

  /// Whether the continuous tone runs (Shots work either way).
  bool toneOn = true;

  /// Notifies about 10 times a second while running, for the meter,
  /// scope, delay and log only; [notifyListeners] is kept for changes of
  /// settings and state, so the page does not rebuild whole every 100 ms.
  final ValueNotifier<int> display = ValueNotifier(0);

  // Display state.
  int bps = 0;
  SafetyCounters? counters;
  Float32List scope = Float32List(0);
  double scopeWindow = 0.005;

  Future<void> load() async {
    final s = await store?.getString(settingsKey);
    if (s != null) {
      try {
        settings = GeneratorSettings.fromJson(
          (jsonDecode(s) as Map).cast<String, Object?>(),
        ).clamped();
      } on FormatException {
        // Keep the defaults.
      } on TypeError {
        // Keep the defaults.
      }
    }
    final p = await store?.getString(presetsKey);
    if (p != null) {
      try {
        userPresets = [
          for (final e in jsonDecode(p) as List)
            GeneratorPreset.fromJson((e as Map).cast<String, Object?>()),
        ];
      } on FormatException {
        userPresets = const [];
      } on TypeError {
        userPresets = const [];
      }
    }
    notifyListeners();
  }

  /// Applies at once while running, and is saved.
  void update(GeneratorSettings next) {
    next = next.clamped();
    if (next == settings) return;
    settings = next;
    synth?.update(next);
    if (running && next.blockers.isNotEmpty) {
      unawaited(stop(reason: next.blockers.first));
    }
    unawaited(store?.setString(settingsKey, jsonEncode(next.toJson())));
    notifyListeners();
  }

  void setToneOn(bool on) {
    toneOn = on;
    synth?.toneOn = on;
    notifyListeners();
  }

  /// Fires the Shot pulses (starts output first if needed).
  Future<void> fire() async {
    if (!running) {
      await start(tone: false);
      if (!running) return;
    }
    synth?.fire();
  }

  /// Limits and pulse shape copied from a profile.
  void copyFromProfile(Profile p) => update(
    settings.copyWith(
      safety: p.safety,
      amplitude: p.shape.amplitude,
      width: p.shape.width,
      lobeRatio: p.shape.lobeRatio,
      ramp: p.shape.requestedRamp,
    ),
  );

  // ---- presets ----

  void loadPreset(GeneratorPreset p) => update(p.settings);

  Future<void> savePreset(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    userPresets = [
      for (final p in userPresets)
        if (p.name != trimmed) p,
      GeneratorPreset(trimmed, settings),
    ];
    await _savePresets();
  }

  Future<void> deletePreset(GeneratorPreset p) async {
    userPresets = [
      for (final q in userPresets)
        if (q.name != p.name) q,
    ];
    await _savePresets();
  }

  Future<void> _savePresets() async {
    await store?.setString(
      presetsKey,
      jsonEncode([for (final p in userPresets) p.toJson()]),
    );
    notifyListeners();
  }

  // ---- output ----

  bool _startTone = true;

  Future<void> start({bool tone = true}) {
    _startTone = tone;
    final blocked = settings.blockers;
    return startOutput(
      notArmedText: 'Arm to use the generator.',
      blocker: arm.armed && blocked.isNotEmpty ? blocked.first : null,
    );
  }

  @override
  GeneratorSynth createSynth(int rate) {
    toneOn = _startTone;
    return GeneratorSynth(
      settings,
      rate,
      polarity: player.polarity,
      toneOn: _startTone,
      leadIn: player.leadIn,
    );
  }

  @override
  Float32List render(GeneratorSynth synth, int frames) =>
      synth.renderStereo(frames);

  @override
  void poll(GeneratorSynth s) {
    bps = s.bps;
    counters = s.counters;
    scope = s.scope(scopeWindow);
    display.value++;
  }

  @override
  void clearDisplay() => bps = 0;

  void setScopeWindow(double seconds) {
    scopeWindow = seconds;
    final s = synth;
    if (s != null) scope = s.scope(seconds);
    notifyListeners();
    display.value++;
  }

  /// What the tone asks for now (bursts per second).
  double get askedRate => synth?.askedRate ?? 0;

  /// The engine's limits now (hard ranges and the gap rule applied).
  SafetySettings get effectiveSafety => settings.effectiveSafety;

  List<({double time, Verdict verdict})> eventLog() =>
      synth?.log.toList() ?? const [];

  void _followPlayer() {
    synth?.polarity = player.polarity;
  }

  @override
  void dispose() {
    player.removeListener(_followPlayer);
    display.dispose();
    super.dispose();
  }
}

/// Generator tab (M6): runs [GeneratorSynth] in real time on the
/// low-latency output, like live mode. Every setting and the user's presets
/// are saved; output still needs Arm and starts with 0.5 s of exact zero.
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
import '../output/arm_controller.dart';
import '../output/audio_output.dart';
import '../player/player_controller.dart';

class GeneratorController extends ChangeNotifier {
  static const String settingsKey = 'generatorSettings';
  static const String presetsKey = 'generatorPresets';
  static const int chunkFrames = 480;
  static const Duration pollInterval = Duration(milliseconds: 100);

  final AudioOutput output;
  final ArmController arm;
  final PlayerController player;
  final SettingsStore? store;

  /// Stops other output (live mode) before the generator starts.
  Future<void> Function()? beforeStart;

  GeneratorController({
    required this.output,
    required this.arm,
    required this.player,
    this.store,
  }) {
    _events = output.events.listen(_onEvent);
    player.addListener(_followPlayer);
  }

  late final StreamSubscription<OutputEvent> _events;

  GeneratorSettings settings = const GeneratorSettings();
  List<GeneratorPreset> userPresets = const [];
  List<GeneratorPreset> get presets => [...builtinPresets, ...userPresets];

  /// Whether the continuous tone runs (Shots work either way).
  bool toneOn = true;

  GeneratorSynth? _synth;
  int _session = 0;
  Timer? _poll;
  int _polls = 0;

  bool get running => _synth != null;
  String? message;

  // Display state.
  int bps = 0;
  SafetyCounters? counters;
  Float32List scope = Float32List(0);
  double scopeWindow = 0.005;
  ({double buffered, double? total})? delay;

  Future<void> load() async {
    final s = await store?.getString(settingsKey);
    if (s != null) {
      try {
        settings = GeneratorSettings.fromJson(
          (jsonDecode(s) as Map).cast<String, Object?>(),
        );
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
    _synth?.update(next);
    if (running && next.blockers.isNotEmpty) {
      unawaited(stop(reason: next.blockers.first));
    }
    unawaited(store?.setString(settingsKey, jsonEncode(next.toJson())));
    notifyListeners();
  }

  void setToneOn(bool on) {
    toneOn = on;
    _synth?.toneOn = on;
    notifyListeners();
  }

  /// Fires the Shot pulses (starts output first if needed).
  Future<void> fire() async {
    if (!running) {
      await start(tone: false);
      if (!running) return;
    }
    _synth?.fire();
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

  Future<void> start({bool tone = true}) async {
    if (running) return;
    if (!arm.armed) {
      message = 'Arm to use the generator.';
      notifyListeners();
      return;
    }
    final blocked = settings.blockers;
    if (blocked.isNotEmpty) {
      message = blocked.first;
      notifyListeners();
      return;
    }
    await beforeStart?.call();
    if (player.state == PlayerState.playing) await player.pause();
    final rate = player.sampleRate ?? await output.nativeSampleRate();
    final r = await output.start(rate, lowLatency: true);
    if (r != StartResult.ok) {
      message = r == StartResult.noFocus
          ? 'Another app has the audio focus. Close it and try again.'
          : 'Not armed.';
      notifyListeners();
      return;
    }
    toneOn = tone;
    final synth = GeneratorSynth(
      settings,
      rate,
      polarity: player.polarity,
      toneOn: tone,
      leadIn: player.leadIn,
    );
    _synth = synth;
    message = null;
    arm.outputActive = true;
    final session = ++_session;
    _poll = Timer.periodic(pollInterval, (_) => _update());
    notifyListeners();
    unawaited(_feed(session, synth));
  }

  Future<void> _feed(int session, GeneratorSynth synth) async {
    while (session == _session) {
      if (!arm.armed) {
        await stop(reason: arm.disarmReason);
        return;
      }
      final ok = await output.write(synth.renderStereo(chunkFrames));
      if (!ok) {
        if (session == _session) await stop();
        return;
      }
    }
  }

  void _update() {
    final s = _synth;
    if (s == null) return;
    bps = s.bps;
    counters = s.counters;
    scope = s.scope(scopeWindow);
    arm.markOutput();
    if (_polls++ % 5 == 0) {
      unawaited(
        output.delay().then((d) {
          delay = d;
        }),
      );
    }
    notifyListeners();
  }

  void setScopeWindow(double seconds) {
    scopeWindow = seconds;
    final s = _synth;
    if (s != null) scope = s.scope(seconds);
    notifyListeners();
  }

  /// What the tone asks for now (bursts per second).
  double get askedRate => _synth?.askedRate ?? 0;

  /// The engine's limits now (hard ranges and the gap rule applied).
  SafetySettings get effectiveSafety => settings.effectiveSafety;

  List<({double time, Verdict verdict})> eventLog() =>
      _synth?.log.toList() ?? const [];

  /// Stops at once (exact zero: the track is flushed).
  Future<void> stop({String? reason}) async {
    if (_synth == null && _poll == null) return;
    _session++;
    _poll?.cancel();
    _poll = null;
    _synth = null;
    bps = 0;
    delay = null;
    arm.outputActive = false;
    await output.stop();
    if (reason != null) message = reason;
    notifyListeners();
  }

  void _followPlayer() {
    _synth?.polarity = player.polarity;
  }

  Future<void> _onEvent(OutputEvent e) async {
    if (!running) return;
    final why = switch (e) {
      OutputEvent.focusLoss => 'Stopped: another app took the audio focus.',
      OutputEvent.deviceChange => 'Stopped: the audio output device changed.',
      OutputEvent.noisy => 'Stopped: audio output disconnected.',
      OutputEvent.notificationStop => 'Stopped from the notification.',
      OutputEvent.fileOpened => null,
    };
    if (why == null) return;
    await stop(reason: why);
    await arm.disarm(why);
  }

  @override
  void dispose() {
    _session++;
    _poll?.cancel();
    unawaited(_events.cancel());
    player.removeListener(_followPlayer);
    super.dispose();
  }
}

/// Live mode (M3, screens.md §3): on-screen keyboard and MIDI devices →
/// LiveSynth (same core and safety engine as files) → low-latency output.
/// The player and live mode never output at the same time.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/live/live_synth.dart';
import '../../core/live/midi_stream.dart';
import '../../core/profile/profile.dart';
import '../../core/safety/safety_engine.dart';
import '../../core/synth/music_settings.dart';
import '../output/arm_controller.dart';
import '../output/audio_output.dart';
import '../player/player_controller.dart';
import 'midi_source.dart';

class LiveController extends ChangeNotifier {
  /// 10 ms at 48 kHz: one platform write per chunk.
  static const int chunkFrames = 480;
  static const Duration pollInterval = Duration(milliseconds: 100);

  final AudioOutput output;
  final ArmController arm;
  final PlayerController player;
  final MidiSource? midi;

  LiveController({
    required this.output,
    required this.arm,
    required this.player,
    this.midi,
  }) {
    _events = output.events.listen(_onEvent);
    player.addListener(_followPlayer);
    final m = midi;
    if (m != null) {
      _bytes = m.bytes.listen(_onBytes);
      _changed = m.changed.listen((_) => refreshDevices());
    }
  }

  late final StreamSubscription<OutputEvent> _events;
  StreamSubscription<Uint8List>? _bytes;
  StreamSubscription<void>? _changed;
  final MidiStreamParser _parser = MidiStreamParser();

  LiveSynth? _synth;
  int _session = 0;
  Timer? _poll;

  bool get running => _synth != null;

  /// Stops other output (the generator) before live starts.
  Future<void> Function()? beforeStart;

  /// Output delay, refreshed while running (app buffer and, when the phone
  /// reports it, the whole path to the output device).
  ({double buffered, double? total})? delay;
  int _polls = 0;
  String? message;

  /// The keyboard's lowest C (MIDI note), shifted by octave buttons.
  int keyboardBase = 48;

  /// Sustain from the on-screen pedal.
  bool pedal = false;

  // Display state (updated ~10 times a second while running).
  int bps = 0;
  SafetyCounters? counters;
  List<SoundingNote> sounding = const [];
  Set<int> heldKeys = const {};

  // MIDI devices.
  bool midiAvailable = false;
  List<MidiDeviceEntry> devices = const [];
  bool scanning = false;

  /// Live uses the player's profile (song settings are per file), with every
  /// note at its own pitch: no single note is folded or dropped for the
  /// range (user 2026-10-15); the safety limit thins high notes.
  Profile get profile {
    final base = player.profile;
    if (!identical(base, _liveBase)) {
      _liveBase = base;
      _live = base.copyWith(
        music: base.music.copyWith(rangeMode: RangeMode.keep),
        builtIn: base.builtIn,
      );
    }
    return _live!;
  }

  Profile? _liveBase;
  Profile? _live;

  Future<void> refreshDevices() async {
    final m = midi;
    if (m == null) return;
    midiAvailable = await m.available();
    devices = midiAvailable ? await m.list() : const [];
    scanning = midiAvailable && await m.scanning();
    notifyListeners();
  }

  Future<void> openDevice(String id) async {
    final err = await midi?.open(id);
    message = err;
    await refreshDevices();
  }

  Future<void> closeDevice() async {
    await midi?.close();
    await refreshDevices();
  }

  Future<void> scan() async {
    message = await midi?.scan();
    await refreshDevices();
  }

  // ---- output ----

  Future<void> start() async {
    if (running) return;
    if (!arm.armed) {
      message = 'Arm to play live.';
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
    final synth = LiveSynth(
      profile,
      rate,
      polarity: player.polarity,
      leadIn: player.leadIn,
    );
    if (pedal) synth.sustain(0, true);
    _synth = synth;
    message = null;
    arm.outputActive = true;
    final session = ++_session;
    _poll = Timer.periodic(pollInterval, (_) => _update());
    notifyListeners();
    unawaited(_feed(session, synth));
  }

  Future<void> _feed(int session, LiveSynth synth) async {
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
    sounding = s.sounding;
    heldKeys = s.heldKeys;
    arm.markOutput();
    if (_polls++ % 5 == 0) {
      unawaited(output.delay().then((d) => delay = d));
    }
    notifyListeners();
  }

  /// The last safety decisions of the live synth (developer options); times
  /// in seconds since live output started.
  List<({double time, Verdict verdict})> eventLog() =>
      _synth?.log.toList() ?? const [];

  /// Stops live output at once (exact zero: the track is flushed).
  Future<void> stop({String? reason}) async {
    if (_synth == null && _poll == null) return;
    _session++;
    _poll?.cancel();
    _poll = null;
    _synth = null;
    sounding = const [];
    heldKeys = const {};
    delay = null;
    arm.outputActive = false;
    await output.stop();
    if (reason != null) message = reason;
    notifyListeners();
  }

  void _followPlayer() {
    final s = _synth;
    if (s == null) return;
    if (!identical(s.profile, profile)) s.setProfile(profile);
    s.polarity = player.polarity;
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

  // ---- input ----

  void _onBytes(Uint8List b) {
    final s = _synth;
    for (final m in _parser.add(b)) {
      s?.handle(m);
    }
    if (s != null) {
      heldKeys = s.heldKeys;
      sounding = s.sounding;
      notifyListeners();
    }
  }

  void keyDown(int note) {
    _synth?.noteOn(0, note, 100);
    _refreshKeys();
  }

  void keyUp(int note) {
    _synth?.noteOff(0, note);
    _refreshKeys();
  }

  void setPedal(bool down) {
    pedal = down;
    _synth?.sustain(0, down);
    _refreshKeys();
  }

  void shiftOctave(int delta) {
    keyboardBase = (keyboardBase + 12 * delta).clamp(12, 96);
    notifyListeners();
  }

  void _refreshKeys() {
    final s = _synth;
    if (s != null) {
      heldKeys = s.heldKeys;
      sounding = s.sounding;
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _session++;
    _poll?.cancel();
    unawaited(_events.cancel());
    unawaited(_bytes?.cancel());
    unawaited(_changed?.cancel());
    player.removeListener(_followPlayer);
    super.dispose();
  }
}

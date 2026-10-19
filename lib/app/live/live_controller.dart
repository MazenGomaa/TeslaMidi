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
import '../output/realtime_source.dart';
import 'midi_source.dart';

class LiveController extends RealtimeSource<LiveSynth> {
  final MidiSource? midi;

  LiveController({
    required super.output,
    required super.arm,
    required super.player,
    this.midi,
  }) {
    player.addListener(_followPlayer);
    final m = midi;
    if (m != null) {
      _bytes = m.bytes.listen(_onBytes);
      _changed = m.changed.listen((_) => refreshDevices());
    }
  }

  StreamSubscription<Uint8List>? _bytes;
  StreamSubscription<void>? _changed;
  final MidiStreamParser _parser = MidiStreamParser();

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
  /// note at its own pitch (the safety limit thins high notes).
  Profile get profile => player.profile;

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

  Future<void> start() => startOutput(notArmedText: 'Arm to play live.');

  @override
  LiveSynth createSynth(int rate) {
    final s = LiveSynth(
      profile,
      rate,
      polarity: player.polarity,
      leadIn: player.leadIn,
    );
    if (pedal) s.sustain(0, true);
    return s;
  }

  @override
  Float32List render(LiveSynth synth, int frames) => synth.renderStereo(frames);

  @override
  void poll(LiveSynth s) {
    bps = s.bps;
    counters = s.counters;
    sounding = s.sounding;
    heldKeys = s.heldKeys;
    notifyListeners();
  }

  @override
  void clearDisplay() {
    sounding = const [];
    heldKeys = const {};
  }

  void _followPlayer() {
    final s = synth;
    if (s == null) return;
    if (!identical(s.profile, profile)) s.setProfile(profile);
    s.polarity = player.polarity;
  }

  // ---- input ----

  void _onBytes(Uint8List b) {
    final s = synth;
    for (final m in _parser.add(b)) {
      s?.handle(m);
    }
    if (s != null) {
      heldKeys = s.heldKeys;
      sounding = s.sounding;
    }
    // The page redraws at the next 10 Hz update: a clock or CC flood from a
    // MIDI device no longer rebuilds it per packet (the sound is not
    // delayed: the synth already has the message).
  }

  void keyDown(int note) {
    synth?.noteOn(0, note, 100);
    _refreshKeys();
  }

  void keyUp(int note) {
    synth?.noteOff(0, note);
    _refreshKeys();
  }

  void setPedal(bool down) {
    pedal = down;
    synth?.sustain(0, down);
    _refreshKeys();
  }

  void shiftOctave(int delta) {
    keyboardBase = (keyboardBase + 12 * delta).clamp(12, 96);
    notifyListeners();
  }

  void _refreshKeys() {
    final s = synth;
    if (s != null) {
      heldKeys = s.heldKeys;
      sounding = s.sounding;
    }
    notifyListeners();
  }

  @override
  void dispose() {
    unawaited(_bytes?.cancel());
    unawaited(_changed?.cancel());
    player.removeListener(_followPlayer);
    super.dispose();
  }
}

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tesla_midi/app/live/live_controller.dart';
import 'package:tesla_midi/app/live/midi_source.dart';
import 'package:tesla_midi/app/output/arm_controller.dart';
import 'package:tesla_midi/app/output/audio_output.dart';
import 'package:tesla_midi/app/player/player_controller.dart';
import 'package:tesla_midi/core/synth/music_settings.dart';

import 'player_controller_test.dart'
    show FakeFiles, FakeOutput, inline, twoSecondSong;

class FakeMidi implements MidiSource {
  final bytes$ = StreamController<Uint8List>.broadcast();
  final changed$ = StreamController<void>.broadcast();
  String? opened;
  @override
  Future<bool> available() async => true;
  @override
  Future<List<MidiDeviceEntry>> list() async => [
    MidiDeviceEntry('7', 'Test keys', 'usb', opened == '7'),
  ];
  @override
  Future<String?> open(String id) async {
    opened = id;
    return null;
  }

  @override
  Future<void> close() async => opened = null;
  @override
  Future<String?> scan() async => null;
  @override
  Future<bool> scanning() async => false;
  @override
  Stream<Uint8List> get bytes => bytes$.stream;
  @override
  Stream<void> get changed => changed$.stream;
}

void main() {
  late FakeOutput out;
  late ArmController arm;
  late PlayerController player;
  late FakeMidi midi;
  late LiveController live;

  setUp(() {
    out = FakeOutput()..aheadLimit = 4800; // the track's buffer: back-pressure
    arm = ArmController(out);
    player = PlayerController(
      output: out,
      files: FakeFiles(),
      arm: arm,
      compute: inline,
    );
    midi = FakeMidi();
    live = LiveController(output: out, arm: arm, player: player, midi: midi);
    player.beforePlay = live.stop;
  });

  tearDown(() async {
    await live.stop();
    live.dispose();
    player.dispose();
  });

  /// Lets the feed loop write until it waits on the buffer, then "plays"
  /// [frames] so it can continue.
  Future<void> play(int frames) async {
    for (var done = 0; done < frames; done += 4800) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
      out.playedFrames += 4800;
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }

  bool anyPulse(int from) => out.samples.skip(from).any((v) => v != 0);

  test('needs Arm; starts in low-latency mode with 0.5 s of zero', () async {
    await live.start();
    expect(live.running, isFalse);
    expect(live.message, 'Arm to play live.');
    await arm.arm();
    await live.start();
    expect(live.running, isTrue);
    expect(out.lastLowLatency, isTrue);
    live.keyDown(69);
    await play(24000 - 9600); // still inside the first 0.5 s
    expect(out.samples.take(24000).every((v) => v == 0), isTrue);
    await play(48000);
    expect(anyPulse(24000), isTrue);
    expect(live.sounding.single.note, 69);
  });

  test('Stop silences at once; a released key stops sounding', () async {
    await arm.arm();
    await live.start();
    live.keyDown(69);
    await play(48000);
    live.keyUp(69);
    expect(live.sounding, isEmpty);
    await live.stop();
    expect(out.running, isFalse);
    expect(live.running, isFalse);
  });

  test('the player and live mode never output together', () async {
    await player.load('song.mid', twoSecondSong());
    await arm.arm();
    await live.start();
    expect(live.running, isTrue);
    await player.play();
    expect(live.running, isFalse); // play stopped live first
    expect(player.state, PlayerState.playing);
    await live.start();
    expect(player.state, PlayerState.paused); // live paused the player
    expect(live.running, isTrue);
  });

  test('focus loss stops live and disarms', () async {
    await arm.arm();
    await live.start();
    out.events$.add(OutputEvent.focusLoss);
    await pumpEventQueue();
    expect(live.running, isFalse);
    expect(arm.armed, isFalse);
    expect(live.message, contains('audio focus'));
  });

  test('the notification Stop stops live and disarms', () async {
    await arm.arm();
    await live.start();
    out.events$.add(OutputEvent.notificationStop);
    await pumpEventQueue();
    expect(live.running, isFalse);
    expect(arm.armed, isFalse);
  });

  test('a MIDI device plays notes; the pedal sustains', () async {
    await live.refreshDevices();
    expect(live.devices.single.name, 'Test keys');
    await live.openDevice('7');
    expect(live.devices.single.open, isTrue);
    await arm.arm();
    await live.start();
    midi.bytes$.add(Uint8List.fromList([0x90, 64, 100]));
    await pumpEventQueue();
    expect(live.sounding.single.note, 64);
    live.setPedal(true);
    midi.bytes$.add(Uint8List.fromList([0x80, 64, 0]));
    await pumpEventQueue();
    expect(live.sounding.single.note, 64); // held by the pedal
    live.setPedal(false);
    expect(live.sounding, isEmpty);
  });

  test('a profile change applies to live output at once', () async {
    await arm.arm();
    await live.start();
    final other = player.profiles[1];
    await player.selectProfile(other);
    expect(live.profile.name, other.name);
    // Live keeps every note at its pitch, whatever the profile says.
    expect(live.profile.music.rangeMode, RangeMode.keep);
  });

  test('octave buttons move the keyboard and stay in range', () {
    final base = live.keyboardBase;
    live.shiftOctave(1);
    expect(live.keyboardBase, base + 12);
    for (var i = 0; i < 20; i++) {
      live.shiftOctave(-1);
    }
    expect(live.keyboardBase, 12);
  });

  test('live never folds a note: above the range it keeps its pitch', () async {
    await arm.arm();
    await live.start();
    live.keyDown(81); // A5 880 Hz, above Bring-up's 400 Hz
    expect(live.sounding.single.frequency, closeTo(880, 1e-9));
  });
}

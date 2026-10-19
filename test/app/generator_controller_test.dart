import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tesla_midi/app/generator/generator_controller.dart';
import 'package:tesla_midi/app/live/live_controller.dart';
import 'package:tesla_midi/app/output/arm_controller.dart';
import 'package:tesla_midi/app/output/audio_output.dart';
import 'package:tesla_midi/app/player/player_controller.dart';
import 'package:tesla_midi/core/generator/generator_settings.dart';
import 'package:tesla_midi/core/safety/safety_engine.dart';
import 'package:tesla_midi/core/safety/safety_settings.dart';

import 'player_controller_test.dart'
    show FakeFiles, FakeOutput, FakeSettings, inline, twoSecondSong;

void main() {
  late FakeOutput out;
  late ArmController arm;
  late PlayerController player;
  late LiveController live;
  late FakeSettings store;
  late GeneratorController gen;

  setUp(() {
    out = FakeOutput()..aheadLimit = 4800;
    arm = ArmController(out);
    player = PlayerController(
      output: out,
      files: FakeFiles(),
      arm: arm,
      compute: inline,
    );
    live = LiveController(output: out, arm: arm, player: player);
    store = FakeSettings();
    gen = GeneratorController(
      output: out,
      arm: arm,
      player: player,
      store: store,
    );
  });

  tearDown(() async {
    await gen.stop();
    await live.stop();
    gen.dispose();
    live.dispose();
    player.dispose();
  });

  Future<void> play(int frames) async {
    for (var done = 0; done < frames; done += 4800) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
      out.playedFrames += 4800;
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }

  test('needs Arm; low latency; 0.5 s of exact zero, then pulses', () async {
    await gen.start();
    expect(gen.running, isFalse);
    expect(gen.message, contains('Arm'));
    await arm.arm();
    await gen.start();
    expect(gen.running, isTrue);
    expect(out.lastLowLatency, isTrue);
    await play(48000 * 2);
    expect(out.samples.take(24000).every((v) => v == 0), isTrue);
    expect(out.samples.skip(24000).any((v) => v != 0), isTrue);
    await gen.stop();
    expect(out.running, isFalse);
  });

  test('pass-through blockers stop it from starting', () async {
    await arm.arm();
    gen.update(gen.settings.copyWith(passThrough: true));
    await gen.start();
    expect(gen.running, isFalse);
    expect(gen.message, contains('on-time'));
    gen.update(
      gen.settings.copyWith(
        polarityChecked: true,
        safety: const SafetySettings(onTime: 100e-6),
      ),
    );
    await gen.start();
    expect(gen.running, isTrue);
  });

  test('settings and presets are saved and restored', () async {
    gen.update(gen.settings.copyWith(frequency: 333, gate: GateMode.time));
    await gen.savePreset('Bench A');
    final again = GeneratorController(
      output: out,
      arm: arm,
      player: player,
      store: store,
    );
    await again.load();
    expect(again.settings.frequency, 333);
    expect(again.settings.gate, GateMode.time);
    expect(again.userPresets.single.name, 'Bench A');
    expect(again.presets.length, builtinPresets.length + 1);
    await again.deletePreset(again.userPresets.single);
    expect(again.userPresets, isEmpty);
    again.dispose();
    // Garbage in storage: defaults, no crash.
    store.values[GeneratorController.settingsKey] = '{not json';
    final third = GeneratorController(output: out, arm: arm, player: player);
    await third.load();
    expect(jsonEncode(third.settings.toJson()), isNotEmpty);
    third.dispose();
  });

  test('generator, live and the player never output together', () async {
    await player.load('song.mid', twoSecondSong());
    await arm.arm();
    await gen.start();
    expect(gen.running, isTrue);
    await live.start();
    expect(gen.running, isFalse);
    expect(live.running, isTrue);
    await gen.start();
    expect(live.running, isFalse);
    expect(gen.running, isTrue);
    await player.play();
    expect(gen.running, isFalse);
    await gen.start();
    expect(player.state, PlayerState.paused);
  });

  test('Shot starts output with the tone off and sends N pulses', () async {
    await arm.arm();
    gen.update(gen.settings.copyWith(shots: 3, frequency: 100));
    await gen.fire();
    expect(gen.running, isTrue);
    expect(gen.toneOn, isFalse);
    await play(48000);
    expect(
      gen.eventLog().where((e) => e.verdict == Verdict.accepted).length,
      3,
    );
  });

  test('focus loss stops the generator and disarms', () async {
    await arm.arm();
    await gen.start();
    out.events$.add(OutputEvent.focusLoss);
    await pumpEventQueue();
    expect(gen.running, isFalse);
    expect(arm.armed, isFalse);
  });

  test('copy limits and shape from a profile', () async {
    final p = player.profiles.firstWhere((p) => p.safety.onTime != null);
    gen.copyFromProfile(p);
    expect(gen.settings.safety.maxBps, p.safety.maxBps);
    expect(gen.settings.safety.onTime, p.safety.onTime);
    expect(gen.settings.width, p.shape.width);
  });

  group('one output owner (M9: review H1, M5, M6)', () {
    Future<void> load() async {
      await player.load('song.mid', twoSecondSong());
      await arm.arm();
    }

    test(
      'Play while live is still starting: only the player outputs',
      () async {
        await load();
        out.startGate = Completer<void>();
        final liveStart = live.start();
        await pumpEventQueue();
        final playing = player.play();
        await pumpEventQueue();
        out.startGate!.complete();
        out.startGate = null;
        await liveStart;
        await playing;
        await play(9600);
        expect(live.running, isFalse);
        expect(player.state, PlayerState.playing);
        expect(arm.session.holder, same(player));
      },
    );

    test(
      'live start while Play is still starting: only live outputs',
      () async {
        await load();
        out.startGate = Completer<void>();
        final playing = player.play();
        await pumpEventQueue();
        final liveStart = live.start();
        await pumpEventQueue();
        out.startGate!.complete();
        out.startGate = null;
        await playing;
        await liveStart;
        await play(9600);
        expect(live.running, isTrue);
        expect(player.state, isNot(PlayerState.playing));
        expect(arm.session.holder, same(live));
      },
    );

    test('generator start during a pending Play wins; the player never '
        'writes', () async {
      await load();
      out.startGate = Completer<void>();
      final playing = player.play();
      await pumpEventQueue();
      final g = gen.start();
      await pumpEventQueue();
      out.startGate!.complete();
      out.startGate = null;
      await playing;
      await g;
      await play(48000);
      // Only the generator's stream: 0.5 s exact zero then its pulses.
      expect(gen.running, isTrue);
      expect(player.state, isNot(PlayerState.playing));
      expect(out.samples.take(24000).every((v) => v == 0), isTrue);
    });

    test('Play double tap starts once', () async {
      await load();
      out.startGate = Completer<void>();
      final a = player.play();
      final b = player.play();
      out.startGate!.complete();
      out.startGate = null;
      await a;
      await b;
      expect(out.starts, 1);
      expect(player.state, PlayerState.playing);
    });

    test(
      'Disarm during the start: not left "playing" without output',
      () async {
        await load();
        out.startGate = Completer<void>();
        final a = player.play();
        await pumpEventQueue();
        await arm.disarm('Disarmed by you.');
        out.startGate!.complete();
        out.startGate = null;
        await a;
        await pumpEventQueue();
        expect(player.state, isNot(PlayerState.playing));
        expect(out.running, isFalse);
      },
    );

    test('Pause during the start cancels it', () async {
      await load();
      out.startGate = Completer<void>();
      final a = player.play();
      await pumpEventQueue();
      await player.pause();
      out.startGate!.complete();
      out.startGate = null;
      await a;
      await pumpEventQueue();
      expect(player.state, PlayerState.ready);
      expect(arm.session.holder, isNull);
    });

    test('loading a song while live plays does not stop live', () async {
      await arm.arm();
      await live.start();
      final stops = out.stops;
      await player.load('song.mid', twoSecondSong());
      expect(live.running, isTrue);
      expect(out.stops, stops);
      expect(out.running, isTrue);
    });

    test('noisy and notification Stop stop the holder and disarm', () async {
      for (final e in [OutputEvent.noisy, OutputEvent.notificationStop]) {
        await arm.arm();
        await live.start();
        out.events$.add(e);
        await pumpEventQueue();
        expect(live.running, isFalse, reason: '$e');
        expect(arm.armed, isFalse, reason: '$e');
        expect(out.nativeArmed, isFalse, reason: '$e');
      }
    });

    test('screen off (power button) stops whatever plays and disarms, '
        'also when nothing plays (user 2026-10-19)', () async {
      await load();
      await player.play();
      await play(9600);
      expect(player.state, PlayerState.playing);
      out.events$.add(OutputEvent.screenOff);
      await pumpEventQueue();
      expect(player.state, PlayerState.paused);
      expect(player.message, 'Stopped: the screen was turned off.');
      expect(arm.armed, isFalse);
      expect(out.nativeArmed, isFalse);
      expect(out.running, isFalse);
      // Live and the generator stop the same way; armed idle disarms too.
      for (final start in <Future<void> Function()>[
        live.start,
        gen.start,
        () async {},
      ]) {
        await arm.arm();
        await start();
        out.events$.add(OutputEvent.screenOff);
        await pumpEventQueue();
        expect(live.running || gen.running, isFalse);
        expect(arm.armed, isFalse);
        expect(arm.disarmReason, 'Stopped: the screen was turned off.');
      }
    });

    test('Stop everywhere stops whichever source holds the output', () async {
      await arm.arm();
      await gen.start();
      await arm.session.stopAll();
      expect(gen.running, isFalse);
      expect(out.running, isFalse);
      expect(arm.outputActive, isFalse);
    });
  });
}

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
    player.beforePlay = () async {
      await live.stop();
      await gen.stop();
    };
    live.beforeStart = gen.stop;
    gen.beforeStart = live.stop;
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
}

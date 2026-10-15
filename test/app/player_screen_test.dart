import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tesla_midi/app/output/arm_controller.dart';
import 'package:tesla_midi/app/output/audio_output.dart';
import 'package:tesla_midi/app/player/player_controller.dart';
import 'package:tesla_midi/app/output/volume_guard.dart';
import 'package:tesla_midi/app/player/player_screen.dart';
import 'package:tesla_midi/core/render/pulse_renderer.dart';

import 'player_controller_test.dart'
    show FakeFiles, FakeOutput, inline, twoSecondSong;

void main() {
  testWidgets('player: disarmed at start, Stop always visible, '
      'arm → open → play updates the meter and counters', (tester) async {
    // Phone-sized window (the default 800×600 test view hides the meter).
    tester.view.physicalSize = const Size(1080, 3000);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    final out = FakeOutput();
    final files = FakeFiles()..next = PickedFile('scale.mid', twoSecondSong());
    final arm = ArmController(out);
    final player = PlayerController(
      output: out,
      files: files,
      arm: arm,
      compute: inline,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerScreen(player: player, arm: arm),
      ),
    );

    expect(find.text('Disarmed'), findsOneWidget);
    expect(find.byKey(const Key('stop')), findsOneWidget);
    final play = find.byKey(const Key('playPause'));
    expect(tester.widget<FilledButton>(play).onPressed, isNull);

    await tester.tap(find.byKey(const Key('open')));
    await tester.pumpAndSettle();
    expect(find.text('scale.mid'), findsOneWidget);
    expect(find.text('Arm to play.'), findsOneWidget);
    expect(tester.widget<FilledButton>(play).onPressed, isNull);

    // Polarity can be switched while stopped.
    expect(player.polarity, OutputPolarity.normal);
    await tester.tap(find.text('Inverted'));
    await tester.pumpAndSettle();
    expect(player.polarity, OutputPolarity.inverted);
    await tester.tap(find.text('Normal'));
    await tester.pumpAndSettle();
    expect(player.polarity, OutputPolarity.normal);

    await tester.tap(find.byKey(const Key('arm')));
    await tester.pumpAndSettle();
    expect(find.text('ARMED'), findsOneWidget);
    expect(tester.widget<FilledButton>(play).onPressed, isNotNull);

    await tester.tap(play);
    await tester.pump();
    expect(player.state, PlayerState.playing);
    // 1.5 s of output played (0.5 s silence + 1 s of a 220 Hz note).
    out.playedFrames = 72000;
    await tester.pump(PlayerController.pollInterval);
    await tester.pump();
    expect(find.text('Pause'), findsOneWidget);
    final sent = tester.widget<Text>(find.byKey(const Key('sent'))).data;
    // Bursts at song time 0, 1/220, …, 1.0 s inclusive.
    expect(int.parse(sent!), 221);
    final bps = tester.widget<Text>(find.byKey(const Key('bps'))).data;
    expect(int.parse(bps!), inInclusiveRange(219, 221));

    await tester.tap(find.byKey(const Key('stop')));
    await tester.pump();
    expect(out.running, isFalse);
    expect(find.text('Disarmed'), findsOneWidget); // Stop disarms (Q-S6)
    expect(find.text('Stopped.'), findsOneWidget);
    player.dispose();
  });

  testWidgets('volume warning shows at or above the level', (tester) async {
    tester.view.physicalSize = const Size(1080, 3000);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    final out = FakeOutput()
      ..maxVolume = 15
      ..volume = 15;
    final arm = ArmController(out);
    final player = PlayerController(
      output: out,
      files: FakeFiles(),
      arm: arm,
      compute: inline,
    );
    final volume = VolumeGuard(out);
    await volume.check();
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerScreen(player: player, arm: arm, volume: volume),
      ),
    );
    expect(find.byKey(const Key('volumeWarning')), findsOneWidget);
    await tester.tap(find.byTooltip('Warn later'), warnIfMissed: false);
    await tester.pump();
    // Already at the maximum step: "Warn later" is disabled; lower the volume.
    out.volume = 11;
    await volume.check();
    await tester.pump();
    expect(find.byKey(const Key('volumeWarning')), findsNothing);
    await tester.tap(find.byTooltip('Warn earlier'));
    await tester.pump();
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.byTooltip('Warn earlier'));
      await tester.pump();
    }
    expect(volume.warnStep, 11);
    expect(find.byKey(const Key('volumeWarning')), findsOneWidget);
    player.dispose();
    volume.dispose();
  });
}

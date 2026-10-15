import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_test/flutter_test.dart';
import 'package:tesla_midi/app/output/audio_output.dart';
import 'package:tesla_midi/app/ui/more/help_page.dart';
import 'package:tesla_midi/app/ui/live/live_page.dart';
import 'package:tesla_midi/app/ui/player/player_page.dart';
import 'package:tesla_midi/app/ui/theme.dart';
import 'package:tesla_midi/core/tunes/builtin_tunes.dart';
import 'package:tesla_midi/main.dart';

import 'player_controller_test.dart'
    show FakeFiles, FakeOutput, FakeSettings, twoSecondSong;

/// The whole app with fakes (no platform channels, no isolates needed for
/// small songs: the pass runs in an isolate, so pump with runAsync).
Future<(FakeOutput, FakeFiles)> pumpApp(
  WidgetTester tester, {
  FakeOutput? output,
}) async {
  tester.view.physicalSize = const Size(1080, 2400); // 432×960 dp
  tester.view.devicePixelRatio = 2.5;
  addTearDown(tester.view.reset);
  final out = output ?? FakeOutput();
  final files = FakeFiles();
  await tester.pumpWidget(
    TeslaMidiApp(output: out, files: files, settings: FakeSettings()),
  );
  await tester.pump();
  return (out, files);
}

/// Lets isolate work (the event pass) finish, then settles the UI.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// A channel toggle is "on" when it is filled with the legend colour.
bool selected(WidgetTester tester, String key) {
  final b = tester.widget<OutlinedButton>(find.byKey(Key(key)));
  return b.style?.backgroundColor?.resolve({}) == Tokens.legend;
}

Future<void> unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  testWidgets('safety rail: Disarmed at start, Arm and Stop on every tab', (
    tester,
  ) async {
    await pumpApp(tester);
    for (final tab in ['Player', 'Library', 'Live', 'Settings']) {
      await tester.tap(find.byKey(Key('tab$tab')));
      await tester.pump();
      expect(find.byKey(const Key('arm')), findsOneWidget, reason: tab);
      expect(find.byKey(const Key('stop')), findsOneWidget, reason: tab);
    }
    expect(find.text('Disarmed'), findsOneWidget);
    await tester.tap(find.byKey(const Key('arm')));
    await tester.pump();
    expect(find.text('Armed'), findsOneWidget);
    await tester.tap(find.byKey(const Key('stop')));
    await tester.pump();
    expect(find.text('Disarmed'), findsOneWidget);
    expect(find.text('Stopped.'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('player: open, arm, play updates meter; Stop silences and '
      'disarms', (tester) async {
    final (out, files) = await pumpApp(tester);
    files.next = PickedFile('scale.mid', twoSecondSong());
    await tester.tap(find.byKey(const Key('open')));
    await settle(tester);
    expect(find.text('scale.mid'), findsOneWidget);
    final play = find.byKey(const Key('playPause'));
    expect(tester.widget<FilledButton>(play).onPressed, isNull);

    await tester.tap(find.byKey(const Key('arm')));
    await tester.pump();
    expect(tester.widget<FilledButton>(play).onPressed, isNotNull);
    await tester.tap(play);
    await settle(tester);
    expect(out.running, isTrue);
    out.playedFrames = 72000; // 0.5 s silence + 1 s of 220 Hz
    await settle(tester);
    final sent = tester.widget<Text>(find.byKey(const Key('sent'))).data!;
    expect(int.parse(sent), 221);
    expect(find.bySemanticsLabel('Pause'), findsOneWidget);
    expect(find.byKey(const Key('scope')), findsOneWidget);

    await tester.tap(find.byKey(const Key('stop')));
    await tester.pump();
    expect(out.running, isFalse);
    expect(find.text('Disarmed'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('volume warning on the player; level set under More', (
    tester,
  ) async {
    final out = FakeOutput()
      ..maxVolume = 15
      ..volume = 15;
    await pumpApp(tester, output: out);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(seconds: 2));
    expect(find.byKey(const Key('volumeWarning')), findsOneWidget);
    await tester.tap(find.byKey(const Key('tabSettings')));
    await tester.pump();
    for (var i = 0; i < 4; i++) {
      await tester.tap(find.byTooltip('Warn earlier'));
      await tester.pump();
    }
    expect(find.textContaining('Warn from volume 11 of 15'), findsOneWidget);
    out.volume = 10;
    await tester.pump(const Duration(seconds: 2));
    await tester.tap(find.byKey(const Key('tabPlayer')));
    await tester.pump();
    expect(find.byKey(const Key('volumeWarning')), findsNothing);
    await unmount(tester);
  });

  testWidgets('song settings: channel rows apply at once and are kept', (
    tester,
  ) async {
    final (_, files) = await pumpApp(tester);
    final tune = builtInTunes.firstWhere((t) => t.id == 'melody_bass');
    files.next = PickedFile(tune.fileName, tune.bytes);
    await tester.tap(find.byKey(const Key('open')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('songSettings')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('channel0')), findsOneWidget);
    // Pushed pages keep the safety rail (Stop on every screen).
    expect(find.byKey(const Key('stop')), findsOneWidget);
    expect(find.byKey(const Key('arm')), findsOneWidget);
    expect(find.byKey(const Key('channel1')), findsOneWidget);
    await tester.tap(find.byKey(const Key('lead1')));
    await settle(tester);
    expect(selected(tester, 'lead1'), isTrue);
    await tester.tap(find.byKey(const Key('mute0')));
    await settle(tester);
    expect(selected(tester, 'mute0'), isTrue);
    await unmount(tester);
  });

  testWidgets('library: a built-in tune opens in the player', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.byKey(const Key('tabLibrary')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('tune_scale')));
    await settle(tester);
    expect(find.text('scale.mid'), findsOneWidget); // back on the Player
    expect(find.byKey(const Key('playPause')), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('help shows the required safety text', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.byKey(const Key('tabSettings')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('openHelp')));
    await tester.pumpAndSettle();
    expect(find.text(requiredSafetyText), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('7 taps on the version unlock developer options', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.byKey(const Key('tabSettings')));
    await tester.pump();
    expect(find.byKey(const Key('openDev')), findsNothing);
    final version = find.byKey(const Key('version'));
    await tester.ensureVisible(version);
    for (var i = 0; i < 7; i++) {
      await tester.tap(version);
      await tester.pump();
    }
    expect(find.byKey(const Key('openDev')), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('developer options: warning strip, test signal into the '
      'player, turn off', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.byKey(const Key('tabSettings')));
    await tester.pump();
    final version = find.byKey(const Key('version'));
    await tester.ensureVisible(version);
    for (var i = 0; i < 7; i++) {
      await tester.tap(version);
      await tester.pump();
    }
    await tester.tap(find.byKey(const Key('openDev')));
    await settle(tester);
    expect(find.byKey(const Key('shellWarning')), findsNothing);
    await tester.tap(find.byKey(const Key('wave_square')));
    await settle(tester);
    expect(find.byKey(const Key('shellWarning')), findsOneWidget);
    await tester.tap(find.byKey(const Key('wave_none')));
    await settle(tester);
    expect(find.byKey(const Key('shellWarning')), findsNothing);
    await tester.tap(find.byKey(const Key('sigSingle')));
    await settle(tester);
    expect(find.text('Test: single pulse every second'), findsOneWidget);
    await tester.tap(find.byKey(const Key('tabSettings')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('openDev')));
    await settle(tester);
    final off = find.byKey(const Key('devOff'));
    await tester.scrollUntilVisible(
      off,
      300,
      scrollable: find
          .descendant(
            of: find.byKey(const Key('devList')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.tap(off);
    await settle(tester);
    expect(find.byKey(const Key('openDev')), findsNothing);
    await unmount(tester);
  });

  testWidgets('player and live fit one small screen: nothing scrolls', (
    tester,
  ) async {
    final (_, files) = await pumpApp(tester);
    tester.view.physicalSize = const Size(1080, 2220); // 360×740 dp
    tester.view.devicePixelRatio = 3;
    await tester.pump();
    final tune = builtInTunes.firstWhere((t) => t.id == 'melody_bass');
    files.next = PickedFile(tune.fileName, tune.bytes);
    await tester.tap(find.byKey(const Key('open')));
    await settle(tester);
    expect(
      find.descendant(
        of: find.byType(PlayerPage),
        matching: find.byType(Scrollable),
      ),
      findsNothing,
    );
    await tester.tap(find.byKey(const Key('tabLive')));
    await tester.pump();
    expect(
      find.descendant(
        of: find.byType(LivePage),
        matching: find.byType(Scrollable),
      ),
      findsNothing,
    );
    // Any overflow above would have failed the test.
    await unmount(tester);
  });
}

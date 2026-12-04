import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_test/flutter_test.dart';
import 'package:tesla_midi/app/output/audio_output.dart';
import 'package:tesla_midi/app/ui/library/library_page.dart';
import 'package:tesla_midi/app/ui/live/live_page.dart';
import 'package:tesla_midi/app/ui/player/player_page.dart';
import 'package:tesla_midi/app/ui/profiles/profile_editor.dart';
import 'package:tesla_midi/app/ui/settings/help_page.dart';
import 'package:tesla_midi/app/ui/settings/settings_page.dart';
import 'package:tesla_midi/app/ui/theme.dart';
import 'package:tesla_midi/core/profile/builtin_profiles.dart';
import 'package:tesla_midi/core/profile/profile.dart';
import 'package:tesla_midi/core/render/pulse_shape.dart';
import 'package:tesla_midi/core/synth/music_settings.dart';
import 'package:tesla_midi/core/tunes/builtin_tunes.dart';
import 'package:tesla_midi/main.dart';

import '../support/midi_builder.dart';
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

  testWidgets('song settings: part cards apply at once and are kept', (
    tester,
  ) async {
    final (_, files) = await pumpApp(tester);
    final tune = builtInTunes.firstWhere((t) => t.id == 'melody_bass');
    files.next = PickedFile(tune.fileName, tune.bytes);
    await tester.tap(find.byKey(const Key('open')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('songSettings')));
    await tester.pumpAndSettle();
    // One track, two channels: two parts, no track header.
    expect(find.byKey(const Key('part0')), findsOneWidget);
    // Pushed pages keep the safety rail (Stop on every screen).
    expect(find.byKey(const Key('stop')), findsOneWidget);
    expect(find.byKey(const Key('arm')), findsOneWidget);
    expect(find.byKey(const Key('part1')), findsOneWidget);
    expect(find.byKey(const Key('trackHeader0')), findsNothing);
    await tester.tap(find.byKey(const Key('partLead1')));
    await settle(tester);
    expect(selected(tester, 'partLead1'), isTrue);
    await tester.tap(find.byKey(const Key('partMute0')));
    await settle(tester);
    expect(selected(tester, 'partMute0'), isTrue);
    await unmount(tester);
  });

  // The Profile box's floating label was cut off under the app bar at the
  // top of the list (user's phone, 2026-10-21).
  testWidgets('song settings: the Profile label is not clipped at the top', (
    tester,
  ) async {
    final (_, files) = await pumpApp(tester);
    final tune = builtInTunes.firstWhere((t) => t.id == 'melody_bass');
    files.next = PickedFile(tune.fileName, tune.bytes);
    await tester.tap(find.byKey(const Key('open')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('songSettings')));
    await tester.pumpAndSettle();
    final list = tester.getRect(find.byKey(const Key('songSettingsList')));
    final label = tester.getRect(
      find.descendant(
        of: find.byKey(const Key('songProfile')),
        matching: find.text('Profile'),
      ),
    );
    expect(label.top, greaterThanOrEqualTo(list.top));
    await unmount(tester);
  });

  // User 2026-10-21: the drum track looked playable (its Mute off) while
  // channel 10 was muted. M16: the drum part's own card shows the mute.
  testWidgets('song settings: the drum part shows its default mute; one '
      'colour per part', (tester) async {
    final (_, files) = await pumpApp(tester);
    final melody = TrackBuilder()
      ..trackName(0, 'Melody')
      ..noteOn(0, 0, 72, 100)
      ..noteOff(960, 0, 72);
    final drums = TrackBuilder()
      ..trackName(0, 'Beat')
      ..noteOn(0, 9, 36, 100)
      ..noteOff(960, 9, 36);
    files.next = PickedFile(
      'with_drums.mid',
      smf(format: 1, division: 480, tracks: [melody.build(), drums.build()]),
    );
    await tester.tap(find.byKey(const Key('open')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('songSettings')));
    await tester.pumpAndSettle();
    final list = find.byKey(const Key('songSettingsList'));
    await tester.scrollUntilVisible(
      find.byKey(const Key('partMute25')), // track 1, channel 10
      200,
      scrollable: find
          .descendant(of: list, matching: find.byType(Scrollable))
          .first,
    );
    await tester.pumpAndSettle();
    Color swatch(String key) =>
        (tester
                    .widget<Container>(
                      find.descendant(
                        of: find.byKey(Key(key)),
                        matching: find.byType(Container),
                      ),
                    )
                    .decoration!
                as BoxDecoration)
            .color!;

    expect(selected(tester, 'partMute25'), isTrue);
    expect(selected(tester, 'partMute0'), isFalse);
    expect(swatch('partSwatch0'), Tokens.traceYellow);
    expect(swatch('partSwatch25'), Tokens.legendDim);
    await tester.tap(find.byKey(const Key('partMute25')));
    await settle(tester);
    expect(selected(tester, 'partMute25'), isFalse);
    // Solo the melody: the drum card says why it is silent.
    await tester.tap(find.byKey(const Key('partSolo0')));
    await settle(tester);
    expect(find.byKey(const Key('partSilent25')), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('song settings: shared channels, track header, long-press '
      'sheet per part', (tester) async {
    final (_, files) = await pumpApp(tester);
    // Melody and bass on channel 1 in two tracks; the bass track also has a
    // note on channel 2.
    final melody = TrackBuilder()
      ..trackName(0, 'Melody')
      ..noteOn(0, 0, 72, 100)
      ..noteOff(960, 0, 72);
    final bass = TrackBuilder()
      ..trackName(0, 'Bass')
      ..noteOn(0, 0, 48, 100)
      ..noteOn(0, 1, 50, 100)
      ..noteOff(960, 0, 48)
      ..noteOff(0, 1, 50);
    files.next = PickedFile(
      'two_tracks.mid',
      smf(format: 1, division: 480, tracks: [melody.build(), bass.build()]),
    );
    await tester.tap(find.byKey(const Key('open')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('songSettings')));
    await tester.pumpAndSettle();
    final list = find.byKey(const Key('songSettingsList'));
    final scrollable = find
        .descendant(of: list, matching: find.byType(Scrollable))
        .first;
    Future<void> show(String key) async {
      await tester.scrollUntilVisible(
        find.byKey(Key(key)),
        200,
        scrollable: scrollable,
      );
      await tester.pumpAndSettle();
    }

    await show('partShared0');
    expect(
      tester.widget<Text>(find.byKey(const Key('partShared0'))).data,
      'ch 1 shared with Bass · ch 1: Lead, Octave and Level apply to both.',
    );
    // The bass track uses two channels and has no programs: its parts are
    // "track name · ch n", not two cards both called "Bass".
    await show('part17');
    expect(
      find.descendant(
        of: find.byKey(const Key('part17')),
        matching: find.text('Bass · ch 2'),
      ),
      findsOneWidget,
    );
    expect(find.byKey(const Key('trackHeader0')), findsNothing); // 1 channel
    await show('trackMute1');
    await tester.tap(find.byKey(const Key('trackMute1')));
    await settle(tester);
    await show('partMute17');
    expect(selected(tester, 'partMute16'), isTrue);
    expect(selected(tester, 'partMute17'), isTrue);
    expect(selected(tester, 'trackMute1'), isTrue);
    expect(selected(tester, 'partMute0'), isFalse);
    // Back to the player: long-press the melody note (top row) for its
    // part; Mute there mutes the part.
    await tester.pageBack();
    await tester.pumpAndSettle();
    final scope = find.byKey(const Key('scopeDrag'));
    final box = tester.getRect(scope);
    await tester.longPressAt(
      Offset(box.left + box.width * 0.3, box.top + (box.height - 36) * 0.06),
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.byKey(const Key('noteSheetTitle'))).data,
      'Melody · Track 1 · ch 1',
    );
    await tester.tap(find.byKey(const Key('noteMutePart')));
    await settle(tester);
    expect(selected(tester, 'noteMutePart'), isTrue);
    await unmount(tester);
  });

  testWidgets('profile editor: Voices offers All (16)', (tester) async {
    Profile? saved;
    final p = builtInProfiles.first.copyWith();
    await tester.pumpWidget(
      MaterialApp(
        home: ProfileEditor(
          initial: p,
          onSave: (e) async {
            saved = e;
            return null;
          },
        ),
      ),
    );
    await tester.tap(find.text('All'));
    await tester.pump();
    expect(
      tester
          .widget<SegmentedButton<int>>(find.byKey(const Key('voices')))
          .selected,
      {MusicSettings.allVoices},
    );
    await tester.scrollUntilVisible(
      find.byKey(const Key('saveProfile')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.byKey(const Key('saveProfile')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('saveProfile')));
    await tester.pumpAndSettle();
    expect(saved?.music.polyphony, MusicSettings.allVoices);
  });

  testWidgets('profile editor: the Voices label stays on one line on a '
      '1080 px phone (it wrapped to "Voice / s" on a test phone)', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.625; // test phone
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: ProfileEditor(
          // An imported 6 voices adds a sixth button: the widest case.
          initial: builtInProfiles.first.copyWith(
            music: builtInProfiles.first.music.copyWith(polyphony: 6),
          ),
          onSave: (_) async => null,
        ),
      ),
    );
    final style = DefaultTextStyle.of(tester.element(find.text('Voices')));
    expect(
      tester.getSize(find.text('Voices')).height,
      lessThan(2 * (style.style.fontSize ?? 14)),
    );
    // No overflow either (the "When more notes than voices" choice did).
    expect(tester.takeException(), isNull);
  });

  testWidgets('profile editor: a pulse width outside its range blocks Save '
      '(it was clamped silently)', (tester) async {
    Profile? saved;
    final p = builtInProfiles.first.copyWith(
      // A custom shape opens the Advanced section.
      shape: PulseShape(width: 200e-6),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: ProfileEditor(
          initial: p,
          onSave: (e) async {
            saved = e;
            return null;
          },
        ),
      ),
    );
    final w = find.widgetWithText(TextField, 'Pulse width W');
    await tester.scrollUntilVisible(
      w,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(w, '5000');
    await tester.pump();
    expect(find.text('Allowed 100–1000 µs'), findsOneWidget);
    final save = find.byKey(const Key('saveProfile'));
    await tester.scrollUntilVisible(
      save,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(saved, isNull);
    expect(find.text('Pulse width must be 100–1000 µs.'), findsOneWidget);
  });

  testWidgets('library: a built-in tune opens in the player', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.byKey(const Key('tabLibrary')));
    await tester.pump();
    final scale = find.byKey(const Key('tune_scale'));
    await tester.scrollUntilVisible(
      scale,
      300,
      scrollable: find
          .descendant(
            of: find.byType(LibraryPage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.tap(scale);
    await settle(tester);
    expect(find.text('scale.mid'), findsOneWidget); // back on the Player
    expect(find.byKey(const Key('playPause')), findsOneWidget);
    await unmount(tester);
  });

  // Semantics off: opening a bundled asset a second time trips a framework
  // semantics-geometry assertion in tests (debug only; open item, to check
  // with TalkBack on a device). Layout and behaviour are tested here.
  testWidgets(
    'library: classics open as coil version or original; credits list them',
    semanticsEnabled: false,
    (tester) async {
      await pumpApp(tester);
      await tester.tap(find.byKey(const Key('tabLibrary')));
      await settle(tester);
      final list = find
          .descendant(
            of: find.byType(LibraryPage),
            matching: find.byType(Scrollable),
          )
          .first;
      final elise = find.byKey(const Key('coil_fur_elise'));
      await tester.scrollUntilVisible(elise, 200, scrollable: list);
      await tester.tap(elise);
      await settle(tester);
      expect(find.text('Für Elise (coil).mid'), findsOneWidget);
      await tester.tap(find.byKey(const Key('tabLibrary')));
      await settle(tester);
      final original = find.byKey(const Key('original_fur_elise'));
      await tester.scrollUntilVisible(original, 200, scrollable: list);
      await tester.tap(original);
      await settle(tester);
      expect(find.text('Für Elise (original).mid'), findsOneWidget);
      await tester.tap(find.byKey(const Key('tabLibrary')));
      await settle(tester);
      final credits = find.byKey(const Key('classicsCredits'));
      await tester.scrollUntilVisible(credits, -200, scrollable: list);
      await tester.tap(credits);
      await settle(tester);
      final grace = find.byKey(const Key('credit_amazing_grace'));
      await tester.scrollUntilVisible(
        grace,
        200,
        scrollable: find
            .descendant(
              of: find.byKey(const Key('creditsList')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(
        find.descendant(of: grace, matching: find.textContaining('CC BY-SA')),
        findsOneWidget,
      );
      await unmount(tester);
    },
  );

  testWidgets(
    'library opens another song while one plays, and after Disarm',
    semanticsEnabled: false, // bundled assets: see the classics test
    (tester) async {
      final (out, _) = await pumpApp(
        tester,
        output: FakeOutput()..aheadLimit = 4800,
      );
      Future<void> open(String key) async {
        await tester.tap(find.byKey(const Key('tabLibrary')));
        await settle(tester);
        final list = find
            .descendant(
              of: find.byType(LibraryPage),
              matching: find.byType(Scrollable),
            )
            .first;
        final f = find.byKey(Key(key));
        await tester.scrollUntilVisible(f, 200, scrollable: list);
        await tester.tap(f);
        await settle(tester);
      }

      await open('coil_ode_to_joy');
      await tester.tap(find.byKey(const Key('arm')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('playPause')));
      await settle(tester);
      expect(out.running, isTrue);
      await open('coil_silent_night'); // while playing
      expect(find.text('Silent Night (coil).mid'), findsOneWidget);
      await tester.tap(find.byKey(const Key('playPause')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('arm'))); // disarm while playing
      await settle(tester);
      expect(out.running, isFalse);
      await open('coil_greensleeves');
      expect(find.text('Greensleeves (coil).mid'), findsOneWidget);
      await unmount(tester);
    },
  );

  testWidgets('drag the note display to seek', (tester) async {
    final (_, files) = await pumpApp(tester);
    final tune = builtInTunes.firstWhere((t) => t.id == 'melody_bass');
    files.next = PickedFile(tune.fileName, tune.bytes);
    await tester.tap(find.byKey(const Key('open')));
    await settle(tester);
    expect(find.text('0:00'), findsWidgets);
    final drag = find.byKey(const Key('scopeDrag'));
    final gesture = await tester.startGesture(tester.getCenter(drag));
    await gesture.moveBy(const Offset(-30, 0));
    await gesture.moveBy(const Offset(-120, 0));
    await tester.pump();
    expect(find.byKey(const Key('scrubTime')), findsOneWidget);
    await gesture.up();
    await settle(tester);
    expect(find.byKey(const Key('scrubTime')), findsNothing);
    expect(find.text('0:00'), findsNothing); // moved forward
    await unmount(tester);
  });

  testWidgets('folder: pick, open a song, ⏭ goes to the next file', (
    tester,
  ) async {
    final (_, files) = await pumpApp(tester);
    files
      ..folders['tree:/coil'] = {
        'one.mid': twoSecondSong(),
        'two.mid': twoSecondSong(),
      }
      ..nextFolder = (uri: 'tree:/coil', name: 'Coil songs');
    await tester.tap(find.byKey(const Key('tabLibrary')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('libraryFolder')));
    await settle(tester);
    expect(find.byKey(const Key('folderName')), findsOneWidget);
    await tester.tap(find.byKey(const Key('folder_one.mid')));
    await settle(tester);
    expect(find.text('one.mid'), findsOneWidget); // on the Player
    await tester.tap(find.byKey(const Key('next')));
    await settle(tester);
    expect(find.text('two.mid'), findsOneWidget);
    await tester.tap(find.byKey(const Key('next')));
    await settle(tester);
    expect(find.text('one.mid'), findsOneWidget); // wraps
    await unmount(tester);
  });

  testWidgets('help shows the required safety text', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.byKey(const Key('tabSettings')));
    await tester.pump();
    final help = find.byKey(const Key('openHelp'));
    await tester.scrollUntilVisible(
      help,
      300,
      scrollable: find
          .descendant(
            of: find.byType(SettingsPage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    // Mid-screen, clear of the safety rail at the bottom.
    await Scrollable.ensureVisible(tester.element(help), alignment: 0.5);
    await tester.pumpAndSettle();
    await tester.tap(help);
    await tester.pumpAndSettle();
    expect(find.text(requiredSafetyText), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('no hidden options: the version does nothing; sample rate '
      'is in Settings and shows the warning strip', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.byKey(const Key('tabSettings')));
    await tester.pump();
    final list = find
        .descendant(
          of: find.byType(SettingsPage),
          matching: find.byType(Scrollable),
        )
        .first;
    final version = find.byKey(const Key('version'));
    await tester.scrollUntilVisible(version, 300, scrollable: list);
    for (var i = 0; i < 7; i++) {
      await tester.tap(version);
      await tester.pump();
    }
    expect(find.byKey(const Key('openDev')), findsNothing);
    expect(find.byKey(const Key('shellWarning')), findsNothing);
    final rate = find.byKey(const Key('sampleRate'));
    await tester.scrollUntilVisible(rate, -300, scrollable: list);
    await tester.tap(find.text('44.1 kHz'));
    await settle(tester);
    expect(find.byKey(const Key('shellWarning')), findsOneWidget);
    expect(find.textContaining('44100 Hz'), findsWidgets);
    await tester.tap(find.text('Device'));
    await settle(tester);
    expect(find.byKey(const Key('shellWarning')), findsNothing);
    await unmount(tester);
  });

  testWidgets('generator tab: arm, start, output, stop; settings tabs', (
    tester,
  ) async {
    // Back-pressure like the real track, so the feed loop waits.
    final (out, _) = await pumpApp(
      tester,
      output: FakeOutput()..aheadLimit = 4800,
    );
    await tester.tap(find.byKey(const Key('tabGenerator')));
    await tester.pump();
    expect(find.text('Arm first'), findsOneWidget);
    await tester.tap(find.byKey(const Key('fDouble')));
    await tester.pump();
    expect(find.text('200.0 Hz'), findsOneWidget);
    await tester.tap(find.byKey(const Key('arm')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('genStart')));
    await settle(tester);
    expect(out.running, isTrue);
    expect(out.lastLowLatency, isTrue);
    for (final tab in ['Gate', 'Sweep', 'Shape', 'Limits', 'Log', 'Tone']) {
      await tester.tap(
        find.descendant(
          of: find.byKey(const Key('genTabs')),
          matching: find.text(tab),
        ),
      );
      await settle(tester);
    }
    // Waveform mode: the Shape tab says why only the level is there.
    await tester.tap(find.text('Waveform'));
    await settle(tester);
    await tester.tap(
      find.descendant(
        of: find.byKey(const Key('genTabs')),
        matching: find.text('Shape'),
      ),
    );
    await settle(tester);
    expect(find.byKey(const Key('shapeWaveNote')), findsOneWidget);
    expect(find.byKey(const Key('lobeOff')), findsNothing);
    await tester.tap(find.byKey(const Key('genStart'))); // now Stop
    await settle(tester);
    expect(out.running, isFalse);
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
    // Generator: only the settings tabs below the controls scroll.
    await tester.tap(find.byKey(const Key('tabGenerator')));
    await tester.pump();
    for (final tab in ['Tone', 'Gate', 'Sweep', 'Shape', 'Limits', 'Log']) {
      await tester.tap(
        find.descendant(
          of: find.byKey(const Key('genTabs')),
          matching: find.text(tab),
        ),
      );
      await tester.pumpAndSettle();
    }
    expect(find.byKey(const Key('genStart')), findsOneWidget);
    expect(find.byKey(const Key('genShot')), findsOneWidget);
    // Any overflow above would have failed the test.
    await unmount(tester);
  });
}

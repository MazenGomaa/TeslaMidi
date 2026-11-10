import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:tesla_midi/app/output/arm_controller.dart';
import 'package:tesla_midi/app/player/player_controller.dart';
import 'package:tesla_midi/app/storage/profile_store.dart';
import 'package:tesla_midi/app/storage/song_settings_store.dart';
import 'package:tesla_midi/core/midi/smf_writer.dart';
import 'package:tesla_midi/core/profile/song_settings.dart';

import 'player_controller_test.dart'
    show FakeFiles, FakeOutput, FakeSettings, inline, twoSecondSong;

void main() {
  late Directory tmp;
  late FakeOutput out;
  late ArmController arm;
  late ProfileStore profiles;
  late SongSettingsStore songs;

  PlayerController make() => PlayerController(
    output: out,
    files: FakeFiles(),
    arm: arm,
    profileStore: profiles,
    songStore: songs,
    compute: inline,
  );

  Future<void> pumpFeed() async {
    for (var i = 0; i < 30; i++) {
      await pumpEventQueue();
    }
  }

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('player');
    out = FakeOutput();
    arm = ArmController(out);
    profiles = ProfileStore(tmp);
    await profiles.load();
    songs = SongSettingsStore(tmp);
    await songs.load();
  });
  tearDown(() => tmp.delete(recursive: true));

  test('settings change while playing: applies at once, no silence, no '
      'restart, position continues', () async {
    out.aheadLimit = 12000; // ≈ 0.25 s buffer, like the real track
    final p = make();
    await p.load('song.mid', twoSecondSong()); // A3 220 Hz for 2 s
    await arm.arm();
    await p.play();
    out.playedFrames = 48000; // 1 s played: 0.5 s silence + 0.5 s of song
    await Future<void>.delayed(PlayerController.pollInterval * 2);
    expect(p.position, closeTo(0.5, 0.01));
    // A chunk already handed to the output is still old audio.
    final switchFrom = out.samples.length + PlayerController.chunkFrames;

    await p.setSongSettings(p.songSettings.copyWith(transpose: 7)); // 329.6 Hz
    out.playedFrames = 200000;
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(out.starts, 1); // no restart
    // (Playback has now run past the end of the 2 s song: it finished.)

    // Rising edges (zero → positive) and their spacing.
    final edges = <int>[];
    for (var i = 1; i < out.samples.length; i++) {
      if (out.samples[i - 1] == 0 && out.samples[i] > 0) edges.add(i);
    }
    final gaps = [
      for (var i = 1; i < edges.length; i++) edges[i] - edges[i - 1],
    ];
    // No silence: never more than one old period between pulses.
    expect(gaps.reduce((a, b) => a > b ? a : b), lessThan(48000 ~/ 220 + 2));
    // Old pitch before the switch, new pitch after it.
    final early = edges.where((e) => e < switchFrom).toList();
    final late = edges.where((e) => e > switchFrom + 6000).toList();
    double period(List<int> e) => (e.last - e.first) / (e.length - 1);
    expect(period(early), closeTo(48000 / 220, 1));
    expect(period(late), closeTo(48000 / 329.63, 1));
    p.dispose();
  });

  test(
    'seek while playing restarts there; seek while paused just moves',
    () async {
      final p = make();
      await p.load('song.mid', twoSecondSong());
      await arm.arm();
      await p.play();
      await pumpFeed();
      await p.seek(1.5);
      await pumpFeed();
      expect(out.starts, 2);
      expect(out.firstNonZeroFrame.last, greaterThanOrEqualTo(24000));
      expect(p.position, 1.5);
      await p.pause();
      await p.seek(99);
      expect(p.position, p.duration); // clamped
      expect(out.starts, 2);
      p.dispose();
    },
  );

  test(
    'per-song settings and profile are remembered for the same file',
    () async {
      final p = make();
      await p.load('song.mid', twoSecondSong());
      final kb = p.profileEntries.firstWhere(
        (e) => e.profile.name == 'KB0032 DRSSTC',
      );
      await p.selectProfile(kb.profile, id: kb.id);
      await p.setSongSettings(
        p.songSettings.copyWith(transpose: -5, tempo: 1.25),
      );
      p.dispose();

      final songs2 = SongSettingsStore(tmp);
      await songs2.load();
      songs = songs2;
      final q = make();
      await q.load('song.mid', twoSecondSong());
      expect(q.profile.name, 'KB0032 DRSSTC');
      expect(q.songSettings.transpose, -5);
      expect(q.songSettings.tempo, 1.25);
      expect(q.effectiveProfile.music.transpose, -5);
      expect(q.duration, closeTo(2.0 / 1.25, 1e-9));
      expect(songs2.recent.first.name, 'song.mid');
      q.dispose();
    },
  );

  test('tempo change keeps the musical position', () async {
    final p = make();
    await p.load('song.mid', twoSecondSong());
    await p.seek(1.0); // 1 s into a 2 s song at 100 %
    await p.setSongSettings(p.songSettings.copyWith(tempo: 2.0));
    expect(p.duration, closeTo(1.0, 1e-9));
    expect(p.position, closeTo(0.5, 1e-9)); // same musical point
    p.dispose();
  });

  test(
    'user profiles from the store are offered after the built-ins',
    () async {
      final added = await profiles.add();
      final p = make();
      expect(p.profileEntries.last.id, added.id);
      expect(p.profiles.last.name, 'My profile');
      p.dispose();
    },
  );

  test('default per-song settings mute channel 10 (its parts, M16)', () async {
    final p = make();
    await p.load('song.mid', twoSecondSong());
    expect(p.songSettings.usesParts, isTrue);
    expect(p.parts, isNotEmpty);
    for (final part in p.parts) {
      expect(p.songSettings.partMuted(part.key), part.isDrums);
    }
    expect(SongSettings.fromJson(p.songSettings.toJson()).usesParts, isTrue);
    expect(p.songSettings.repeat, RepeatMode.off);
    p.dispose();
  });

  test('profile picked BEFORE opening a song is remembered for it and for '
      'the next app start (device check M2a, 2026-10-15)', () async {
    final settings = FakeSettings();
    PlayerController makeWith() => PlayerController(
      output: out,
      files: FakeFiles(),
      arm: arm,
      settings: settings,
      profileStore: profiles,
      songStore: songs,
      compute: inline,
    );
    final p = makeWith();
    await p.loadSettings();
    final kb = p.profileEntries.firstWhere(
      (e) => e.profile.name == 'KB0032 DRSSTC duet',
    );
    await p.selectProfile(kb.profile, id: kb.id); // no song yet
    await p.load('song.mid', twoSecondSong());
    p.dispose();

    // "Close and reopen the app": new stores read from disk.
    final songs2 = SongSettingsStore(tmp);
    await songs2.load();
    songs = songs2;
    final q = makeWith();
    await q.loadSettings();
    expect(q.profile.name, 'KB0032 DRSSTC duet'); // last profile restored
    await q.selectProfile(q.profiles.first); // user switches to Bring-up
    await q.load('song.mid', twoSecondSong()); // reopening the song...
    expect(q.profile.name, 'KB0032 DRSSTC duet'); // ...restores its profile
    q.dispose();
  });

  test('the last song is reopened at app start, disarmed', () async {
    final settings = FakeSettings();
    PlayerController makeWith() => PlayerController(
      output: out,
      files: FakeFiles(),
      arm: arm,
      settings: settings,
      profileStore: profiles,
      songStore: songs,
      compute: inline,
    );
    final p = makeWith();
    await p.restoreLastSong(); // nothing yet
    expect(p.song, isNull);
    await p.load('waltz.mid', twoSecondSong());
    p.dispose();

    final q = makeWith();
    await q.loadSettings();
    await q.restoreLastSong();
    expect(q.songName, 'waltz.mid');
    expect(q.state, PlayerState.ready);
    expect(arm.armed, isFalse);
    q.dispose();
  });

  test('a high song is shifted by octaves to fit; can be switched off, '
      'and the choice is remembered', () async {
    final high = writeSmf([
      for (var i = 0; i < 8; i++) TuneNote(i * 0.5, 0.45, 76 + i), // E5..B5
    ]);
    final p = make();
    await p.load('high.mid', high);
    // Bring-up range 60–400 Hz: two octaves down (E3..B3).
    expect(p.autoShift, -24);
    expect(p.effectiveProfile.music.transpose, -24);

    await p.setSongSettings(p.songSettings.copyWith(fit: FitMode.asWritten));
    expect(p.autoShift, 0);
    expect(p.effectiveProfile.music.transpose, 0);
    p.dispose();

    final songs2 = SongSettingsStore(tmp);
    await songs2.load();
    songs = songs2;
    final q = make();
    await q.load('high.mid', high);
    expect(q.songSettings.fit, FitMode.asWritten);
    expect(q.autoShift, 0);
    q.dispose();
  });

  test('fit modes through the player: the whole song moves, not single '
      'notes', () async {
    final p = make();
    // A melody A5..E6 (880–1319 Hz), above Bring-up's 60–400 Hz.
    final bytes = writeSmf([
      for (final (i, n) in [81, 83, 85, 86, 88].indexed)
        TuneNote(i * 1.0, 0.9, n),
    ]);
    await p.load('high.mid', bytes);
    Set<int> played() => {
      for (final s in p.segments)
        (69 + 12 * (log(s.frequency / 440) / ln2)).round(),
    };

    await p.setSongSettings(p.songSettings.copyWith(fit: FitMode.octaves));
    // Whole song down 2 octaves: every note keeps its interval.
    expect(p.autoShift, -24);
    expect(played(), {57, 59, 61, 62, 64});

    await p.setSongSettings(p.songSettings.copyWith(fit: FitMode.asWritten));
    expect(p.autoShift, 0);
    expect(played(), {81, 83, 85, 86, 88});
  });
}

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tesla_midi/app/output/arm_controller.dart';
import 'package:tesla_midi/app/player/player_controller.dart';
import 'package:tesla_midi/app/storage/profile_store.dart';
import 'package:tesla_midi/app/storage/song_settings_store.dart';
import 'package:tesla_midi/core/song_settings.dart';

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

  test(
    'settings change while playing: restart with 0.5 s exact zero',
    () async {
      final p = make();
      await p.load('song.mid', twoSecondSong());
      await arm.arm();
      await p.play();
      await pumpFeed();
      out.playedFrames = 48000; // 1 s played: 0.5 s silence + 0.5 s of song
      await Future<void>.delayed(PlayerController.pollInterval * 2);
      expect(p.position, closeTo(0.5, 0.01));

      await p.setSongSettings(p.songSettings.copyWith(transpose: 12));
      await pumpFeed();
      expect(out.starts, 2);
      expect(p.state, PlayerState.playing);
      // New session: first pulse not before 0.5 s (24000 frames).
      expect(out.firstNonZeroFrame.last, greaterThanOrEqualTo(24000));
      expect(p.position, closeTo(0.5, 0.01)); // continues where it was
      p.dispose();
    },
  );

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

  test('default per-song settings mute channel 10', () async {
    final p = make();
    await p.load('song.mid', twoSecondSong());
    expect(p.songSettings.muted, {9});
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
}

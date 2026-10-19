/// M9 (review 2026-10-19): slider storms, load errors, store errors and
/// overlapping writes.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tesla_midi/app/output/arm_controller.dart';
import 'package:tesla_midi/app/player/player_controller.dart';
import 'package:tesla_midi/app/storage/profile_store.dart';
import 'package:tesla_midi/app/storage/recent_files.dart';
import 'package:tesla_midi/app/storage/song_settings_store.dart';
import 'package:tesla_midi/core/profile/song_settings.dart';

import 'player_controller_test.dart'
    show FakeFiles, FakeOutput, melodyBass, twoSecondSong;

void main() {
  late Directory tmp;
  late FakeOutput out;
  late ArmController arm;
  late SongSettingsStore songs;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('robust');
    out = FakeOutput();
    arm = ArmController(out);
    songs = SongSettingsStore(tmp);
    await songs.load();
  });
  tearDown(() => tmp.delete(recursive: true));

  /// Runs work after a delay, like an isolate; counts the runs.
  var passes = 0;
  Future<T> slow<T>(T Function() f) async {
    passes++;
    await Future<void>.delayed(const Duration(milliseconds: 20));
    return f();
  }

  test(
    'a slider drag runs few passes and the newest settings win (H4)',
    () async {
      final p = PlayerController(
        output: out,
        files: FakeFiles(),
        arm: arm,
        songStore: songs,
        compute: slow,
      );
      await p.load('song.mid', twoSecondSong());
      await arm.arm();
      await p.play();
      passes = 0;
      final calls = <Future<void>>[];
      for (var k = 0; k < 20; k++) {
        calls.add(
          p.setSongSettings(p.songSettings.copyWith(tempo: 1 + k / 40)),
        );
        await Future<void>.delayed(const Duration(milliseconds: 2));
      }
      await Future.wait(calls);
      expect(passes, lessThan(10));
      expect(p.passTempo, closeTo(1 + 19 / 40, 1e-12));
      expect(p.songSettings.tempo, closeTo(1 + 19 / 40, 1e-12));
      final saved = SongSettingsStore(tmp);
      await saved.load();
      expect(saved.recent.single.key, isNotEmpty);
      expect(saved.get(saved.recent.single.key)!.tempo, closeTo(1.475, 1e-12));
      await p.stop();
      p.dispose();
    },
  );

  test(
    'a load error other than a MIDI error never leaves "loading" (M4)',
    () async {
      Future<T> broken<T>(T Function() f) async =>
          throw const FileSystemException('disk gone');
      final p = PlayerController(
        output: out,
        files: FakeFiles(),
        arm: arm,
        compute: broken,
      );
      await p.load('song.mid', twoSecondSong());
      expect(p.state, PlayerState.empty);
      expect(p.message, contains('Cannot open song.mid'));
      p.dispose();
    },
  );

  test(
    'two quick loads: the later one wins, name and song match (M4)',
    () async {
      final p = PlayerController(
        output: out,
        files: FakeFiles(),
        arm: arm,
        compute: slow,
      );
      final a = p.load('first.mid', melodyBass());
      await Future<void>.delayed(const Duration(milliseconds: 1));
      final b = p.load('second.mid', twoSecondSong());
      await Future.wait([a, b]);
      expect(p.songName, 'second.mid');
      expect(p.state, PlayerState.ready);
      expect(p.duration, closeTo(2, 0.01));
      p.dispose();
    },
  );

  group('stores never block the start (M7)', () {
    test('unreadable files', () async {
      // songs.json as a folder (IO error), a profile with bad UTF-8, a
      // recent index that is binary.
      await Directory('${tmp.path}/songs.json').create();
      await Directory('${tmp.path}/profiles').create();
      await File('${tmp.path}/profiles/bad.json')
          .writeAsBytes([0xff, 0xfe, 0x00]);
      await Directory('${tmp.path}/recent').create();
      await File('${tmp.path}/recent/index.json').writeAsBytes([0xff, 0xfe]);
      final s = SongSettingsStore(tmp);
      final pr = ProfileStore(tmp);
      final r = RecentFiles(tmp);
      await Future.wait([s.load(), pr.load(), r.load()]);
      expect(s.recent, isEmpty);
      expect(pr.user, isEmpty);
      expect(pr.loadNotes, isNotEmpty);
      expect(r.items, isEmpty);
    });
  });

  test('overlapping writes never throw; the last one is kept (M8)', () async {
    final futures = [
      for (var k = 0; k < 30; k++)
        songs.put('k', 'song', SongSettings(transpose: k % 12)),
    ];
    await Future.wait(futures);
    final j = jsonDecode(await songs.file.readAsString()) as Map;
    expect(
      (j['k'] as Map)['settings'],
      const SongSettings(transpose: 29 % 12).toJson(),
    );

    final store = ProfileStore(tmp);
    await store.load();
    final added = await store.add();
    await Future.wait([
      for (var k = 0; k < 10; k++)
        store.save(added.id, added.profile.copyWith(name: 'Name $k')),
    ]);
    final again = ProfileStore(tmp);
    await again.load();
    expect(again.user.single.profile.name, 'Name 9');
  });
}

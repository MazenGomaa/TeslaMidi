import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tesla_midi/app/output/arm_controller.dart';
import 'package:tesla_midi/app/player/player_controller.dart';
import 'package:tesla_midi/app/storage/recent_files.dart';
import 'package:tesla_midi/app/storage/song_settings_store.dart';
import 'package:tesla_midi/core/profile/song_settings.dart';

import 'player_controller_test.dart'
    show FakeFiles, FakeOutput, inline, twoSecondSong;

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('recent'));
  tearDown(() => dir.deleteSync(recursive: true));

  test(
    'clear empties the list and its copies; stays empty after reload',
    () async {
      final r = RecentFiles(dir);
      await r.add('a', 'a.mid', twoSecondSong());
      await r.add('b', 'b.mid', twoSecondSong());
      expect(r.items, hasLength(2));
      await r.clear();
      expect(r.items, isEmpty);
      expect(File('${dir.path}/recent/a.mid').existsSync(), isFalse);
      final again = RecentFiles(dir);
      await again.load();
      expect(again.items, isEmpty);
    },
  );

  test('clear keeps the open song and every song\'s settings', () async {
    final recent = RecentFiles(dir);
    final songs = SongSettingsStore(dir);
    final out = FakeOutput();
    final player = PlayerController(
      output: out,
      files: FakeFiles(),
      arm: ArmController(out),
      songStore: songs,
      recent: recent,
      compute: inline,
    );
    final bytes = twoSecondSong();
    await player.load('song.mid', bytes);
    await player.setSongSettings(player.songSettings.copyWith(transpose: 3));
    await recent.clear();
    expect(player.song, isNotNull); // still open
    expect(player.songName, 'song.mid');
    expect(File('${dir.path}/last_song.mid').existsSync(), isTrue);
    // Reopening the file brings its settings back.
    final reloaded = SongSettingsStore(dir);
    await reloaded.load();
    expect(reloaded.get(songKey(bytes))?.transpose, 3);
    player.dispose();
  });
}

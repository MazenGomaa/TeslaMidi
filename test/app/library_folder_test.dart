import 'package:flutter_test/flutter_test.dart';
import 'package:tesla_midi/app/storage/library_folder.dart';

import 'player_controller_test.dart'
    show FakeFiles, FakeSettings, twoSecondSong;

void main() {
  test('pick lists the MIDI files, sorted; remembered across starts', () async {
    final files = FakeFiles()
      ..folders['tree:/songs'] = {
        'b.mid': twoSecondSong(),
        'a.mid': twoSecondSong(),
      }
      ..nextFolder = (uri: 'tree:/songs', name: 'Songs');
    final settings = FakeSettings();
    final f = LibraryFolder(files, settings: settings);
    await f.pick();
    expect(f.name, 'Songs');
    expect(f.entries.map((e) => e.name), ['a.mid', 'b.mid']);
    final again = LibraryFolder(files, settings: settings);
    await again.load();
    expect(again.entries, hasLength(2));
    await again.forget();
    final third = LibraryFolder(files, settings: settings);
    await third.load();
    expect(third.uri, isNull);
  });

  test('lost access shows a message instead of failing', () async {
    final files = FakeFiles()..nextFolder = (uri: 'tree:/gone', name: 'Gone');
    final f = LibraryFolder(files);
    await f.pick();
    expect(f.entries, isEmpty);
    expect(f.error, contains('Pick the folder again'));
  });
}

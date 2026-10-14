import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tesla_midi/core/midi/smf_parser.dart';

void main() {
  final files =
      Directory('test/fixtures/real')
          .listSync()
          .whereType<File>()
          .where((f) => RegExp(r'\.(mid|midi|rmi)$').hasMatch(f.path))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));

  test('fixture folder has real files', () => expect(files, isNotEmpty));

  // Note-on counts and lengths cross-checked with the Python `mido` library
  // (1.3.3), an independent parser.
  const expected = {
    'mozart_k525_mvt1.mid': (notes: 6398, seconds: 326.27),
    'mozart_k525_short.mid': (notes: 211, seconds: 16.37),
  };

  for (final f in files) {
    test('parses ${f.uri.pathSegments.last}', () {
      final song = parseMidi(f.readAsBytesSync());
      expect(song.notes, isNotEmpty);
      final want = expected[f.uri.pathSegments.last];
      if (want != null) {
        expect(song.notes.length, want.notes);
        expect(song.duration, closeTo(want.seconds, 0.005));
      }
      expect(song.duration, greaterThan(1));
      for (final n in song.notes) {
        expect(n.end, greaterThanOrEqualTo(n.start));
        expect(n.end, lessThanOrEqualTo(song.duration + 1e-9));
      }
    });
  }
}

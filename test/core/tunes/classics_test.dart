import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tesla_midi/core/midi/smf_parser.dart';
import 'package:tesla_midi/core/profile/builtin_profiles.dart';
import 'package:tesla_midi/core/profile/song_settings.dart';
import 'package:tesla_midi/core/song_render.dart';
import 'package:tesla_midi/core/synth/range_fit.dart';
import 'package:tesla_midi/core/tunes/classics.dart';

/// Bundled classics (tool/library/build_library.py): every file is there and
/// parses; coil versions are two monophonic lines inside 65–392 Hz and play
/// with few drops on the KB0032 duet profile with the default song settings.
void main() {
  final duet = builtInProfiles.firstWhere(
    (p) => p.name == 'KB0032 DRSSTC duet',
  );

  test('catalog and asset files match', () {
    final files = Directory('assets/library')
        .listSync()
        .map((f) => f.uri.pathSegments.last)
        .toSet();
    final expected = {
      for (final c in classics) ...[
        '${c.id}.coil.mid',
        if (c.hasOriginal) '${c.id}.original.mid',
      ],
    };
    expect(files, expected);
    expect(classics.map((c) => c.id).toSet(), hasLength(classics.length));
  });

  test('credits: every non-public-domain piece names its license', () {
    for (final c in classics) {
      expect(
        [
          'Public Domain',
          'CC BY 3.0',
          'CC BY 4.0',
          'CC BY-SA 3.0',
          'CC BY-SA 4.0',
        ],
        contains(c.license),
        reason: c.id,
      );
      if (c.needsCredit) {
        expect(c.licenseUrl, startsWith('https://creativecommons.org/'));
        expect(c.typesetter, isNotEmpty);
      }
    }
  });

  for (final c in classics) {
    test('${c.id}: coil version fits and plays clean', () {
      final song = parseMidi(File(c.coilAsset).readAsBytesSync());
      expect(song.notes, isNotEmpty);
      // In 65–392 Hz (MIDI 36..67).
      for (final n in song.notes) {
        expect(n.note, inInclusiveRange(36, 67), reason: c.id);
      }
      // At most two notes at a time.
      final edges = <(double, int)>[
        for (final n in song.notes) ...[(n.start, 1), (n.end, -1)],
      ]..sort((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2 - b.$2);
      var now = 0, most = 0;
      for (final e in edges) {
        now += e.$2;
        if (now > most) most = now;
      }
      expect(most, lessThanOrEqualTo(2), reason: c.id);
      // The default song settings keep it as written (no shift needed).
      final music = const SongSettings().applyTo(duet);
      expect(bestShift(song, music, keyChange: true), 0, reason: c.id);
      final pass = EventPass.run(
        song,
        duet.copyWith(music: music, builtIn: true),
        48000,
      );
      final t = RenderPlan.from(pass, duet.effectiveSafety().settings).totals;
      final offered = t.sent + t.droppedGap + t.droppedLimit;
      final dropped = (t.droppedGap + t.droppedLimit) / offered;
      // ignore: avoid_print
      print(
        '${c.id.padRight(15)} sent ${t.sent} gap ${t.droppedGap} '
        'limit ${t.droppedLimit} (${(dropped * 100).toStringAsFixed(1)} %)',
      );
      // Drops are the gap rule when the two voices fire within 0.6 ms
      // (2–10 % here; the user's own duet songs lost 13–26 %).
      expect(dropped, lessThan(0.12), reason: c.id);
    });
    if (c.hasOriginal) {
      test('${c.id}: original parses', () {
        final song = parseMidi(File(c.originalAsset).readAsBytesSync());
        expect(song.notes.length, greaterThan(20));
      });
    }
  }
}

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tesla_midi/core/midi/channel_info.dart';
import 'package:tesla_midi/core/midi/smf_parser.dart';
import 'package:tesla_midi/core/profile/builtin_profiles.dart';
import 'package:tesla_midi/core/profile/song_settings.dart';
import 'package:tesla_midi/core/synth/burst_generator.dart';

import '../support/midi_builder.dart';

/// M16 (user 2026-10-23): Mute / Solo per part. With default settings the
/// part path sends exactly the bursts the channel / track path sent.
void main() {
  final files =
      Directory('assets/library')
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.mid'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));

  test('default settings: same bursts as before, every library file', () {
    expect(files, isNotEmpty);
    final profiles = [
      builtInProfiles.firstWhere((p) => p.name == 'KB0032 DRSSTC duet'),
      builtInProfiles.firstWhere((p) => p.name == 'All Voices'),
    ];
    for (final f in files) {
      final song = parseMidi(f.readAsBytesSync());
      final parts = partSummaries(song);
      const old = SongSettings();
      final converted = old.resolveParts(parts);
      for (final p in profiles) {
        final a = generateBursts(song, old.applyTo(p));
        final b = generateBursts(song, converted.applyTo(p));
        expect(b.length, a.length, reason: '${f.path} · ${p.name}');
        for (var i = 0; i < a.length; i++) {
          expect(
            (b[i].time, b[i].note, b[i].channel),
            (a[i].time, a[i].note, a[i].channel),
            reason: '${f.path} · ${p.name} · burst $i',
          );
        }
      }
    }
  });

  test('part summaries: one per track × channel, by track then channel', () {
    final song = parseMidi(
      files
          .firstWhere((f) => f.path.contains('lullaby.original'))
          .readAsBytesSync(),
    );
    final parts = partSummaries(song);
    final keys = [for (final p in parts) p.key];
    expect(keys, [...keys]..sort());
    expect(keys.toSet().length, keys.length);
    expect(parts.fold<int>(0, (n, p) => n + p.noteCount), song.notes.length);
  });

  test('a track with several channels: parts named by instrument, not by '
      'the shared track name', () {
    // Format 0, one named track (like last_christmas.mid): piano on ch 1,
    // two choirs on ch 2 and 3, drums on ch 10, no program on ch 4.
    final t = TrackBuilder()
      ..trackName(0, 'Last Christmas')
      ..program(0, 0, 0)
      ..program(0, 1, 52)
      ..program(0, 2, 52);
    for (final ch in [0, 1, 2, 3, 9]) {
      t.noteOn(0, ch, 60, 100);
    }
    t.noteOff(480, 0, 60);
    for (final ch in [1, 2, 3, 9]) {
      t.noteOff(0, ch, 60);
    }
    final song = parseMidi(smf(format: 0, division: 480, tracks: [t.build()]));
    expect(partSummaries(song).map((p) => p.label), [
      'Acoustic Grand Piano',
      'Choir Aahs · ch 2',
      'Choir Aahs · ch 3',
      'Last Christmas · ch 4',
      'Drums',
    ]);

    // A track with one channel keeps the track name.
    final one = TrackBuilder()
      ..trackName(0, 'Melody')
      ..program(0, 0, 0)
      ..noteOn(0, 0, 60, 100)
      ..noteOff(480, 0, 60);
    expect(
      partSummaries(
        parseMidi(smf(format: 0, division: 480, tracks: [one.build()])),
      ).single.label,
      'Melody',
    );
  });
}

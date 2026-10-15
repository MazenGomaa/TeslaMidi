import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:tesla_midi/core/midi/midi_song.dart';
import 'package:tesla_midi/core/midi/smf_parser.dart';
import 'package:tesla_midi/core/midi/smf_writer.dart';
import 'package:tesla_midi/core/profile/builtin_profiles.dart';
import 'package:tesla_midi/core/synth/burst_generator.dart';
import 'package:tesla_midi/core/synth/note_mapper.dart';
import 'package:tesla_midi/core/synth/range_fit.dart';
import 'package:tesla_midi/core/song_settings.dart';
import 'package:tesla_midi/core/synth/music_settings.dart';

/// Like the user's file (device check, 2026-10-15): a high melody (B4–F#6)
/// and a bass line on the SAME channel, so channels cannot separate them.
MidiSong highMelodyWithBass() {
  const melody = [
    75,
    76,
    78,
    83,
    75,
    76,
    78,
    83,
    85,
    87,
    85,
    90,
    83,
    78,
    71,
    74,
  ];
  const bass = [47, 42, 44, 39, 40, 35, 47, 42];
  return parseMidi(
    writeSmf([
      for (var i = 0; i < melody.length; i++)
        TuneNote(i * 0.5, 0.45, melody[i]),
      for (var i = 0; i < bass.length; i++) TuneNote(i * 1.0, 0.9, bass[i]),
    ]),
  );
}

void main() {
  final kb = builtInProfiles.firstWhere((p) => p.name == 'KB0032 DRSSTC');

  test('picks the octave shift that keeps the played line in range', () {
    final shift = bestOctaveShift(highMelodyWithBass(), kb.music);
    expect(shift, -24);
  });

  test('without the shift, folding breaks the melody contour; with it, '
      'every melody note keeps its interval', () {
    final song = highMelodyWithBass();
    List<(int, double)> played(int transpose) {
      final b = generateBursts(song, kb.music.copyWith(transpose: transpose));
      final out = <(int, double)>[];
      for (var i = 1; i < b.length; i++) {
        if (b[i].note == b[i - 1].note &&
            (out.isEmpty || out.last.$1 != b[i].note)) {
          out.add((b[i].note, 1 / (b[i].time - b[i - 1].time)));
        }
      }
      return out;
    }

    // Octave each note was moved by, relative to the file + transpose.
    // Melody notes only (≥ 70): in the short gaps between melody notes the
    // single voice briefly goes to the bass, which may still fold.
    Set<int> octaveMoves(int transpose) => {
      for (final (n, hz) in played(transpose))
        if (n >= 70)
          (log(hz / noteFrequency(n, transpose: transpose)) / ln2).round(),
    };
    expect(octaveMoves(0).length, greaterThan(1)); // mixed: contour broken
    expect(octaveMoves(-24), {0}); // nothing folded: contour intact
  });

  test('a song that already fits is left alone', () {
    final song = parseMidi(
      writeSmf([for (var i = 0; i < 8; i++) TuneNote(i * 0.5, 0.45, 48 + i)]),
    );
    expect(bestOctaveShift(song, kb.music), 0);
  });

  test('low songs move up; result stays within ±36 semitones', () {
    final song = parseMidi(
      writeSmf([
        for (var i = 0; i < 8; i++) TuneNote(i * 0.5, 0.45, 12 + i), // C0..G0
      ]),
    );
    final s = bestOctaveShift(song, kb.music);
    expect(s, 24); // C2..G2 is inside 65–392 Hz
    expect(s.abs(), lessThanOrEqualTo(36));
  });

  test('an empty song gives 0', () {
    final song = parseMidi(writeSmf(const []));
    expect(bestOctaveShift(song, kb.music), 0);
  });

  group('key change (2026-10-15)', () {
    // A melody spanning 30 semitones (G3..C#6): no octave shift fits it into
    // KB0032's MIDI 36–67, a shift of 18 or 19 semitones does.
    MidiSong wide() => parseMidi(
      writeSmf([
        for (var n = 55; n <= 85; n++) TuneNote((n - 55) * 0.3, 0.25, n),
      ]),
    );
    bool inRange(int n) {
      final f = noteFrequency(n);
      return f >= kb.music.minFrequency && f <= kb.music.maxFrequency;
    }

    test('off: whole octaves only, some notes still outside', () {
      final s = bestShift(wide(), kb.music);
      expect(s % 12, 0);
      expect([for (var n = 55; n <= 85; n++) n + s].every(inRange), isFalse);
    });

    test('on: a semitone shift brings every note inside', () {
      final s = bestShift(wide(), kb.music, keyChange: true);
      expect(s % 12, isNot(0));
      expect([for (var n = 55; n <= 85; n++) n + s].every(inRange), isTrue);
      expect(s, -18); // ties go to the smaller shift
    });

    test('keeps the key when an octave shift fits as well', () {
      final song = parseMidi(
        writeSmf([for (var i = 0; i < 8; i++) TuneNote(i * 0.5, 0.45, 72 + i)]),
      );
      expect(bestShift(song, kb.music, keyChange: true), -12);
    });
  });

  test('As written: no shift and no folding; notes keep their pitch', () {
    // A5 (880 Hz) is above KB0032's 392 Hz.
    final song = parseMidi(writeSmf([const TuneNote(0, 1, 81)]));
    final m = const SongSettings(fit: FitMode.asWritten).applyTo(kb);
    expect(m.rangeMode, RangeMode.keep);
    final g = generate(song, m);
    expect(g.segments.single.frequency, closeTo(880, 1e-9));
    // Fold each note (the old "off"): the same note is folded down.
    final folded = generate(
      song,
      const SongSettings(fit: FitMode.fold).applyTo(kb),
    );
    expect(folded.segments.single.frequency, closeTo(220, 1e-9));
  });

  test('Shift modes move the whole song only: leftovers are not folded', () {
    for (final fit in [FitMode.octaves, FitMode.anyKey]) {
      final m = SongSettings(fit: fit).applyTo(kb);
      expect(m.rangeMode, RangeMode.keep, reason: '$fit');
    }
    expect(
      const SongSettings(fit: FitMode.fold).applyTo(kb).rangeMode,
      RangeMode.fold,
    );
    // A song wider than KB0032's range (36–67): G3..C#6 shifted −24 still
    // leaves its top above the range; that top note keeps its interval.
    final song = parseMidi(
      writeSmf([
        for (var n = 55; n <= 85; n += 5) TuneNote((n - 55) * 0.3, 0.25, n),
      ]),
    );
    final m = const SongSettings(fit: FitMode.octaves).applyTo(kb);
    final shift = bestShift(song, m);
    final g = generate(song, m.copyWith(transpose: shift));
    for (final seg in g.segments) {
      expect(
        seg.frequency,
        closeTo(noteFrequency(seg.note, transpose: shift), 1e-6),
        reason: 'note ${seg.note} moved on its own',
      );
    }
  });
}

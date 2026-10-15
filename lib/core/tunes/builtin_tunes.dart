/// Built-in test tunes (screens.md §5): own compositions, generated in code,
/// free to bundle. Used by the Library and the golden stats test.
library;

import 'dart:typed_data';

import '../midi/smf_writer.dart';

class BuiltInTune {
  final String id;
  final String title;
  final String description;
  final Uint8List bytes;
  const BuiltInTune(this.id, this.title, this.description, this.bytes);

  String get fileName => '$id.mid';
}

final List<BuiltInTune> builtInTunes = List.unmodifiable([
  BuiltInTune(
    'scale',
    'C major scale',
    'C3 to C5 and back, one note at a time. Shows folding at the range edges.',
    _scale(),
  ),
  BuiltInTune(
    'melody_bass',
    'Melody with bass',
    'Eight bars, melody on channel 1 and bass on channel 2. Try 2 voices.',
    _melodyBass(),
  ),
  BuiltInTune(
    'chords',
    'Chord progression',
    'C, A minor, F, G as held triads, twice. Dense: the limit will thin it.',
    _chords(),
  ),
]);

/// Test files for the bench (Library → Test files). Times in beats at
/// 120 bpm (1 beat = 0.5 s).
final List<BuiltInTune> testTunes = List.unmodifiable([
  BuiltInTune(
    'test_single_pulse',
    'Single pulse every second',
    'A 1 ms A4 note each second for 30 s: one pulse each. Check one clean '
        'burst per pulse on the scope.',
    writeSmf([for (var i = 0; i < 30; i++) TuneNote(i * 2.0, 0.002, 69)]),
  ),
  BuiltInTune(
    'test_tone_ladder',
    'Tone ladder 392 to 1568 Hz',
    'G4, D5, G5, C6, D6, G6 for 2 s each. Notes above the profile\'s range '
        'are folded; with RP1 at minimum use the RP1-minimum profile.',
    writeSmf([
      for (final (i, n) in [67, 74, 79, 84, 86, 91].indexed)
        TuneNote(i * 5.0, 4.0, n),
    ]),
  ),
  BuiltInTune(
    'test_sweep',
    'Tone sweep C2 to C6',
    'Every semitone for 0.25 s, up then down. Shows the note range and '
        'folding.',
    writeSmf([
      for (var i = 0; i <= 96; i++)
        TuneNote(i * 0.5, 0.45, i <= 48 ? 36 + i : 132 - i),
    ]),
  ),
]);

Uint8List _scale() {
  const up = [48, 50, 52, 53, 55, 57, 59, 60, 62, 64, 65, 67, 69, 71, 72];
  final seq = [...up, ...up.reversed.skip(1)];
  return writeSmf([
    for (var i = 0; i < seq.length; i++) TuneNote(i.toDouble(), 0.9, seq[i]),
  ], trackName: 'C major scale');
}

Uint8List _melodyBass() {
  // (pitch, beats) per note; bars of 4 beats.
  const melody = [
    (60, 1),
    (64, 1),
    (67, 1),
    (64, 1),
    (65, 1),
    (69, 1),
    (67, 2),
    (64, 1),
    (67, 1),
    (72, 1),
    (71, 1),
    (69, 2),
    (67, 2),
    (65, 1),
    (64, 1),
    (62, 1),
    (64, 1),
    (65, 1),
    (67, 1),
    (69, 2),
    (67, 1),
    (64, 1),
    (62, 1),
    (59, 1),
    (60, 4),
  ];
  const bass = [
    (48, 2),
    (43, 2),
    (41, 2),
    (48, 2),
    (48, 2),
    (40, 2),
    (41, 2),
    (43, 2),
    (50, 2),
    (48, 2),
    (41, 2),
    (45, 2),
    (43, 2),
    (43, 2),
    (36, 4),
  ];
  final notes = <TuneNote>[];
  var t = 0.0;
  for (final (p, len) in melody) {
    notes.add(TuneNote(t, len * 0.95, p, velocity: 110));
    t += len;
  }
  t = 0;
  for (final (p, len) in bass) {
    notes.add(TuneNote(t, len * 0.95, p, channel: 1, velocity: 90));
    t += len;
  }
  return writeSmf(notes, trackName: 'Melody with bass');
}

Uint8List _chords() {
  const chords = [
    [60, 64, 67], // C
    [57, 60, 64], // A minor
    [53, 57, 60], // F
    [55, 59, 62], // G
  ];
  final notes = <TuneNote>[];
  for (var rep = 0; rep < 2; rep++) {
    for (var c = 0; c < chords.length; c++) {
      final start = (rep * chords.length + c) * 4.0;
      for (final p in chords[c]) {
        notes.add(TuneNote(start, 3.9, p));
      }
    }
  }
  return writeSmf(notes, trackName: 'Chord progression');
}

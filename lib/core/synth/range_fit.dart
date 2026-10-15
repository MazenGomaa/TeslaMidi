/// Fits a whole song into the note range by octaves (device check M2a,
/// 2026-10-15). Folding moves each note on its own, so in a song wider than
/// the range neighbouring notes can move by different octaves and the
/// melody contour breaks. Shifting the whole song first keeps the intervals;
/// folding then only touches the few notes still outside.
library;

import 'dart:math' as math;

import '../midi/midi_song.dart';
import 'burst_generator.dart';
import 'music_settings.dart';
import 'note_mapper.dart';

/// The octave shift (semitones, a multiple of 12 within ±36) that puts the
/// most *played* time inside the range: notes are weighted by how long they
/// actually get a voice under [music]'s polyphony and priority. Ties go to
/// the smaller shift. [music]'s own transpose is the starting point.
int bestOctaveShift(MidiSong song, MusicSettings music) {
  // Which notes get a voice, and for how long, ignoring the range.
  final open = music.copyWith(
    minFrequency: 1,
    maxFrequency: 1e6,
    pitchBend: false,
  );
  final bursts = generateBursts(song, open);
  if (bursts.isEmpty) return 0;
  final seconds = <int, double>{}; // note → voiced seconds
  for (final b in bursts) {
    final f = noteFrequency(b.note, transpose: music.transpose);
    seconds[b.note] = (seconds[b.note] ?? 0) + 1 / f;
  }

  var best = 0;
  var bestScore = -1.0;
  const maxShift = MusicSettings.maxTranspose;
  for (final shift in [0, -12, 12, -24, 24, -36, 36]) {
    final total = music.transpose + shift;
    if (total.abs() > maxShift) continue;
    var score = 0.0;
    for (final e in seconds.entries) {
      final f = noteFrequency(e.key, transpose: total);
      if (f >= music.minFrequency && f <= music.maxFrequency) {
        score += e.value;
      }
    }
    // Strictly better only: the list is ordered by |shift|, so ties keep
    // the smaller move.
    if (score > bestScore + 1e-9) {
      bestScore = score;
      best = shift;
    }
  }
  return math.max(-maxShift, math.min(maxShift, best));
}

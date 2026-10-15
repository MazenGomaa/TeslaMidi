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

/// Share of the played time a key change must gain over the best octave
/// shift before the key is changed (keeps the key when it costs little).
const keyChangeMargin = 0.02;

/// The octave shift (semitones, a multiple of 12 within ±36) that puts the
/// most *played* time inside the range. Same as [bestShift] without key
/// changes.
int bestOctaveShift(MidiSong song, MusicSettings music) =>
    bestShift(song, music);

/// The whole-song shift (semitones within ±36) that puts the most *played*
/// time inside the range: notes are weighted by how long they actually get a
/// voice under [music]'s polyphony and priority. [music]'s own transpose is
/// the starting point.
///
/// Octave shifts keep the key. With [keyChange] every semitone is tried
/// (2026-10-15: on the user's songs an octave shift left 8 % and 21 % of the
/// melody folded, a key change 1.4 % and 15 %); a key change is used only
/// when it gains more than [keyChangeMargin] of the played time. Ties go to
/// the smaller shift.
int bestShift(MidiSong song, MusicSettings music, {bool keyChange = false}) {
  // Which notes get a voice, and for how long, ignoring the range.
  final open = music.copyWith(
    minFrequency: 1,
    maxFrequency: 1e6,
    pitchBend: false,
  );
  final bursts = generateBursts(song, open);
  if (bursts.isEmpty) return 0;
  final seconds = <int, double>{}; // note → voiced seconds
  var total = 0.0;
  for (final b in bursts) {
    final f = noteFrequency(b.note, transpose: music.transpose);
    seconds[b.note] = (seconds[b.note] ?? 0) + 1 / f;
    total += 1 / f;
  }

  const maxShift = MusicSettings.maxTranspose;
  double score(int shift) {
    var s = 0.0;
    for (final e in seconds.entries) {
      final f = noteFrequency(e.key, transpose: music.transpose + shift);
      if (f >= music.minFrequency && f <= music.maxFrequency) s += e.value;
    }
    return s;
  }

  bool allowed(int shift) => (music.transpose + shift).abs() <= maxShift;

  /// Best of [shifts], which are ordered by |shift|: ties keep the smaller.
  (int, double) bestOf(Iterable<int> shifts) {
    var best = 0;
    var bestScore = -1.0;
    for (final shift in shifts.where(allowed)) {
      final s = score(shift);
      if (s > bestScore + 1e-9) {
        bestScore = s;
        best = shift;
      }
    }
    return (best, bestScore);
  }

  final (octave, octaveScore) = bestOf(const [0, -12, 12, -24, 24, -36, 36]);
  var best = octave;
  if (keyChange) {
    final (any, anyScore) = bestOf([
      0,
      for (var k = 1; k <= maxShift; k++) ...[-k, k],
    ]);
    if (anyScore > octaveScore + keyChangeMargin * total) best = any;
  }
  return math.max(-maxShift, math.min(maxShift, best));
}

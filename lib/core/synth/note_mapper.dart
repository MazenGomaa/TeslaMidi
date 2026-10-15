/// Note number → frequency and note-range fitting (signal-design.md §2).
library;

import 'dart:math' as math;

import 'music_settings.dart';

/// `440 × 2^((note − 69 + transpose + bend) / 12)`.
double noteFrequency(int note, {int transpose = 0, double bend = 0}) =>
    440.0 * math.pow(2, (note - 69 + transpose + bend) / 12).toDouble();

/// Octave shift that moves [frequency] into [min, max], or null when the note
/// must be dropped ([RangeMode.drop] and outside, or no octave fits).
int? octaveShiftIntoRange(
  double frequency,
  double min,
  double max,
  RangeMode mode,
) {
  if (frequency >= min && frequency <= max) return 0;
  if (mode == RangeMode.keep) return 0;
  if (mode == RangeMode.drop) return null;
  var shift = 0;
  var f = frequency;
  while (f > max) {
    f /= 2;
    shift--;
  }
  while (f < min) {
    f *= 2;
    shift++;
  }
  return f <= max ? shift : null;
}

/// Converts a raw pitch-bend value (−8192..8191) to semitones.
double bendSemitones(int value, double range) =>
    value >= 0 ? value / 8191 * range : value / 8192 * range;

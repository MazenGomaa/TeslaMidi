/// Note number → frequency (signal-design.md §2).
library;

import 'dart:math' as math;

/// `440 × 2^((note − 69 + transpose + bend) / 12)`.
double noteFrequency(int note, {int transpose = 0, double bend = 0}) =>
    440.0 * math.pow(2, (note - 69 + transpose + bend) / 12).toDouble();

/// Converts a raw pitch-bend value (−8192..8191) to semitones.
double bendSemitones(int value, double range) =>
    value >= 0 ? value / 8191 * range : value / 8192 * range;

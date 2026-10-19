/// Single-voice test waveforms of the Generator (signal-design.md §5): one
/// cycle per accepted safety event, symmetric around zero.
library;

import 'dart:math' as math;

enum TestWaveform { square, saw, triangle, sine }

/// Value at [phase] in [0, 1) for amplitude 1. Every shape crosses zero
/// upwards at phase 0 (where the interrupter fires); the saw falls slowly
/// and jumps up at the cycle start, so its fast edge is the upward one.
double waveformValue(TestWaveform w, double phase) => switch (w) {
  TestWaveform.square => phase < 0.5 ? 1 : -1,
  TestWaveform.saw => 1 - 2 * phase,
  TestWaveform.triangle =>
    phase < 0.25 ? 4 * phase : (phase < 0.75 ? 2 - 4 * phase : 4 * phase - 4),
  TestWaveform.sine => math.sin(2 * math.pi * phase),
};

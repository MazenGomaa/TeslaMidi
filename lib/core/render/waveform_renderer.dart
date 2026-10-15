/// Test waveforms (signal-design.md §5, developer option): square, saw,
/// triangle or sine at the note frequency, one voice only. Each cycle is one
/// safety event: an accepted event draws one cycle from its time; a dropped
/// event leaves that cycle exact zero. Symmetric around zero.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import '../synth/burst_generator.dart';
import 'pulse_renderer.dart';
import 'pulse_shape.dart';

enum TestWaveform { none, square, saw, triangle, sine }

/// Value at [phase] in [0, 1) for amplitude 1. Every shape crosses zero
/// upwards at phase 0 (where the interrupter fires); the saw falls slowly
/// and jumps up at the cycle start, so its fast edge is the upward one.
double waveformValue(TestWaveform w, double phase) => switch (w) {
  TestWaveform.none => 0,
  TestWaveform.square => phase < 0.5 ? 1 : -1,
  TestWaveform.saw => 1 - 2 * phase,
  TestWaveform.triangle =>
    phase < 0.25 ? 4 * phase : (phase < 0.75 ? 2 - 4 * phase : 4 * phase - 4),
  TestWaveform.sine => math.sin(2 * math.pi * phase),
};

class WaveformRenderer extends PulseRenderer {
  final TestWaveform waveform;

  /// Voice segments of the pass (playback seconds) and the plan's mapping
  /// from output time to song time.
  final List<VoiceSegment> segments;
  final double songZero;
  final double songStart;

  WaveformRenderer(
    this.waveform,
    PulseShape shape,
    int sampleRate, {
    required this.segments,
    required this.songZero,
    required this.songStart,
    super.polarity,
  }) : super(shape, sampleRate);

  /// Period of the cycle starting at output time [t].
  double periodAt(double t) {
    final song = t - songZero + songStart;
    var lo = 0, hi = segments.length - 1, found = -1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (segments[mid].start <= song + 1e-9) {
        found = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    // The covering segment (one voice: segments do not overlap).
    for (var k = found; k >= 0 && k >= found - 2; k--) {
      final s = segments[k];
      if (s.start <= song + 1e-9 && song < s.end + 1e-9) return 1 / s.frequency;
    }
    return found >= 0 ? 1 / segments[found].frequency : 0.01;
  }

  @override
  Float32List render(List<double> times, int startSample, int length) {
    final out = Float32List(length);
    final end = startSample + length;
    final rate = sampleRate.toDouble();
    final a = shape.amplitude * (polarity == OutputPolarity.inverted ? -1 : 1);
    // Start a little before the chunk: a cycle (≤ 0.1 s at ≥ 10 Hz) that
    // began earlier may still be sounding.
    final from = startSample / rate - 0.1;
    var lo = 0, hi = times.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (times[mid] < from) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    for (var i = lo; i < times.length; i++) {
      final t = times[i];
      final period = periodAt(t);
      var cycleEnd = t + period;
      if (i + 1 < times.length && times[i + 1] < cycleEnd) {
        cycleEnd = times[i + 1];
      }
      final first = math.max((t * rate).ceil(), startSample);
      final last = math.min((cycleEnd * rate).ceil(), end);
      if ((t * rate).ceil() >= end) break;
      for (var n = first; n < last; n++) {
        final phase = (n / rate - t) / period;
        final v = a * waveformValue(waveform, phase.clamp(0.0, 0.999999));
        out[n - startSample] = v == 0 ? 0.0 : v; // keep +0.0 for silence
      }
    }
    return out;
  }
}

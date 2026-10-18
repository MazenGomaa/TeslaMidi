/// Renders accepted pulse times into mono float PCM (signal-design.md §3).
///
/// Each accepted event becomes one pulse. Pulses never overlap and are
/// written, not summed. Everything else is exact digital zero.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import '../safety/safety_settings.dart';
import 'pulse_shape.dart';

/// Output polarity (signal-design.md §3a). Some receivers invert the
/// signal; [inverted] pre-inverts it so the coil sees the normal pulse.
enum OutputPolarity { normal, inverted }

class PulseRenderer {
  final PulseShape shape;
  final int sampleRate;
  final OutputPolarity polarity;

  /// Pulse length in samples (fractional).
  final double _lengthSamples;

  PulseRenderer(
    this.shape,
    this.sampleRate, {
    this.polarity = OutputPolarity.normal,
  }) : _lengthSamples = shape.length * sampleRate;

  /// Minimum spacing the renderer accepts: P + S (signal-design.md §3).
  double get minSpacing => shape.length + SafetySettings.settleMargin;

  /// Samples of one pulse whose rising edge is at [edgeSample] (fractional),
  /// area-sampled: sample n = mean of the continuous shape over [n, n+1).
  /// The first sample therefore holds A × (fraction of that sample after the
  /// edge). Values are rounded to float32 (the output format), then the
  /// residual is moved into the most negative sample so the samples as
  /// output sum to zero within one float32 rounding step (only for DC-free
  /// shapes; see [PulseShape.dcFree]).
  /// Returns (first sample index, values).
  (int, Float32List) pulseSamples(double edgeSample) {
    final first = edgeSample.floor();
    final last = (edgeSample + _lengthSamples).ceil(); // exclusive
    final values = Float32List(last - first);
    final rate = sampleRate.toDouble();
    var sum = 0.0;
    var minIdx = 0;
    for (var i = 0; i < values.length; i++) {
      final a = first + i - edgeSample;
      values[i] = shape.integral(a + 1, rate) - shape.integral(a, rate);
      sum += values[i]; // sum of the float32-rounded values, in double
      if (values[i] < values[minIdx]) minIdx = i;
    }
    // A lobe-less pulse (generator, "negative lobe off") is not DC-free.
    if (shape.dcFree) values[minIdx] -= sum;
    return (first, values);
  }

  /// Renders pulses with edge times [times] (seconds, sorted) into a new
  /// mono buffer covering samples [startSample, startSample + length).
  ///
  /// Throws [StateError] if two pulses are closer than P + S: the safety
  /// engine's gap must prevent that, and overlapping pulses would have to be
  /// summed, which is never allowed.
  Float32List render(List<double> times, int startSample, int length) {
    final out = Float32List(length);
    final end = startSample + length;
    // First pulse that can reach into the block.
    var i = _firstEndingAfter(times, startSample);
    for (; i < times.length; i++) {
      final edge = times[i] * sampleRate;
      if (edge.floor() >= end) break;
      if (i > 0 && times[i] - times[i - 1] < minSpacing - 1e-12) {
        throw StateError(
          'Pulses at ${times[i - 1]} s and ${times[i]} s are closer than the '
          'pulse length + settle margin (${minSpacing * 1e6} µs).',
        );
      }
      final (first, values) = pulseSamples(edge);
      final from = math.max(first, startSample);
      final to = math.min(first + values.length, end);
      final sign = polarity == OutputPolarity.inverted ? -1.0 : 1.0;
      for (var n = from; n < to; n++) {
        final v = values[n - first];
        // `v != 0` keeps silence as +0.0 (never −0.0) when inverted.
        out[n - startSample] = v != 0 ? sign * v : 0.0;
      }
    }
    return out;
  }

  int _firstEndingAfter(List<double> times, int sample) {
    var lo = 0, hi = times.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if ((times[mid] * sampleRate + _lengthSamples).ceil() <= sample) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }
}

/// Mono → interleaved stereo with the same signal on both channels.
Float32List monoToStereo(Float32List mono) {
  final out = Float32List(mono.length * 2);
  for (var i = 0; i < mono.length; i++) {
    out[2 * i] = mono[i];
    out[2 * i + 1] = mono[i];
  }
  return out;
}

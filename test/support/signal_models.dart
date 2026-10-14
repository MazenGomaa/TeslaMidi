import 'dart:math' as math;
import 'dart:typed_data';

/// Comparator with hysteresis, as in the fixed-burst interrupter
/// (hardware.md §A): fires on an upward crossing of [upper]; must fall below
/// [lower] to re-arm. Returns trigger sample indices.
List<int> comparatorTriggers(
  List<double> signal, {
  required double upper,
  required double lower,
}) {
  final out = <int>[];
  var armed = true;
  for (var i = 0; i < signal.length; i++) {
    final v = signal[i];
    if (armed && v > upper) {
      out.add(i);
      armed = false;
    } else if (!armed && v < lower) {
      armed = true;
    }
  }
  return out;
}

/// Linear-phase FIR low-pass (windowed sinc). A rectangular window rings
/// like a lossy codec (≈ 9 % Gibbs overshoot, before and after edges).
Float64List firLowPass({
  required int sampleRate,
  double cutoff = 16000,
  int taps = 127,
  bool rectangular = true,
}) {
  assert(taps.isOdd);
  final h = Float64List(taps);
  final m = (taps - 1) / 2;
  final fc = cutoff / sampleRate;
  var sum = 0.0;
  for (var i = 0; i < taps; i++) {
    final x = i - m;
    final sinc = x == 0
        ? 2 * fc
        : math.sin(2 * math.pi * fc * x) / (math.pi * x);
    final w = rectangular
        ? 1.0
        : 0.5 - 0.5 * math.cos(2 * math.pi * i / (taps - 1));
    h[i] = sinc * w;
    sum += h[i];
  }
  for (var i = 0; i < taps; i++) {
    h[i] /= sum;
  }
  return h;
}

/// Convolves and removes the filter's group delay, so output sample n lines
/// up with input sample n.
Float64List filter(List<double> x, Float64List h) {
  final delay = (h.length - 1) ~/ 2;
  final y = Float64List(x.length);
  for (var n = 0; n < x.length; n++) {
    var acc = 0.0;
    for (var k = 0; k < h.length; k++) {
      final i = n + delay - k;
      if (i >= 0 && i < x.length) acc += h[k] * x[i];
    }
    y[n] = acc;
  }
  return y;
}

/// Times (in samples, fractional) where the signal rises through [level],
/// linearly interpolated between samples (sample n taken at n + 0.5, the
/// centre of its interval).
List<double> risingCrossings(List<double> s, double level) {
  final out = <double>[];
  for (var i = 1; i < s.length; i++) {
    if (s[i - 1] <= level && s[i] > level) {
      final f = (level - s[i - 1]) / (s[i] - s[i - 1]);
      out.add(i - 1 + 0.5 + f);
    }
  }
  return out;
}

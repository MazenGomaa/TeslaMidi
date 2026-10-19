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

/// The KB0032 interrupter's audio input (interrupter schematic,
/// `docs/schematic-notes.md` 93–111 and `issue-log.md`; values from the
/// user's drawing and measured caps, rated LIKELY there): J1 → R10 15 kΩ
/// with C10 ≈ 5.1 nF to ground (low-pass, τ ≈ 76.5 µs, ≈ 2.1 kHz) → C9
/// ≈ 500 nF into the comparator's bias network (≈ 20.7 kΩ: high-pass,
/// τ ≈ 10.3 ms, ≈ 15 Hz). [volts] is the input in volts (sample-and-hold
/// between samples, as a DAC holds them); the result is the voltage at the
/// comparator input relative to its 2.5 V bias, one value per input sample
/// (taken at the sample's end). Each sample is integrated in [substeps]
/// exact steps. Loading of the low-pass by the high-pass is ignored (the
/// 20.7 kΩ is in series with 500 nF, ≫ C10, at the frequencies that matter;
/// UNVERIFIED approximation, open item Q-D2).
List<double> interrupterInput(
  List<double> volts,
  int sampleRate, {
  double lowPassTau = 15e3 * 5.1e-9,
  double highPassTau = 20.7e3 * 500e-9,
  int substeps = 8,
}) {
  final dt = 1 / (sampleRate * substeps);
  final aLp = math.exp(-dt / lowPassTau);
  final aHp = math.exp(-dt / highPassTau);
  final out = List<double>.filled(volts.length, 0);
  var lp = 0.0, hp = 0.0, lpPrev = 0.0;
  for (var i = 0; i < volts.length; i++) {
    for (var k = 0; k < substeps; k++) {
      lp = volts[i] + (lp - volts[i]) * aLp;
      hp = aHp * (hp + lp - lpPrev);
      lpPrev = lp;
    }
    out[i] = hp;
  }
  return out;
}

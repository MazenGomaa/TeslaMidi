/// Pulse shape (signal-design.md §3): +A for W, then a DC-balancing negative
/// lobe −L = −k·A held for H, then a linear ramp back to exact zero over R.
/// The only sharp upward step is the main rising edge.
library;

class PulseShape {
  static const double defaultAmplitude = 0.8;
  static const double defaultWidth = 150e-6;
  static const double defaultLobeRatio = 0.6;
  static const double defaultRamp = 100e-6;

  // Ranges (signal-design.md §3). A: normal UI; W, k, R: developer options.
  static const double minAmplitude = 0.05, maxAmplitude = 1.0;
  static const double minWidth = 100e-6, maxWidth = 1000e-6;
  static const double minLobeRatio = 0.3, maxLobeRatio = 1.0;
  static const double minRamp = 50e-6, maxRamp = 300e-6;

  /// Amplitude A (fraction of full scale).
  final double amplitude;

  /// Positive width W (seconds).
  final double width;

  /// Lobe ratio k = L / A.
  final double lobeRatio;

  /// Lobe hold H (seconds), computed for zero DC.
  final double hold;

  /// Lobe return ramp R (seconds). Lengthened when H would be negative.
  final double ramp;

  /// The ramp that was asked for (clamped), before any lengthening.
  final double requestedRamp;

  PulseShape._(
    this.amplitude,
    this.width,
    this.lobeRatio,
    this.hold,
    this.ramp,
    this.requestedRamp,
  );

  /// Builds a DC-free shape: `A·W = L·(H + R/2)` → `H = W/k − R/2`; if that
  /// is negative, `H = 0` and `R = 2W/k`. Values are clamped to their ranges.
  factory PulseShape({
    double amplitude = defaultAmplitude,
    double width = defaultWidth,
    double lobeRatio = defaultLobeRatio,
    double ramp = defaultRamp,
  }) {
    double c(double v, double lo, double hi) => v < lo ? lo : (v > hi ? hi : v);
    final a = c(amplitude, minAmplitude, maxAmplitude);
    final w = c(width, minWidth, maxWidth);
    final k = c(lobeRatio, minLobeRatio, maxLobeRatio);
    final requested = c(ramp, minRamp, maxRamp);
    var r = requested;
    var h = w / k - r / 2;
    if (h < 0) {
      h = 0;
      r = 2 * w / k;
    }
    return PulseShape._(a, w, k, h, r, requested);
  }

  /// Shortest positive width the generator's pass-through mode may use
  /// (M6). Below ≈ 100 µs a Bluetooth codec may not pass the pulse at all
  /// (hardware.md §B); the generator warns about that.
  static const double minCustomWidth = 10e-6;

  /// Generator only (M6): like the default factory, but the width may go
  /// down to [minCustomWidth] (pass-through on-time) and [lobe] false gives
  /// a plain +A rectangle of [width] with no negative lobe ("negative lobe
  /// off": not DC-free, puts DC on an AC-coupled input).
  factory PulseShape.custom({
    double amplitude = defaultAmplitude,
    double width = defaultWidth,
    double lobeRatio = defaultLobeRatio,
    double ramp = defaultRamp,
    bool lobe = true,
  }) {
    double c(double v, double lo, double hi) => v < lo ? lo : (v > hi ? hi : v);
    final a = c(amplitude, minAmplitude, maxAmplitude);
    final w = c(width, minCustomWidth, maxWidth);
    if (!lobe) return PulseShape._(a, w, 0, 0, 0, 0);
    final k = c(lobeRatio, minLobeRatio, maxLobeRatio);
    final requested = c(ramp, minRamp, maxRamp);
    var r = requested;
    var h = w / k - r / 2;
    if (h < 0) {
      h = 0;
      r = 2 * w / k;
    }
    return PulseShape._(a, w, k, h, r, requested);
  }

  /// False only for "negative lobe off" ([PulseShape.custom] with no lobe).
  bool get dcFree => lobeRatio > 0;

  /// Lobe depth L = k·A.
  double get lobe => lobeRatio * amplitude;

  /// Total pulse length P = W + H + R (seconds).
  double get length => width + hold + ramp;

  /// Integral of the continuous shape from 0 to [tau] (tau in the same unit
  /// as the shape's times, here scaled by [scale]: 1 = seconds, sampleRate =
  /// samples). Exactly 0 for tau ≥ P (up to rounding).
  double integral(double tau, double scale) {
    final w = width * scale, h = hold * scale, r = ramp * scale;
    final a = amplitude, l = lobe;
    if (tau <= 0) return 0;
    if (tau <= w) return a * tau;
    if (tau <= w + h) return a * w - l * (tau - w);
    final u = tau - w - h;
    if (u < r) return a * w - l * h - l * (u - u * u / (2 * r));
    return a * w - l * h - l * r / 2;
  }

  /// Equal when every parameter is equal (a shape is rebuilt from settings
  /// on each read; previews compare by value).
  @override
  bool operator ==(Object other) =>
      other is PulseShape &&
      other.amplitude == amplitude &&
      other.width == width &&
      other.lobeRatio == lobeRatio &&
      other.hold == hold &&
      other.ramp == ramp &&
      other.requestedRamp == requestedRamp;

  @override
  int get hashCode =>
      Object.hash(amplitude, width, lobeRatio, hold, ramp, requestedRamp);

  @override
  String toString() =>
      'PulseShape(A $amplitude, W ${width * 1e6} µs, k $lobeRatio, '
      'H ${hold * 1e6} µs, R ${ramp * 1e6} µs, P ${length * 1e6} µs)';
}

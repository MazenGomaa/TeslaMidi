/// Safety limits (safety-engine.md §1). Defaults and hard ranges are
/// requirements: do not change them without the user's approval.
library;

class SafetySettings {
  // Hard ranges and defaults, safety-engine.md §1.
  static const double defaultMaxBps = 400;
  static const double minMaxBps = 10;
  static const double maxMaxBps = 2000;

  static const double defaultAllowance = 0.020; // s
  static const double minAllowance = 0.005;
  static const double maxAllowance = 0.100;

  static const double defaultMinGap = 0.0006; // s
  static const double minMinGap = 0.0003;
  static const double maxMinGap = 0.020;

  static const double defaultMaxDuty = 0.05; // fraction
  static const double minMaxDuty = 0.005;
  static const double maxMaxDuty = 0.10;

  /// On-time hard range (user approval 2026-10-19, open item Q-S3): the
  /// interrupter's real burst length; it feeds the duty limit.
  static const double minOnTime = 10e-6;
  static const double maxOnTime = 300e-6;

  /// Settle margin S after a pulse (signal-design.md §3), fixed.
  static const double settleMargin = 50e-6;

  /// Average bursts per second (token refill rate).
  final double maxBps;

  /// Token-bucket size expressed as time at [maxBps] (seconds).
  final double allowance;

  /// Minimum time between accepted burst starts (seconds).
  final double minGap;

  /// Max duty as a fraction (0.05 = 5 %). Used only when [onTime] is set.
  final double maxDuty;

  /// Interrupter on-time per burst (seconds), profile Advanced. Null = unset.
  /// Hard range [minOnTime]–[maxOnTime] (Q-S3, 2026-10-19).
  final double? onTime;

  const SafetySettings({
    this.maxBps = defaultMaxBps,
    this.allowance = defaultAllowance,
    this.minGap = defaultMinGap,
    this.maxDuty = defaultMaxDuty,
    this.onTime,
  });

  /// Token-bucket size in pulses: max(1, MaxBPS × allowance) (default 8).
  /// At least one pulse, so low limits still play (user decision Q-S2).
  double get bucketSize {
    final b = maxBps * allowance;
    return b < 1 ? 1 : b;
  }

  /// Duty-bucket size in seconds of on-time: max(on-time, Max duty ×
  /// allowance), so at least one burst fits (user decision Q-S2).
  double get dutyBucketSize {
    final b = maxDuty * allowance;
    final t = onTime;
    return t != null && b < t ? t : b;
  }

  /// Highest possible instantaneous rate: 1 / minimum gap.
  double get peakRate => 1 / minGap;

  /// Effective average limit in bursts/s, including the duty limit.
  double get effectiveMaxBps {
    final t = onTime;
    if (t == null || t <= 0) return maxBps;
    final dutyBps = maxDuty / t;
    return dutyBps < maxBps ? dutyBps : maxBps;
  }

  /// [t] when it is a usable on-time, else null ("not set"). Zero, negative,
  /// NaN or infinite on-times would turn the duty bucket off or upside down
  /// (review M2); no hard range is specified yet (Q-S3).
  static double? validOnTime(double? t) =>
      t != null && t.isFinite && t > 0 ? t : null;

  /// Clamps every value into its hard range and reports what changed.
  /// Used on profile load/import (safety-engine.md §1).
  static ClampResult clamped({
    required double maxBps,
    required double allowance,
    required double minGap,
    double maxDuty = defaultMaxDuty,
    double? onTime,
  }) {
    final notes = <String>[];
    double clamp(
      String name,
      double v,
      double lo,
      double hi,
      String unit,
      double scale,
    ) {
      final c = v.isNaN ? lo : (v < lo ? lo : (v > hi ? hi : v));
      if (c != v) {
        notes.add(
          '$name ${_fmt(v * scale)} $unit is outside '
          '${_fmt(lo * scale)}–${_fmt(hi * scale)} $unit; '
          'set to ${_fmt(c * scale)} $unit.',
        );
      }
      return c;
    }

    final s = SafetySettings(
      maxBps: clamp('Max BPS', maxBps, minMaxBps, maxMaxBps, 'BPS', 1),
      allowance: clamp(
        'Burst allowance',
        allowance,
        minAllowance,
        maxAllowance,
        'ms',
        1e3,
      ),
      minGap: clamp('Minimum gap', minGap, minMinGap, maxMinGap, 'ms', 1e3),
      maxDuty: clamp('Max duty', maxDuty, minMaxDuty, maxMaxDuty, '%', 100),
      onTime: validOnTime(onTime) == null
          ? null
          : clamp('On-time', onTime!, minOnTime, maxOnTime, 'µs', 1e6),
    );
    if (onTime != null && s.onTime == null) {
      notes.add('On-time ${_fmt(onTime * 1e6)} µs is not valid; not set.');
    }
    return ClampResult(s, notes);
  }

  /// Raises the minimum gap to pulse length + settle margin when needed
  /// (safety-engine.md §2, backstop for the profile editor).
  ClampResult withGapForPulse(double pulseLength) {
    final needed = pulseLength + settleMargin;
    // Tolerance: 450 µs + 50 µs is not exactly 0.0005 in doubles.
    if (minGap >= needed - 1e-12) return ClampResult(this, const []);
    return ClampResult(copyWith(minGap: needed), [
      'Minimum gap ${_fmt(minGap * 1e3)} ms is shorter than the pulse '
          '(${_fmt(pulseLength * 1e6)} µs) + settle margin; '
          'raised to ${_fmt(needed * 1e3)} ms.',
    ]);
  }

  SafetySettings copyWith({
    double? maxBps,
    double? allowance,
    double? minGap,
    double? maxDuty,
    double? onTime,
  }) => SafetySettings(
    maxBps: maxBps ?? this.maxBps,
    allowance: allowance ?? this.allowance,
    minGap: minGap ?? this.minGap,
    maxDuty: maxDuty ?? this.maxDuty,
    onTime: onTime ?? this.onTime,
  );

  @override
  String toString() =>
      'SafetySettings(maxBps $maxBps, allowance $allowance s, minGap $minGap s, '
      'maxDuty $maxDuty, onTime $onTime)';
}

String _fmt(double v) {
  final s = v.toStringAsFixed(3);
  return s.contains('.') ? s.replaceFirst(RegExp(r'\.?0+$'), '') : s;
}

class ClampResult {
  final SafetySettings settings;

  /// One user-readable line per changed value. Empty when nothing changed.
  final List<String> notes;
  const ClampResult(this.settings, this.notes);
  bool get changed => notes.isNotEmpty;
}

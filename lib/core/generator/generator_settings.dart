/// Generator settings (M6, screens.md §8): everything the Generator tab can
/// set, immutable, clamped to its ranges, saved as JSON. The safety limits
/// are clamped to the hard ranges of safety-engine.md §1 like a profile's.
library;

import '../render/pulse_shape.dart';
import '../safety/safety_settings.dart';
import 'waveform.dart';

/// Pulse train (one burst per period) or a single-voice test waveform
/// (signal-design.md §5).
enum GenMode { pulses, waveform }

/// Gate (interrupter "burst mode"): off, on/off by time, or N pulses then a
/// pause.
enum GateMode { off, time, count }

double _c(double v, double lo, double hi) =>
    v.isNaN ? lo : (v < lo ? lo : (v > hi ? hi : v));

class GeneratorSettings {
  // Ranges.
  static const double minFrequency = 0.1, maxFrequency = 5000;
  static const double minGateTime = 0.001, maxGateTime = 10;
  static const int minGateCount = 1, maxGateCount = 1000;
  static const double minSweepTime = 0.1, maxSweepTime = 600;
  static const double maxFmDepth = 24, minFmRate = 0.1, maxFmRate = 50;
  static const double minSquareWidth = 0.05, maxSquareWidth = 0.95;
  static const double minPassWidth = 0.2, maxPassWidth = 1.0;
  static const int minShots = 1, maxShots = 100;

  final GenMode mode;

  /// Tone 1 (Hz). With a sweep on, the sweep's start.
  final double frequency;

  /// Second tone, merged into the same event stream (never summed).
  /// Pulse mode only.
  final bool tone2On;
  final double tone2Frequency;

  final GateMode gate;
  final double gateOn; // s (time mode)
  final double gateOff; // s (pause in both modes)
  final int gateCount; // pulses per burst (count mode)

  final bool sweepOn;
  final double sweepTo; // Hz
  final double sweepTime; // s
  final bool sweepLog;
  final bool sweepLoop;

  /// Vibrato: ± semitones (0 = off) at [fmRate] Hz.
  final double fmDepth;
  final double fmRate;

  final TestWaveform waveform;
  final double squareWidth; // fraction of the period at +A

  /// Pulse shape: A, W (s), k, R (s), as signal-design.md §3.
  final double amplitude;
  final double width;
  final double lobeRatio;
  final double ramp;

  /// "Negative lobe off": a plain rectangle (DC on an AC-coupled input).
  final bool lobeOff;

  /// Pass-through interrupter (hardware.md §B): the pulse width is the
  /// on-time = on-time × [passWidth]. Needs an on-time and the polarity
  /// check.
  final bool passThrough;
  final double passWidth;

  /// The user checked on the scope that the coil input sees positive pulses
  /// (signal-design.md §3a: the wrong polarity makes the on-time H + R).
  final bool polarityChecked;

  final SafetySettings safety;

  /// Pulses per press of the Shot button.
  final int shots;

  const GeneratorSettings({
    this.mode = GenMode.pulses,
    this.frequency = 100,
    this.tone2On = false,
    this.tone2Frequency = 150,
    this.gate = GateMode.off,
    this.gateOn = 0.05,
    this.gateOff = 0.05,
    this.gateCount = 10,
    this.sweepOn = false,
    this.sweepTo = 1000,
    this.sweepTime = 10,
    this.sweepLog = true,
    this.sweepLoop = true,
    this.fmDepth = 0,
    this.fmRate = 5,
    this.waveform = TestWaveform.square,
    this.squareWidth = 0.5,
    this.amplitude = PulseShape.defaultAmplitude,
    this.width = PulseShape.defaultWidth,
    this.lobeRatio = PulseShape.defaultLobeRatio,
    this.ramp = PulseShape.defaultRamp,
    this.lobeOff = false,
    this.passThrough = false,
    this.passWidth = 1.0,
    this.polarityChecked = false,
    this.safety = const SafetySettings(),
    this.shots = 1,
  });

  /// Every value inside its range (used on load and on every edit).
  GeneratorSettings clamped() {
    final s = SafetySettings.clamped(
      maxBps: safety.maxBps,
      allowance: safety.allowance,
      minGap: safety.minGap,
      maxDuty: safety.maxDuty,
      onTime: safety.onTime,
    ).settings;
    return GeneratorSettings(
      mode: mode,
      frequency: _c(frequency, minFrequency, maxFrequency),
      tone2On: tone2On,
      tone2Frequency: _c(tone2Frequency, minFrequency, maxFrequency),
      gate: gate,
      gateOn: _c(gateOn, minGateTime, maxGateTime),
      gateOff: _c(gateOff, minGateTime, maxGateTime),
      gateCount: gateCount.clamp(minGateCount, maxGateCount),
      sweepOn: sweepOn,
      sweepTo: _c(sweepTo, minFrequency, maxFrequency),
      sweepTime: _c(sweepTime, minSweepTime, maxSweepTime),
      sweepLog: sweepLog,
      sweepLoop: sweepLoop,
      fmDepth: _c(fmDepth, 0, maxFmDepth),
      fmRate: _c(fmRate, minFmRate, maxFmRate),
      waveform: waveform,
      squareWidth: _c(squareWidth, minSquareWidth, maxSquareWidth),
      amplitude: _c(
        amplitude,
        PulseShape.minAmplitude,
        PulseShape.maxAmplitude,
      ),
      width: _c(width, PulseShape.minWidth, PulseShape.maxWidth),
      lobeRatio: _c(
        lobeRatio,
        PulseShape.minLobeRatio,
        PulseShape.maxLobeRatio,
      ),
      ramp: _c(ramp, PulseShape.minRamp, PulseShape.maxRamp),
      lobeOff: lobeOff,
      passThrough: passThrough,
      passWidth: _c(passWidth, minPassWidth, maxPassWidth),
      polarityChecked: polarityChecked,
      safety: s,
      shots: shots.clamp(minShots, maxShots),
    );
  }

  /// Pass-through is active only in pulse mode.
  bool get passThroughActive => passThrough && mode == GenMode.pulses;

  /// The pulse each accepted event gets.
  PulseShape get shape {
    final onTime = safety.onTime;
    if (passThroughActive && onTime != null) {
      return PulseShape.custom(
        amplitude: amplitude,
        width: onTime * passWidth,
        lobeRatio: lobeRatio,
        ramp: ramp,
        lobe: !lobeOff,
      );
    }
    if (lobeOff) {
      return PulseShape.custom(amplitude: amplitude, width: width, lobe: false);
    }
    return PulseShape(
      amplitude: amplitude,
      width: width,
      lobeRatio: lobeRatio,
      ramp: ramp,
    );
  }

  /// Limits as the engine uses them: hard ranges, and the gap at least the
  /// pulse length + settle margin (safety-engine.md §2).
  SafetySettings get effectiveSafety {
    final c = SafetySettings.clamped(
      maxBps: safety.maxBps,
      allowance: safety.allowance,
      minGap: safety.minGap,
      maxDuty: safety.maxDuty,
      onTime: safety.onTime,
    ).settings;
    final len = mode == GenMode.waveform ? 0.0 : shape.length;
    return c.withGapForPulse(len).settings;
  }

  /// Reasons the generator must not output; empty = may start.
  List<String> get blockers => [
    if (passThroughActive && safety.onTime == null)
      'Pass-through needs the on-time set (Limits).',
    if (passThroughActive && !polarityChecked)
      'Pass-through: confirm the polarity on the scope first.',
    // Q-S4 (2026-10-19): a pass-through interrupter would stay on for the
    // waveform's whole high part, not the counted on-time, so the duty
    // limit would be wrong: refused instead of silently ignored.
    if (passThrough && mode == GenMode.waveform)
      'Pass-through cannot be used with a waveform: switch to Pulses or '
          'turn pass-through off.',
  ];

  /// Shown on the page, not blocking.
  List<String> get warnings => [
    if (lobeOff && mode == GenMode.pulses)
      'Negative lobe off: the pulses are not DC-free. On an AC-coupled '
          'input the level drifts and the comparator may misfire.',
    if (passThroughActive)
      'Pass-through: the pulse width is the coil on-time. Use the wired '
          'output; Bluetooth codecs smear the width.',
    if (passThroughActive && shape.width < 100e-6)
      'Pulse width below 100 µs: a Bluetooth codec may not pass it at all.',
    // Q-S5 (2026-10-19): a slow slope through the threshold can trigger the
    // comparator more than once per cycle (UNVERIFIED on the coil).
    if (mode == GenMode.waveform &&
        (waveform == TestWaveform.sine || waveform == TestWaveform.triangle))
      'Sine and triangle may fire more than once per cycle; the extra '
          'bursts are not counted by the limits. Square or saw are safer.',
  ];

  GeneratorSettings copyWith({
    GenMode? mode,
    double? frequency,
    bool? tone2On,
    double? tone2Frequency,
    GateMode? gate,
    double? gateOn,
    double? gateOff,
    int? gateCount,
    bool? sweepOn,
    double? sweepTo,
    double? sweepTime,
    bool? sweepLog,
    bool? sweepLoop,
    double? fmDepth,
    double? fmRate,
    TestWaveform? waveform,
    double? squareWidth,
    double? amplitude,
    double? width,
    double? lobeRatio,
    double? ramp,
    bool? lobeOff,
    bool? passThrough,
    double? passWidth,
    bool? polarityChecked,
    SafetySettings? safety,
    int? shots,
  }) => GeneratorSettings(
    mode: mode ?? this.mode,
    frequency: frequency ?? this.frequency,
    tone2On: tone2On ?? this.tone2On,
    tone2Frequency: tone2Frequency ?? this.tone2Frequency,
    gate: gate ?? this.gate,
    gateOn: gateOn ?? this.gateOn,
    gateOff: gateOff ?? this.gateOff,
    gateCount: gateCount ?? this.gateCount,
    sweepOn: sweepOn ?? this.sweepOn,
    sweepTo: sweepTo ?? this.sweepTo,
    sweepTime: sweepTime ?? this.sweepTime,
    sweepLog: sweepLog ?? this.sweepLog,
    sweepLoop: sweepLoop ?? this.sweepLoop,
    fmDepth: fmDepth ?? this.fmDepth,
    fmRate: fmRate ?? this.fmRate,
    waveform: waveform ?? this.waveform,
    squareWidth: squareWidth ?? this.squareWidth,
    amplitude: amplitude ?? this.amplitude,
    width: width ?? this.width,
    lobeRatio: lobeRatio ?? this.lobeRatio,
    ramp: ramp ?? this.ramp,
    lobeOff: lobeOff ?? this.lobeOff,
    passThrough: passThrough ?? this.passThrough,
    passWidth: passWidth ?? this.passWidth,
    polarityChecked: polarityChecked ?? this.polarityChecked,
    safety: safety ?? this.safety,
    shots: shots ?? this.shots,
  ).clamped();

  /// Safety with the on-time cleared (copyWith cannot set null).
  GeneratorSettings withoutOnTime() => copyWith(
    safety: SafetySettings(
      maxBps: safety.maxBps,
      allowance: safety.allowance,
      minGap: safety.minGap,
      maxDuty: safety.maxDuty,
    ),
  );

  Map<String, Object?> toJson() => {
    'mode': mode.name,
    'frequency': frequency,
    'tone2On': tone2On,
    'tone2Frequency': tone2Frequency,
    'gate': gate.name,
    'gateOn': gateOn,
    'gateOff': gateOff,
    'gateCount': gateCount,
    'sweepOn': sweepOn,
    'sweepTo': sweepTo,
    'sweepTime': sweepTime,
    'sweepLog': sweepLog,
    'sweepLoop': sweepLoop,
    'fmDepth': fmDepth,
    'fmRate': fmRate,
    'waveform': waveform.name,
    'squareWidth': squareWidth,
    'amplitude': amplitude,
    'width': width,
    'lobeRatio': lobeRatio,
    'ramp': ramp,
    'lobeOff': lobeOff,
    'passThrough': passThrough,
    'passWidth': passWidth,
    'polarityChecked': polarityChecked,
    'maxBps': safety.maxBps,
    'allowance': safety.allowance,
    'minGap': safety.minGap,
    'maxDuty': safety.maxDuty,
    'onTime': safety.onTime,
    'shots': shots,
  };

  /// Unknown or missing values fall back to the defaults; everything is
  /// clamped.
  factory GeneratorSettings.fromJson(Map<String, Object?> j) {
    const d = GeneratorSettings();
    double n(String k, double def) =>
        j[k] is num ? (j[k] as num).toDouble() : def;
    int i(String k, int def) => j[k] is num ? (j[k] as num).round() : def;
    bool b(String k, bool def) => j[k] is bool ? j[k] as bool : def;
    T e<T extends Enum>(List<T> values, String k, T def) =>
        values.where((v) => v.name == j[k]).firstOrNull ?? def;
    return GeneratorSettings(
      mode: e(GenMode.values, 'mode', d.mode),
      frequency: n('frequency', d.frequency),
      tone2On: b('tone2On', d.tone2On),
      tone2Frequency: n('tone2Frequency', d.tone2Frequency),
      gate: e(GateMode.values, 'gate', d.gate),
      gateOn: n('gateOn', d.gateOn),
      gateOff: n('gateOff', d.gateOff),
      gateCount: i('gateCount', d.gateCount),
      sweepOn: b('sweepOn', d.sweepOn),
      sweepTo: n('sweepTo', d.sweepTo),
      sweepTime: n('sweepTime', d.sweepTime),
      sweepLog: b('sweepLog', d.sweepLog),
      sweepLoop: b('sweepLoop', d.sweepLoop),
      fmDepth: n('fmDepth', d.fmDepth),
      fmRate: n('fmRate', d.fmRate),
      waveform: e(TestWaveform.values, 'waveform', d.waveform),
      squareWidth: n('squareWidth', d.squareWidth),
      amplitude: n('amplitude', d.amplitude),
      width: n('width', d.width),
      lobeRatio: n('lobeRatio', d.lobeRatio),
      ramp: n('ramp', d.ramp),
      lobeOff: b('lobeOff', d.lobeOff),
      passThrough: b('passThrough', d.passThrough),
      passWidth: n('passWidth', d.passWidth),
      polarityChecked: b('polarityChecked', d.polarityChecked),
      safety: SafetySettings(
        maxBps: n('maxBps', d.safety.maxBps),
        allowance: n('allowance', d.safety.allowance),
        minGap: n('minGap', d.safety.minGap),
        maxDuty: n('maxDuty', d.safety.maxDuty),
        onTime: SafetySettings.validOnTime(
          j['onTime'] is num ? (j['onTime'] as num).toDouble() : null,
        ),
      ),
      shots: i('shots', d.shots),
    ).clamped();
  }

  @override
  bool operator ==(Object other) =>
      other is GeneratorSettings && _mapEquals(other.toJson(), toJson());

  @override
  int get hashCode => Object.hashAll(toJson().values);
}

bool _mapEquals(Map<String, Object?> a, Map<String, Object?> b) {
  if (a.length != b.length) return false;
  for (final k in a.keys) {
    if (a[k] != b[k]) return false;
  }
  return true;
}

/// A named set of generator settings.
class GeneratorPreset {
  final String name;
  final GeneratorSettings settings;
  final bool builtIn;
  const GeneratorPreset(this.name, this.settings, {this.builtIn = false});

  Map<String, Object?> toJson() => {
    'name': name,
    'settings': settings.toJson(),
  };

  factory GeneratorPreset.fromJson(Map<String, Object?> j) => GeneratorPreset(
    (j['name'] as String?) ?? 'Preset',
    GeneratorSettings.fromJson(
      (j['settings'] as Map?)?.cast<String, Object?>() ?? const {},
    ),
  );
}

/// Built-in presets (bench test signals and a few more).
/// All use the default limits.
const List<GeneratorPreset> builtinPresets = [
  GeneratorPreset(
    'Single pulse every second',
    GeneratorSettings(frequency: 1),
    builtIn: true,
  ),
  GeneratorPreset(
    'Fixed rate 100 per second',
    GeneratorSettings(frequency: 100),
    builtIn: true,
  ),
  GeneratorPreset(
    'Tone sweep 60–1000 Hz',
    GeneratorSettings(
      frequency: 60,
      sweepOn: true,
      sweepTo: 1000,
      sweepTime: 20,
    ),
    builtIn: true,
  ),
  GeneratorPreset(
    'Bursts: 300 Hz, 50 ms on, 450 ms off',
    GeneratorSettings(
      frequency: 300,
      gate: GateMode.time,
      gateOn: 0.05,
      gateOff: 0.45,
    ),
    builtIn: true,
  ),
  GeneratorPreset(
    'Two tones 220 + 330 Hz',
    GeneratorSettings(frequency: 220, tone2On: true, tone2Frequency: 330),
    builtIn: true,
  ),
  GeneratorPreset(
    'Vibrato 220 Hz',
    GeneratorSettings(frequency: 220, fmDepth: 1, fmRate: 5),
    builtIn: true,
  ),
  GeneratorPreset(
    'Square wave 200 Hz',
    GeneratorSettings(mode: GenMode.waveform, frequency: 200),
    builtIn: true,
  ),
];

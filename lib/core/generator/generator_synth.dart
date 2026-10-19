/// Generator (M6): a function generator for the bench, rendered in real time
/// like live mode. Tones make burst *times* (never summed waveforms); all
/// times merge into one stream → the same safety engine → one pulse per
/// accepted event. Waveform mode is the single-voice exception of
/// signal-design.md §5: one cycle per accepted event, a dropped cycle is
/// exact zero. Pure Dart.
///
/// Time is the output sample clock. The first [leadIn] seconds (at least
/// [startSilence]) are
/// exact zero. A settings change takes effect at the start of the next
/// chunk and never doubles a pulse: a tone keeps its pending phase.
library;

import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';

import '../render/pulse_renderer.dart';
import '../render/pulse_shape.dart';
import '../render/waveform_renderer.dart' show TestWaveform, waveformValue;
import '../safety/safety_engine.dart';
import '../safety/safety_settings.dart';
import '../song_render.dart' show clampLeadIn, startSilence;
import 'generator_settings.dart';

class _Tone {
  /// Next burst = anchor + count / frequency while the frequency stays the
  /// same (no accumulated rounding, as in live mode); re-anchored at every
  /// pulse while a sweep or vibrato changes it.
  double anchor = double.infinity;
  int count = 0;
  double frequency = 1;

  /// Time of the next burst (seconds), or infinity when idle.
  double get next => anchor + count / frequency;
  set next(double t) {
    anchor = t;
    count = 0;
  }

  /// Advances past a burst at [x] played at [f].
  void advance(double x, double f) {
    if (f == frequency && anchor.isFinite) {
      count++;
    } else {
      anchor = x;
      count = 1;
      frequency = f;
    }
  }
}

typedef _Pulse = ({double time, PulseRenderer renderer, double length});
typedef _Cycle = ({
  double time,
  double period,
  TestWaveform wave,
  double width,
  double amp,
});

class GeneratorSynth {
  final int sampleRate;

  /// Exact zero at the start (≥ [startSilence], Output setting).
  final double leadIn;

  GeneratorSettings _s;
  late SafetySettings _safety;
  late SafetyEngine _engine;
  late PulseRenderer _renderer;
  OutputPolarity _polarity;

  final SafetyCounters counters = SafetyCounters();

  int _frame = 0;

  /// Whether the continuous tone(s) run. Shots work either way.
  bool _toneOn;

  final _Tone _t1 = _Tone();
  final _Tone _t2 = _Tone();
  final List<double> _shots = [];

  late double _sweepStart = leadIn;
  late double _fmStart = leadIn;
  late double _gateStart = leadIn;
  int _burstCount = 0;
  double _closedUntil = double.negativeInfinity;
  int? _lastSample;

  /// Last accepted pulse (for the cross-shape overlap guard).
  double _lastAccepted = double.negativeInfinity;
  double _lastLength = 0;

  /// End of the last accepted waveform cycle: after a switch to pulse mode
  /// that cycle plays to its end and no pulse starts inside it (review M3).
  double _waveEnd = double.negativeInfinity;

  final List<_Pulse> _pulses = [];
  final List<_Cycle> _cycles = [];
  final Queue<double> _lastSecond = Queue();

  static const int logSize = 200;
  final Queue<({double time, Verdict verdict})> log = Queue();

  /// The last [scopeSeconds] of mono output (for the scope display).
  static const double scopeSeconds = 0.25;
  late final Float32List _scope = Float32List(
    (scopeSeconds * sampleRate).ceil(),
  );
  int _scopePos = 0; // frames written into the ring in total

  GeneratorSynth(
    GeneratorSettings settings,
    this.sampleRate, {
    this._polarity = OutputPolarity.normal,
    this._toneOn = true,
    double leadIn = startSilence,
  }) : leadIn = clampLeadIn(leadIn),
       _s = settings.clamped() {
    _safety = _s.effectiveSafety;
    _engine = SafetyEngine(_safety);
    _renderer = _newRenderer();
    if (_toneOn) _startTones(leadIn);
  }

  GeneratorSettings get settings => _s;
  SafetySettings get safety => _safety;
  bool get toneOn => _toneOn;

  /// Output time of the next chunk's first sample.
  double get now => _frame / sampleRate;
  double get _t => math.max(now, leadIn);

  /// Accepted pulses in the last second.
  int get bps => _lastSecond.length;

  PulseRenderer _newRenderer() =>
      PulseRenderer(_s.shape, sampleRate, polarity: _polarity);

  // ---- frequency ----

  double _sweepAt(double t) {
    final s = _s;
    if (!s.sweepOn) return s.frequency;
    var x = (t - _sweepStart) / s.sweepTime;
    if (x < 0) x = 0;
    if (s.sweepLoop) {
      x = x - x.floorToDouble();
    } else if (x > 1) {
      x = 1;
    }
    final f0 = s.frequency, f1 = s.sweepTo;
    return s.sweepLog
        ? f0 * math.pow(f1 / f0, x).toDouble()
        : f0 + (f1 - f0) * x;
  }

  double _fmFactor(double t) {
    final s = _s;
    if (s.fmDepth <= 0) return 1;
    final semis = s.fmDepth * math.sin(2 * math.pi * s.fmRate * (t - _fmStart));
    return math.pow(2, semis / 12).toDouble();
  }

  double _clampF(double f) => f < GeneratorSettings.minFrequency
      ? GeneratorSettings.minFrequency
      : (f > GeneratorSettings.maxFrequency
            ? GeneratorSettings.maxFrequency
            : f);

  /// Tone 1 frequency at [t] (sweep and vibrato applied).
  double frequencyAt(double t) => _clampF(_sweepAt(t) * _fmFactor(t));

  double _tone2At(double t) => _clampF(_s.tone2Frequency * _fmFactor(t));

  /// What the tone(s) ask for now, in bursts per second.
  double get askedRate {
    if (!_toneOn) return 0;
    final t = _t;
    var r = frequencyAt(t);
    if (_s.tone2On && _s.mode == GenMode.pulses) r += _tone2At(t);
    if (_s.gate == GateMode.time) r *= _s.gateOn / (_s.gateOn + _s.gateOff);
    return r;
  }

  // ---- control ----

  void _startTones(double t) {
    _t1.next = t;
    _t2.next = _s.tone2On && _s.mode == GenMode.pulses ? t : double.infinity;
    _sweepStart = t;
    _fmStart = t;
    _resetGate(t);
  }

  void _resetGate(double t) {
    _gateStart = t;
    _burstCount = 0;
    _closedUntil = double.negativeInfinity;
  }

  set toneOn(bool on) {
    if (on == _toneOn) return;
    _toneOn = on;
    if (on) {
      _startTones(_t);
    } else {
      _t1.next = double.infinity;
      _t2.next = double.infinity;
    }
  }

  set polarity(OutputPolarity p) {
    if (p == _polarity) return;
    _polarity = p;
    _renderer = _newRenderer();
  }

  /// Fires [n] pulses (default: the settings' shot count) from now, spaced
  /// at tone 1's period. They pass the safety engine like any pulse.
  void fire([int? n]) {
    final t = _t;
    final count = n ?? _s.shots;
    final f = frequencyAt(t);
    final from = _shots.isEmpty ? t : math.max(t, _shots.last + 1 / f);
    for (var i = 0; i < count; i++) {
      _shots.add(from + i / f);
    }
  }

  /// New settings apply at the next chunk. Tones keep their pending phase
  /// (no double pulse); the safety state carries over (no burst after a
  /// change); a changed sweep, vibrato or gate restarts from now.
  void update(GeneratorSettings next) {
    next = next.clamped();
    final old = _s;
    if (next == old) return;
    final t = _t;
    final f1Old = frequencyAt(t);
    final f2Old = _tone2At(t);
    _s = next;

    if (old.sweepOn != next.sweepOn ||
        old.sweepTo != next.sweepTo ||
        old.sweepTime != next.sweepTime ||
        old.sweepLog != next.sweepLog ||
        old.sweepLoop != next.sweepLoop ||
        (next.sweepOn && old.frequency != next.frequency)) {
      _sweepStart = t;
    }
    if (old.fmDepth != next.fmDepth || old.fmRate != next.fmRate) {
      _fmStart = t;
    }
    if (old.gate != next.gate ||
        old.gateOn != next.gateOn ||
        old.gateOff != next.gateOff ||
        old.gateCount != next.gateCount) {
      _resetGate(t);
    }

    if (_toneOn) {
      if (old.mode != next.mode) {
        _startTones(t);
      } else {
        _rescale(_t1, t, f1Old, frequencyAt(t));
        final want2 = next.tone2On && next.mode == GenMode.pulses;
        if (!want2) {
          _t2.next = double.infinity;
        } else if (_t2.next == double.infinity) {
          _t2.next = t;
        } else {
          _rescale(_t2, t, f2Old, _tone2At(t));
        }
      }
    }

    final safety = next.effectiveSafety;
    _engine = SafetyEngine.restore(safety, _engine.handover(safety, t));
    _safety = safety;
    _renderer = _newRenderer();
  }

  /// Keeps the fraction of the period still to go when the frequency
  /// changes from [fOld] to [fNew] at [t].
  void _rescale(_Tone tone, double t, double fOld, double fNew) {
    if (tone.next == double.infinity || fOld == fNew) return;
    if (tone.next > t) tone.next = t + (tone.next - t) * fOld / fNew;
  }

  /// Silences everything at once (Stop): tones off, shots cleared.
  void silence() {
    toneOn = false;
    _shots.clear();
  }

  // ---- gate ----

  /// Null when [x] may sound, else the time the gate opens again.
  double? _gateClosed(double x) {
    final s = _s;
    switch (s.gate) {
      case GateMode.off:
        return null;
      case GateMode.time:
        final period = s.gateOn + s.gateOff;
        final rel = x - _gateStart;
        var k = (rel / period).floorToDouble();
        // Rounding: a time at a window's start belongs to that window, not
        // to the end of the one before (else the gate would "reopen" at x
        // itself, forever: the freeze of 2026-10-18).
        if (rel - (k + 1) * period > -1e-9) k += 1;
        final into = rel - k * period;
        if (into < s.gateOn - 1e-12) return null;
        final reopen = _gateStart + (k + 1) * period;
        return reopen > x ? reopen : null;
      case GateMode.count:
        return x < _closedUntil ? _closedUntil : null;
    }
  }

  // ---- output ----

  /// Renders the next [frames] as interleaved stereo (mono on both).
  Float32List renderStereo(int frames) => monoToStereo(renderMono(frames));

  Float32List renderMono(int frames) {
    final t1 = (_frame + frames) / sampleRate;
    _generate(t1);
    // Cycles render in either mode: after a switch to pulses the last cycle
    // plays to its end instead of being cut mid-wave (review M3).
    final out = _cycles.isNotEmpty
        ? _renderCycles(frames)
        : Float32List(frames);
    if (_pulses.isNotEmpty) _renderPulses(out);
    _frame += frames;
    _prune();
    _toScope(out);
    return out;
  }

  /// Backstop: more events than this in one chunk means a scheduling bug;
  /// the chunk stops there instead of freezing the app (a 10 ms chunk at
  /// the 5 kHz maximum has ≈ 100).
  static const int maxStepsPerChunk = 100000;

  void _generate(double t1) {
    var steps = 0;
    while (steps++ < maxStepsPerChunk) {
      final shot = _shots.isEmpty ? double.infinity : _shots.first;
      final a = _t1.next, b = _t2.next;
      final x = math.min(shot, math.min(a, b));
      if (x >= t1) return;
      if (x == shot) {
        _shots.removeAt(0);
        _emit(x);
        continue;
      }
      final tone = x == a ? _t1 : _t2;
      final reopen = _gateClosed(x);
      if (reopen != null) {
        // Both tones restart together when the gate opens.
        if (_s.gate == GateMode.count) _burstCount = 0;
        _t1.next = _t1.next == double.infinity ? _t1.next : reopen;
        if (_t2.next != double.infinity) _t2.next = reopen;
        continue;
      }
      final f = tone == _t1 ? frequencyAt(x) : _tone2At(x);
      tone.advance(x, f);
      _emit(x, period: tone == _t1 ? 1 / f : null);
      if (_s.gate == GateMode.count && ++_burstCount >= _s.gateCount) {
        _closedUntil = x + _s.gateOff;
        _burstCount = 0;
      }
    }
  }

  void _emit(double x, {double? period}) {
    // Same-sample events merge into one (signal-design.md §2).
    final sample = (x * sampleRate).floor();
    if (sample == _lastSample) return;
    _lastSample = sample;
    final wave = _s.mode == GenMode.waveform;
    Verdict v;
    if (x - _lastAccepted < _lastLength + SafetySettings.settleMargin ||
        (!wave && x < _waveEnd)) {
      // A shorter shape after a change must not start inside the previous,
      // longer pulse (pulses are never summed); after a mode switch neither
      // a cycle nor a pulse starts inside the other (review M3). Counted as
      // a gap drop.
      v = Verdict.droppedGap;
      counters.count(v);
    } else {
      v = _engine.offer(x);
      counters.count(v);
    }
    log.add((time: x, verdict: v));
    if (log.length > logSize) log.removeFirst();
    if (v != Verdict.accepted) return;
    _lastSecond.add(x);
    if (wave) {
      final s = _s;
      final sign = _polarity == OutputPolarity.inverted ? -1.0 : 1.0;
      _cycles.add((
        time: x,
        period: period ?? 1 / frequencyAt(x),
        wave: s.waveform,
        width: s.squareWidth,
        amp: sign * s.amplitude,
      ));
      _lastAccepted = x;
      _lastLength = 0;
      _waveEnd = x + _cycles.last.period;
    } else {
      final len = _renderer.shape.length;
      _pulses.add((time: x, renderer: _renderer, length: len));
      _lastAccepted = x;
      _lastLength = len;
    }
  }

  void _renderPulses(Float32List out) {
    final start = _frame, end = _frame + out.length;
    var i = 0;
    while (i < _pulses.length) {
      final r = _pulses[i].renderer;
      final times = <double>[];
      while (i < _pulses.length && identical(_pulses[i].renderer, r)) {
        times.add(_pulses[i].time);
        i++;
      }
      if ((times.first * sampleRate).floor() >= end) continue;
      final part = r.render(times, start, out.length);
      for (var n = 0; n < out.length; n++) {
        if (part[n] != 0) out[n] = part[n];
      }
    }
  }

  Float32List _renderCycles(int frames) {
    final out = Float32List(frames);
    final start = _frame, end = _frame + frames;
    final rate = sampleRate.toDouble();
    for (var i = 0; i < _cycles.length; i++) {
      final c = _cycles[i];
      var cycleEnd = c.time + c.period;
      if (i + 1 < _cycles.length && _cycles[i + 1].time < cycleEnd) {
        cycleEnd = _cycles[i + 1].time;
      }
      final first = math.max((c.time * rate).ceil(), start);
      final last = math.min((cycleEnd * rate).ceil(), end);
      for (var n = first; n < last; n++) {
        final phase = ((n / rate - c.time) / c.period).clamp(0.0, 0.999999);
        final double v = c.wave == TestWaveform.square
            ? (phase < c.width ? 1.0 : -1.0)
            : waveformValue(c.wave, phase);
        final s = c.amp * v;
        out[n - start] = s == 0 ? 0.0 : s; // +0.0 for silence
      }
    }
    return out;
  }

  void _prune() {
    final t = now;
    _pulses.removeWhere((p) => p.time + p.length + 1 / sampleRate < t);
    // Keep the last cycle: its end depends on the next accepted one.
    while (_cycles.length > 1 &&
        _cycles[0].time + _cycles[0].period < t &&
        _cycles[1].time <= t) {
      _cycles.removeAt(0);
    }
    if (_cycles.length == 1 && _cycles[0].time + _cycles[0].period < t) {
      _cycles.clear();
    }
    while (_lastSecond.isNotEmpty && _lastSecond.first < t - 1) {
      _lastSecond.removeFirst();
    }
  }

  // ---- scope ----

  void _toScope(Float32List mono) {
    for (var i = 0; i < mono.length; i++) {
      _scope[(_scopePos + i) % _scope.length] = mono[i];
    }
    _scopePos += mono.length;
  }

  /// [window] seconds of the real output, triggered on the latest accepted
  /// pulse that has the whole window after it (10 % pre-trigger), else the
  /// newest samples. Never longer than [scopeSeconds].
  Float32List scope(double window) {
    final len = math.min((window * sampleRate).round(), _scope.length);
    final oldest = math.max(0, _scopePos - _scope.length);
    var startFrame = _scopePos - len;
    final pre = (len * 0.1).round();
    for (final t in _lastSecond.toList().reversed) {
      final s = (t * sampleRate).floor() - pre;
      if (s + len <= _scopePos && s >= oldest) {
        startFrame = s;
        break;
      }
    }
    final out = Float32List(len);
    for (var i = 0; i < len; i++) {
      final f = startFrame + i;
      if (f >= oldest && f < _scopePos) out[i] = _scope[f % _scope.length];
    }
    return out;
  }

  /// The pulse shape in use (for the preview).
  PulseShape get shape => _renderer.shape;
}

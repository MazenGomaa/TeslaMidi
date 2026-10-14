/// Safety engine (safety-engine.md §2): token bucket for average BPS, an
/// optional duty bucket, and a minimum gap. Pulses are dropped, never
/// delayed; accepted pulses keep their exact input time.
library;

import '../synth/pulse_event.dart';
import 'safety_settings.dart';

enum Verdict { accepted, droppedGap, droppedLimit }

class SafetyCounters {
  int sent = 0;
  int droppedGap = 0;
  int droppedLimit = 0;

  int get offered => sent + droppedGap + droppedLimit;

  void count(Verdict v) {
    switch (v) {
      case Verdict.accepted:
        sent++;
      case Verdict.droppedGap:
        droppedGap++;
      case Verdict.droppedLimit:
        droppedLimit++;
    }
  }

  @override
  String toString() =>
      'sent $sent, dropped by gap $droppedGap, dropped by limit $droppedLimit';
}

/// Streaming engine. Feed event times in non-decreasing order. Starts with
/// full buckets, which is valid after at least one allowance of silence
/// (safety-engine.md §4: every start/resume has 0.5 s of exact zero first).
class SafetyEngine {
  final SafetySettings settings;
  final SafetyCounters counters = SafetyCounters();

  double _tokens;
  double _dutyTokens;
  double _lastTime = double.negativeInfinity;
  double _lastAccepted = double.negativeInfinity;

  SafetyEngine(this.settings)
    : _tokens = settings.bucketSize,
      _dutyTokens = settings.dutyBucketSize;

  /// Decides one pulse at [time]. Order of checks: minimum gap, then the
  /// buckets. A dropped pulse consumes no tokens. When both would drop it,
  /// it counts as dropped by gap.
  Verdict offer(double time) {
    if (time < _lastTime) {
      throw ArgumentError(
        'Pulse times must be non-decreasing ($time < $_lastTime)',
      );
    }
    final dt = _lastTime == double.negativeInfinity ? 0.0 : time - _lastTime;
    _lastTime = time;

    _tokens += dt * settings.maxBps;
    if (_tokens > settings.bucketSize) _tokens = settings.bucketSize;

    final onTime = settings.onTime;
    if (onTime != null) {
      _dutyTokens += dt * settings.maxDuty;
      if (_dutyTokens > settings.dutyBucketSize) {
        _dutyTokens = settings.dutyBucketSize;
      }
    }

    final Verdict v;
    if (time - _lastAccepted < settings.minGap) {
      v = Verdict.droppedGap;
    } else if (_tokens < 1 || (onTime != null && _dutyTokens < onTime)) {
      v = Verdict.droppedLimit;
    } else {
      _tokens -= 1;
      if (onTime != null) _dutyTokens -= onTime;
      _lastAccepted = time;
      v = Verdict.accepted;
    }
    counters.count(v);
    return v;
  }
}

class SafetyResult {
  /// The input events that were accepted, unchanged (same objects).
  final List<PulseEvent> accepted;

  /// The dropped events with their reason, in time order.
  final List<({PulseEvent event, Verdict verdict})> dropped;
  final SafetyCounters counters;
  const SafetyResult(this.accepted, this.dropped, this.counters);
}

/// Runs a whole (time-sorted) stream through a fresh engine.
SafetyResult runSafety(List<PulseEvent> events, SafetySettings settings) {
  final engine = SafetyEngine(settings);
  final accepted = <PulseEvent>[];
  final dropped = <({PulseEvent event, Verdict verdict})>[];
  for (final e in events) {
    final v = engine.offer(e.time);
    if (v == Verdict.accepted) {
      accepted.add(e);
    } else {
      dropped.add((event: e, verdict: v));
    }
  }
  return SafetyResult(accepted, dropped, engine.counters);
}

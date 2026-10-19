/// File mode: two passes (architecture.md §3).
///
/// 1. Event pass (whole song, no audio): notes → voices → bursts → merged
///    pulse events. Then the safety engine decides each event.
/// 2. PCM pass (chunked): render accepted events into PCM a few seconds
///    ahead of the play position.
///
/// Output timeline: every plan starts with [startSilence] of exact zero
/// (safety-engine.md §4), then song time from the start position. On resume
/// or seek a new plan is made from that position with full buckets, which
/// the silence justifies.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'midi/midi_song.dart';
import 'profile/profile.dart';
import 'render/pulse_renderer.dart';
import 'safety/safety_engine.dart';
import 'safety/safety_settings.dart';
import 'synth/burst_generator.dart';
import 'synth/merger.dart';
import 'synth/pulse_event.dart';

/// Exact zero before any song, and after a seek or resume.
const double startSilence = 0.5;

/// Longest lead-in the user can choose (Output → Silence before playing,
/// 2026-10-18: some Bluetooth receivers clip the first notes while they
/// wake up). Longer exact-zero silence is only safer; [startSilence] stays
/// the minimum.
const double maxLeadIn = 2.0;

/// [leadIn] clamped to [startSilence]…[maxLeadIn].
double clampLeadIn(double leadIn) => leadIn < startSilence
    ? startSilence
    : (leadIn > maxLeadIn ? maxLeadIn : leadIn);

/// Merged pulse events for the whole song, before the safety engine.
class EventPass {
  final List<PulseEvent> events;
  final double songDuration;
  final int sampleRate;

  /// Who held each voice when, in playback seconds (for the note view).
  final List<VoiceSegment> segments;
  const EventPass(
    this.events,
    this.songDuration,
    this.sampleRate, [
    this.segments = const [],
  ]);

  factory EventPass.run(MidiSong song, Profile profile, int sampleRate) {
    if (profile.mode != ProfileMode.pulseTrain) {
      throw UnsupportedError('${profile.mode} is not available yet (M4).');
    }
    final g = generate(song, profile.music);
    final events = mergeBursts(
      g.bursts,
      sampleRate: sampleRate,
      width: profile.shape.width,
    );
    return EventPass(
      events,
      song.duration / profile.music.tempo,
      sampleRate,
      g.segments,
    );
  }
}

/// Safety decisions for playback from [songStart], on the output timeline.
/// The safety engine runs on output time, so a live settings change can
/// hand its state to the next plan without a reset ([RenderPlan.continued]).
class RenderPlan {
  /// Song position (seconds of this pass) that plays at [outputStart].
  final double songStart;

  /// Output time from which this plan produces sound.
  final double outputStart;

  /// Output time at which [songStart] plays.
  final double songZero;
  final SafetySettings safety;

  /// Engine state at [outputStart] and every event offered, so the state at
  /// any later time can be replayed exactly ([engineStateAt]).
  final EngineState initialState;
  final Float64List offered;

  /// Accepted edge times on the output timeline (seconds), sorted.
  final Float64List accepted;

  /// Dropped event times on the output timeline, per reason, sorted.
  final Float64List droppedGap;
  final Float64List droppedLimit;

  /// Output time at which this plan's song ends.
  final double outputDuration;

  const RenderPlan._(
    this.songStart,
    this.outputStart,
    this.songZero,
    this.safety,
    this.initialState,
    this.offered,
    this.accepted,
    this.droppedGap,
    this.droppedLimit,
    this.outputDuration,
  );

  /// Start or resume: [startSilence] of exact zero, then the song from
  /// [songStart] with a fresh engine (full buckets, justified by the
  /// silence).
  factory RenderPlan.from(
    EventPass pass,
    SafetySettings safety, {
    double songStart = 0,
    double leadIn = startSilence,
  }) => RenderPlan._run(
    pass,
    safety,
    songStart: songStart,
    songAtOutput: clampLeadIn(leadIn),
    outputStart: 0,
    initial: SafetyEngine(safety).state,
  );

  /// Live settings change: continues [previous] at output time [at] with a
  /// new [pass] and [safety], from song position [songAt] of the new pass.
  /// No silence: the engine state is handed over, so the limits hold across
  /// the change as if one engine had run. [at] must lie between pulses of
  /// [previous] (see [PlaybackTimeline.switchPoint]).
  factory RenderPlan.continued(
    RenderPlan previous,
    EventPass pass,
    SafetySettings safety, {
    required double at,
    required double songAt,
  }) {
    final old = SafetyEngine.restore(
      previous.safety,
      previous.engineStateAt(at),
    );
    return RenderPlan._run(
      pass,
      safety,
      songStart: songAt,
      songAtOutput: at,
      outputStart: at,
      initial: old.handover(safety, at),
    );
  }

  factory RenderPlan._run(
    EventPass pass,
    SafetySettings safety, {
    required double songStart,
    required double songAtOutput,
    required double outputStart,
    required EngineState initial,
  }) {
    final engine = SafetyEngine.restore(safety, initial);
    final off = <double>[],
        acc = <double>[],
        gap = <double>[],
        lim = <double>[];
    final shift = songAtOutput - songStart;
    for (final e in pass.events) {
      if (e.time < songStart) continue;
      final t = e.time + shift;
      off.add(t);
      switch (engine.offer(t)) {
        case Verdict.accepted:
          acc.add(t);
        case Verdict.droppedGap:
          gap.add(t);
        case Verdict.droppedLimit:
          lim.add(t);
      }
    }
    final rest = pass.songDuration - songStart;
    return RenderPlan._(
      songStart,
      outputStart,
      songAtOutput,
      safety,
      initial,
      Float64List.fromList(off),
      Float64List.fromList(acc),
      Float64List.fromList(gap),
      Float64List.fromList(lim),
      songAtOutput + (rest > 0 ? rest : 0),
    );
  }

  /// Song time (seconds of this pass) for an output time.
  double songTimeAt(double outputTime) =>
      songStart + (outputTime - songZero).clamp(0, double.infinity);

  /// The engine state just before output time [time] (exact replay).
  EngineState engineStateAt(double time) {
    final e = SafetyEngine.restore(safety, initialState);
    for (final t in offered) {
      if (t >= time) break;
      e.offer(t);
    }
    return e.state;
  }

  /// Counters and BPS meter for what has been output up to [outputTime].
  PlaybackStats statsAt(double outputTime) {
    final sent = _countAtOrBefore(accepted, outputTime);
    final lastSecond = sent - _countAtOrBefore(accepted, outputTime - 1);
    return PlaybackStats(
      sent: sent,
      droppedGap: _countAtOrBefore(droppedGap, outputTime),
      droppedLimit: _countAtOrBefore(droppedLimit, outputTime),
      bps: lastSecond,
    );
  }

  /// Totals for the whole plan.
  PlaybackStats get totals => PlaybackStats(
    sent: accepted.length,
    droppedGap: droppedGap.length,
    droppedLimit: droppedLimit.length,
    bps: 0,
  );
}

/// One stretch of output rendered by one plan and one renderer.
class TimelineSegment {
  final int startFrame;
  final RenderPlan plan;
  final PulseRenderer renderer;
  const TimelineSegment(this.startFrame, this.plan, this.renderer);
}

/// The whole output of one play session: a first plan, then one segment per
/// live settings change. Each segment renders only its own frames; switch
/// points lie between pulses, so no pulse is ever cut or summed.
class PlaybackTimeline {
  final int sampleRate;
  final List<TimelineSegment> _segments = [];

  PlaybackTimeline(RenderPlan first, PulseRenderer renderer)
    : sampleRate = renderer.sampleRate,
      soundStart = first.songZero {
    _segments.add(TimelineSegment(0, first, renderer));
  }

  /// Output time where the first plan's sound starts (after the lead-in).
  final double soundStart;

  /// Counters of segments already removed by [prune].
  int _retiredSent = 0, _retiredGap = 0, _retiredLimit = 0;

  List<TimelineSegment> get segments => List.unmodifiable(_segments);

  /// Frees segments that ended more than 1 s (the BPS window) before
  /// output frame [playedFrame]; their counters are kept. Each live change
  /// holds a whole-song plan, so a slider drag would otherwise keep MBs
  /// (review H4). Call with the played position only (never ahead of it).
  void prune(int playedFrame) {
    while (_segments.length > 1 &&
        _segments[1].startFrame <= playedFrame - sampleRate) {
      final seg = _segments.removeAt(0);
      final from = seg.startFrame / sampleRate;
      final to = _segments.first.startFrame / sampleRate;
      int count(Float64List xs) =>
          _countBefore(xs, to) - _countBefore(xs, from);
      _retiredSent += count(seg.plan.accepted);
      _retiredGap += count(seg.plan.droppedGap);
      _retiredLimit += count(seg.plan.droppedLimit);
    }
  }

  RenderPlan get current => _segments.last.plan;

  int get totalFrames => (current.outputDuration * sampleRate).ceil();

  /// The first frame ≥ [frame] where no pulse of the current plan is still
  /// sounding: a pulse that started before [frame] is allowed to finish.
  int switchPoint(int frame) {
    final seg = _segments.last;
    final t = frame / sampleRate;
    final acc = seg.plan.accepted;
    final i = _countAtOrBefore(acc, t) - 1;
    var end = t;
    if (i >= 0) {
      final pulseEnd = acc[i] + seg.renderer.shape.length;
      if (pulseEnd > end) end = pulseEnd;
    }
    final f = (end * sampleRate).ceil();
    return f < seg.startFrame ? seg.startFrame : f;
  }

  /// Adds a segment from [startFrame] on (must come from [switchPoint]).
  void add(int startFrame, RenderPlan plan, PulseRenderer renderer) {
    if (startFrame < _segments.last.startFrame) {
      throw ArgumentError('Segments must be added in time order.');
    }
    while (_segments.length > 1 && _segments.last.startFrame == startFrame) {
      _segments.removeLast(); // replaced before it played
    }
    _segments.add(TimelineSegment(startFrame, plan, renderer));
  }

  /// Interleaved stereo frames [startFrame, startFrame + frames), clipped to
  /// the end. Empty when past the end.
  Float32List chunk(int startFrame, int frames) {
    final n = (totalFrames - startFrame).clamp(0, frames);
    if (n == 0) return Float32List(0);
    final mono = Float32List(n);
    final end = startFrame + n;
    for (var k = 0; k < _segments.length; k++) {
      final seg = _segments[k];
      final segEnd = k + 1 < _segments.length
          ? _segments[k + 1].startFrame
          : end;
      final from = seg.startFrame > startFrame ? seg.startFrame : startFrame;
      final to = segEnd < end ? segEnd : end;
      if (to <= from) continue;
      final part = seg.renderer.render(seg.plan.accepted, from, to - from);
      mono.setRange(from - startFrame, to - startFrame, part);
    }
    return monoToStereo(mono);
  }

  TimelineSegment _segmentAt(double t) {
    final f = t * sampleRate;
    for (var k = _segments.length - 1; k > 0; k--) {
      if (f >= _segments[k].startFrame) return _segments[k];
    }
    return _segments.first;
  }

  /// Song time of the plan playing at output time [t].
  double songTimeAt(double t) => _segmentAt(t).plan.songTimeAt(t);

  /// Counters and 1 s BPS meter over all segments up to output time [t]
  /// (inclusive). Each segment counts only its own span.
  PlaybackStats statsAt(double t) {
    var sent = _retiredSent, gap = _retiredGap, lim = _retiredLimit, bps = 0;
    for (var k = 0; k < _segments.length; k++) {
      final seg = _segments[k];
      final from = seg.startFrame / sampleRate;
      if (from > t) break;
      final next = k + 1 < _segments.length
          ? _segments[k + 1].startFrame / sampleRate
          : null;
      // Events of this segment in [from, end): end = next segment, or just
      // after t when t lies inside this segment.
      int upTo(Float64List xs) => next != null && next <= t
          ? _countBefore(xs, next)
          : _countAtOrBefore(xs, t);
      int count(Float64List xs) => upTo(xs) - _countBefore(xs, from);
      sent += count(seg.plan.accepted);
      gap += count(seg.plan.droppedGap);
      lim += count(seg.plan.droppedLimit);
      // BPS: accepted in (t − 1, t] within this segment's span.
      final acc = seg.plan.accepted;
      final lo = t - 1 >= from
          ? _countAtOrBefore(acc, t - 1)
          : _countBefore(acc, from);
      final hi = upTo(acc);
      if (hi > lo) bps += hi - lo;
    }
    return PlaybackStats(
      sent: sent,
      droppedGap: gap,
      droppedLimit: lim,
      bps: bps,
    );
  }
}

int _countBefore(Float64List sorted, double t) {
  var lo = 0, hi = sorted.length;
  while (lo < hi) {
    final mid = (lo + hi) >> 1;
    if (sorted[mid] < t) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  return lo;
}

int _countAtOrBefore(Float64List sorted, double t) {
  var lo = 0, hi = sorted.length;
  while (lo < hi) {
    final mid = (lo + hi) >> 1;
    if (sorted[mid] <= t) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  return lo;
}

/// Pulses per time bin over the whole song, for the BPS graph
/// (screens.md §1). Times are song (playback) seconds.
class BpsGraph {
  final double binSeconds;

  /// Per bin: accepted pulses, and pulses dropped (gap or limit).
  final Int32List accepted;
  final Int32List dropped;
  final double limitBps;

  const BpsGraph(this.binSeconds, this.accepted, this.dropped, this.limitBps);

  /// From a plan that starts at song time 0 ([RenderPlan.from]).
  factory BpsGraph.from(RenderPlan plan, {double binSeconds = 0.25}) {
    final duration = plan.outputDuration - plan.songZero;
    final n = math.max(1, (duration / binSeconds).ceil());
    final acc = Int32List(n), drop = Int32List(n);
    void count(Float64List times, Int32List into) {
      for (final t in times) {
        final i = ((t - plan.songZero) / binSeconds).floor();
        if (i >= 0 && i < n) into[i]++;
      }
    }

    count(plan.accepted, acc);
    count(plan.droppedGap, drop);
    count(plan.droppedLimit, drop);
    return BpsGraph(binSeconds, acc, drop, plan.safety.effectiveMaxBps);
  }

  int get length => accepted.length;

  /// Accepted rate in bin [i], pulses per second.
  double bpsAt(int i) => accepted[i] / binSeconds;
}

class PlaybackStats {
  final int sent;
  final int droppedGap;
  final int droppedLimit;

  /// Accepted pulses in the last second.
  final int bps;
  const PlaybackStats({
    required this.sent,
    required this.droppedGap,
    required this.droppedLimit,
    required this.bps,
  });

  static const zero = PlaybackStats(
    sent: 0,
    droppedGap: 0,
    droppedLimit: 0,
    bps: 0,
  );
}

/// Second pass: renders a plan into interleaved stereo float PCM chunks
/// (mono duplicated to both channels).
class PcmChunker {
  final RenderPlan plan;
  final PulseRenderer renderer;

  PcmChunker(this.plan, this.renderer);

  int get sampleRate => renderer.sampleRate;

  /// Total frames in the plan.
  int get totalFrames => (plan.outputDuration * sampleRate).ceil();

  /// Interleaved stereo frames [startFrame, startFrame + frames), clipped to
  /// the plan's end. Empty when past the end.
  Float32List chunk(int startFrame, int frames) {
    final n = (totalFrames - startFrame).clamp(0, frames);
    if (n == 0) return Float32List(0);
    return monoToStereo(renderer.render(plan.accepted, startFrame, n));
  }
}

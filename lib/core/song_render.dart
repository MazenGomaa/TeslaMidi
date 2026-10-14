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

/// Merged pulse events for the whole song, before the safety engine.
class EventPass {
  final List<PulseEvent> events;
  final double songDuration;
  final int sampleRate;
  const EventPass(this.events, this.songDuration, this.sampleRate);

  factory EventPass.run(MidiSong song, Profile profile, int sampleRate) {
    if (profile.mode != ProfileMode.pulseTrain) {
      throw UnsupportedError('${profile.mode} is not available yet (M4).');
    }
    final bursts = generateBursts(song, profile.music);
    final events = mergeBursts(
      bursts,
      sampleRate: sampleRate,
      width: profile.shape.width,
    );
    return EventPass(events, song.duration / profile.music.tempo, sampleRate);
  }
}

/// Safety decisions for playback from [songStart], on the output timeline.
class RenderPlan {
  final double songStart;
  final SafetySettings safety;

  /// Accepted edge times on the output timeline (seconds), sorted.
  final Float64List accepted;

  /// Dropped event times on the output timeline, per reason, sorted.
  final Float64List droppedGap;
  final Float64List droppedLimit;

  /// Output length: silence + rest of the song.
  final double outputDuration;

  const RenderPlan._(
    this.songStart,
    this.safety,
    this.accepted,
    this.droppedGap,
    this.droppedLimit,
    this.outputDuration,
  );

  /// Runs a fresh safety engine (full buckets) over the events at or after
  /// [songStart].
  factory RenderPlan.from(
    EventPass pass,
    SafetySettings safety, {
    double songStart = 0,
  }) {
    final engine = SafetyEngine(safety);
    final acc = <double>[], gap = <double>[], lim = <double>[];
    final offset = startSilence - songStart;
    for (final e in pass.events) {
      if (e.time < songStart) continue;
      final t = e.time + offset;
      switch (engine.offer(e.time)) {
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
      safety,
      Float64List.fromList(acc),
      Float64List.fromList(gap),
      Float64List.fromList(lim),
      startSilence + (rest > 0 ? rest : 0),
    );
  }

  /// Song time for an output time.
  double songTimeAt(double outputTime) =>
      songStart + (outputTime - startSilence).clamp(0, double.infinity);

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

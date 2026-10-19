import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:tesla_midi/core/midi/smf_parser.dart';
import 'package:tesla_midi/core/profile/builtin_profiles.dart';
import 'package:tesla_midi/core/profile/profile.dart';
import 'package:tesla_midi/core/render/pulse_renderer.dart';
import 'package:tesla_midi/core/render/pulse_shape.dart';
import 'package:tesla_midi/core/safety/safety_settings.dart';
import 'package:tesla_midi/core/song_render.dart';
import 'package:tesla_midi/core/tunes/builtin_tunes.dart';

import '../support/signal_models.dart';

const rate = 48000;

/// Renders a whole timeline in chunks, like the player does.
List<double> renderAll(PlaybackTimeline tl, {int chunk = 4800}) {
  final out = <double>[];
  for (var f = 0; f < tl.totalFrames; f += chunk) {
    final c = tl.chunk(f, chunk);
    for (var i = 0; i < c.length; i += 2) {
      expect(c[i + 1], c[i]); // mono on both channels
      out.add(c[i]);
    }
  }
  return out;
}

/// Accepted pulses actually used: each segment's own span.
List<double> usedPulses(PlaybackTimeline tl) {
  final out = <double>[];
  final segs = tl.segments;
  for (var k = 0; k < segs.length; k++) {
    final from = segs[k].startFrame / rate;
    final to = k + 1 < segs.length ? segs[k + 1].startFrame / rate : 1e9;
    out.addAll(segs[k].plan.accepted.where((t) => t >= from && t < to));
  }
  return out;
}

void main() {
  final song = parseMidi(
    builtInTunes.firstWhere((t) => t.id == 'chords').bytes,
  );
  final duet = builtInProfiles.firstWhere(
    (p) => p.name == 'KB0032 DRSSTC duet',
  );

  ({EventPass pass, SafetySettings safety, PulseRenderer renderer}) setup(
    Profile p, {
    OutputPolarity polarity = OutputPolarity.normal,
  }) => (
    pass: EventPass.run(song, p, rate),
    safety: p.effectiveSafety().settings,
    renderer: PulseRenderer(p.shape, rate, polarity: polarity),
  );

  test('random live switches: whole pulses only, one trigger per pulse, '
      'limits hold across every switch', () {
    final r = Random(7);
    final variants = <Profile>[
      duet,
      duet.copyWith(music: duet.music.copyWith(transpose: 7)),
      duet.copyWith(music: duet.music.copyWith(polyphony: 1)),
      duet.copyWith(music: duet.music.copyWith(tempo: 1.5)),
      duet.copyWith(safety: const SafetySettings(maxBps: 900, minGap: 0.0005)),
      duet.copyWith(
        shape: PulseShape(width: 250e-6, lobeRatio: 0.5),
        safety: const SafetySettings(minGap: 0.0009),
      ),
    ];
    for (var run = 0; run < 12; run++) {
      var cur = variants[r.nextInt(variants.length)];
      var s = setup(cur);
      final tl = PlaybackTimeline(
        RenderPlan.from(s.pass, s.safety),
        s.renderer,
      );
      var frame = 0;
      final switches = <int>[];
      for (var k = 0; k < 6; k++) {
        frame += rate ~/ 4 + r.nextInt(rate);
        if (frame >= tl.totalFrames - rate) break;
        final next = variants[r.nextInt(variants.length)];
        final at = tl.switchPoint(frame);
        final t = at / rate;
        final songOld = tl.songTimeAt(t);
        final ns = setup(next);
        final songNew = songOld * cur.music.tempo / next.music.tempo;
        tl.add(
          at,
          RenderPlan.continued(
            tl.current,
            ns.pass,
            ns.safety,
            at: t,
            songAt: songNew,
          ),
          ns.renderer,
        );
        switches.add(at);
        cur = next;
        s = ns;
      }

      final out = renderAll(tl);
      final pulses = usedPulses(tl);
      // One comparator trigger per pulse: nothing cut, doubled or missing.
      for (final pct in [10.0, 30.0, 50.0]) {
        final trig = comparatorTriggers(out, upper: 0.8 * pct / 100, lower: 0);
        expect(trig.length, pulses.length, reason: 'run $run, T $pct %');
      }
      // DC-free overall: every pulse rendered whole.
      final sum = out.fold<double>(0, (a, b) => a + b);
      expect(sum.abs(), lessThan(1e-4 * pulses.length + 1e-6));
      // Gap and no overlap across the switches: each new pulse respects the
      // gap of the segment it belongs to, counted from the previous pulse.
      for (var i = 1; i < pulses.length; i++) {
        expect(pulses[i] - pulses[i - 1], greaterThanOrEqualTo(0.0005 - 1e-12));
      }
      // Rate across switches: ≤ max rate · t + max bucket + 1 in any window.
      var minA = double.infinity;
      for (var k = 0; k < pulses.length; k++) {
        final v = k - 900 * pulses[k];
        if (v < minA) minA = v;
        expect(v - minA, lessThanOrEqualTo(18 + 1));
      }
    }
  });

  test('switch point waits for a pulse that is still sounding', () {
    final s = setup(duet);
    final plan = RenderPlan.from(s.pass, s.safety);
    final tl = PlaybackTimeline(plan, s.renderer);
    final first = plan.accepted.first;
    final inside = (first * rate).floor() + 3; // 3 samples into the pulse
    final at = tl.switchPoint(inside);
    expect(at / rate, greaterThanOrEqualTo(first + duet.shape.length - 1e-9));
    expect(at, lessThanOrEqualTo(((first + duet.shape.length) * rate).ceil()));
    // Between pulses: the frame itself.
    final quiet = (first * rate).floor() - 10;
    expect(tl.switchPoint(quiet), quiet);
  });

  test('no silence at a switch: playback continues at once', () {
    final a = setup(duet);
    final tl = PlaybackTimeline(RenderPlan.from(a.pass, a.safety), a.renderer);
    final at = tl.switchPoint(rate * 2);
    final t = at / rate;
    final b = setup(duet.copyWith(music: duet.music.copyWith(transpose: 12)));
    final plan = RenderPlan.continued(
      tl.current,
      b.pass,
      b.safety,
      at: t,
      songAt: tl.songTimeAt(t),
    );
    tl.add(at, plan, b.renderer);
    // The first new pulse comes within a few ms, not after 0.5 s.
    expect(plan.accepted.first - t, lessThan(0.01));
    // Song position continues.
    expect(
      tl.songTimeAt(t + 0.1),
      closeTo(tl.segments.first.plan.songTimeAt(t) + 0.1, 1e-9),
    );
  });

  test('polarity can change live: each segment keeps its own polarity', () {
    final a = setup(duet);
    final tl = PlaybackTimeline(RenderPlan.from(a.pass, a.safety), a.renderer);
    final at = tl.switchPoint(rate * 2);
    final b = setup(duet, polarity: OutputPolarity.inverted);
    tl.add(
      at,
      RenderPlan.continued(
        tl.current,
        b.pass,
        b.safety,
        at: at / rate,
        songAt: tl.songTimeAt(at / rate),
      ),
      b.renderer,
    );
    final out = renderAll(tl);
    final before = out.sublist(0, at).firstWhere((v) => v != 0);
    final after = out.sublist(at).firstWhere((v) => v != 0);
    expect(before, greaterThan(0));
    expect(after, lessThan(0));
  });

  test('stats over segments add up and the BPS meter spans the switch', () {
    final a = setup(duet);
    final tl = PlaybackTimeline(RenderPlan.from(a.pass, a.safety), a.renderer);
    final at = tl.switchPoint(rate * 3);
    final t = at / rate;
    final b = setup(duet.copyWith(music: duet.music.copyWith(polyphony: 1)));
    tl.add(
      at,
      RenderPlan.continued(
        tl.current,
        b.pass,
        b.safety,
        at: t,
        songAt: tl.songTimeAt(t),
      ),
      b.renderer,
    );
    final end = tl.totalFrames / rate;
    final s = tl.statsAt(end);
    expect(s.sent, usedPulses(tl).length);
    final mid = tl.statsAt(t + 0.5);
    final manual = usedPulses(tl).where((x) => x > t - 0.5 && x <= t + 0.5);
    expect(mid.bps, manual.length);
    expect(
      tl.statsAt(t - 1e-6).sent,
      tl.segments.first.plan.statsAt(t - 1e-6).sent,
    );
  });

  test('played segments are freed (slider drags) and the counters stay '
      'the same (review H4)', () {
    final a = setup(duet);
    final tl = PlaybackTimeline(RenderPlan.from(a.pass, a.safety), a.renderer);
    final ref = PlaybackTimeline(RenderPlan.from(a.pass, a.safety), a.renderer);
    // A change every 0.1 s for 3 s, like a slider drag.
    for (var k = 1; k <= 30; k++) {
      for (final t in [tl, ref]) {
        final at = t.switchPoint(rate * k ~/ 10);
        final sec = at / rate;
        final b = setup(
          duet.copyWith(music: duet.music.copyWith(transpose: k % 5)),
        );
        t.add(
          at,
          RenderPlan.continued(
            t.current,
            b.pass,
            b.safety,
            at: sec,
            songAt: t.songTimeAt(sec),
          ),
          b.renderer,
        );
      }
    }
    final played = rate * 5;
    tl.prune(played);
    expect(tl.segments.length, lessThan(ref.segments.length));
    expect(tl.segments.length, 1); // all changes ended > 1 s before 5 s
    for (final t in [5.0, 5.5, tl.totalFrames / rate]) {
      final x = tl.statsAt(t), y = ref.statsAt(t);
      expect(x.sent, y.sent);
      expect(x.droppedGap, y.droppedGap);
      expect(x.droppedLimit, y.droppedLimit);
      expect(x.bps, y.bps);
    }
    expect(tl.soundStart, ref.soundStart);
    // Output from the played position on is unchanged.
    expect(tl.chunk(played, 4800), ref.chunk(played, 4800));
  });

  test('a switch carries the engine state: no fresh bucket, gap counted '
      'from the last pulse before the switch', () {
    final a = setup(duet);
    final plan = RenderPlan.from(a.pass, a.safety);
    final tl = PlaybackTimeline(plan, a.renderer);
    // Switch right after the 50th pulse ends.
    final p50 = plan.accepted[50];
    final at = tl.switchPoint((p50 * rate).floor() + 1);
    final t = at / rate;
    final b = setup(duet.copyWith(music: duet.music.copyWith(transpose: 5)));
    final next = RenderPlan.continued(
      tl.current,
      b.pass,
      b.safety,
      at: t,
      songAt: tl.songTimeAt(t),
    );
    expect(next.initialState.lastAccepted, p50);
    final before = plan.engineStateAt(t);
    expect(next.initialState.tokens, lessThanOrEqualTo(b.safety.bucketSize));
    // Tokens = old level refilled up to t, never a fresh full bucket unless
    // the old one had refilled to full anyway.
    final refill = before.tokens + (t - before.lastTime) * a.safety.maxBps;
    expect(
      next.initialState.tokens,
      closeTo(min(refill, a.safety.bucketSize), 1e-9),
    );
    expect(
      next.accepted.first - p50,
      greaterThanOrEqualTo(b.safety.minGap - 1e-12),
    );
  });
}

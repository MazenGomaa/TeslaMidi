import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:tesla_midi/core/safety/safety_engine.dart';
import 'package:tesla_midi/core/safety/safety_settings.dart';
import 'package:tesla_midi/core/synth/pulse_event.dart';

PulseEvent ev(double t) =>
    PulseEvent(time: t, note: 60, channel: 0, velocity: 100, width: 150e-6);

double between(Random r, double lo, double hi) =>
    lo + r.nextDouble() * (hi - lo);

/// Random valid settings inside the hard ranges.
SafetySettings randomSettings(Random r, {bool withOnTime = false}) {
  final s = SafetySettings(
    maxBps: between(r, SafetySettings.minMaxBps, SafetySettings.maxMaxBps),
    allowance: between(
      r,
      SafetySettings.minAllowance,
      SafetySettings.maxAllowance,
    ),
    minGap: between(r, SafetySettings.minMinGap, SafetySettings.maxMinGap / 4),
    maxDuty: between(r, SafetySettings.minMaxDuty, SafetySettings.maxMaxDuty),
    onTime: withOnTime ? between(r, 20e-6, 250e-6) : null,
  );
  return s;
}

/// Random time-sorted stream: phases of different density, with clusters
/// and exact duplicates, so every rule gets exercised.
List<PulseEvent> randomStream(Random r, int n) {
  final out = <PulseEvent>[];
  var t = r.nextDouble();
  while (out.length < n) {
    final mode = r.nextInt(4);
    final count = 1 + r.nextInt(200);
    final rate = switch (mode) {
      0 => between(r, 5, 200), // sparse
      1 => between(r, 200, 2000), // musical
      2 => between(r, 2000, 20000), // very dense
      _ => 0.0, // duplicates / same instant
    };
    for (var i = 0; i < count && out.length < n; i++) {
      if (rate > 0) t += r.nextDouble() * 2 / rate;
      out.add(ev(t));
    }
    if (r.nextInt(5) == 0) t += between(r, 0, 0.3); // silence
  }
  return out;
}

void main() {
  group('defaults and ranges (safety-engine.md §1)', () {
    test('defaults', () {
      const s = SafetySettings();
      expect(s.maxBps, 400);
      expect(s.allowance, 0.020);
      expect(s.minGap, 0.0006);
      expect(s.maxDuty, 0.05);
      expect(s.onTime, isNull);
      expect(s.bucketSize, closeTo(8, 1e-12));
      expect(s.peakRate, closeTo(1666.67, 0.01));
    });

    test('on-time is clamped to 10–300 µs with a note (Q-S3)', () {
      ClampResult c(double t) => SafetySettings.clamped(
        maxBps: 400,
        allowance: 0.02,
        minGap: 0.0006,
        onTime: t,
      );
      expect(c(5e-6).settings.onTime, SafetySettings.minOnTime);
      expect(c(5e-6).notes.single, contains('On-time'));
      expect(c(500e-6).settings.onTime, SafetySettings.maxOnTime);
      expect(c(124e-6).settings.onTime, 124e-6);
      expect(c(124e-6).notes, isEmpty);
      expect(SafetySettings.minOnTime, 10e-6);
      expect(SafetySettings.maxOnTime, 300e-6);
    });

    test('a zero, negative or NaN on-time is "not set", never a duty limit '
        'that adds tokens (review M2)', () {
      for (final bad in [0.0, -100e-6, double.nan, double.infinity]) {
        final r = SafetySettings.clamped(
          maxBps: 400,
          allowance: 0.02,
          minGap: 0.0006,
          onTime: bad,
        );
        expect(r.settings.onTime, isNull, reason: '$bad');
        expect(r.notes, isNotEmpty, reason: '$bad');
      }
      final ok = SafetySettings.clamped(
        maxBps: 400,
        allowance: 0.02,
        minGap: 0.0006,
        onTime: 124e-6,
      );
      expect(ok.settings.onTime, 124e-6);
      expect(ok.notes, isEmpty);
    });

    test('values outside hard ranges are clamped and reported', () {
      final r = SafetySettings.clamped(
        maxBps: 5000,
        allowance: 0.001,
        minGap: 0.0001,
        maxDuty: 0.5,
      );
      expect(r.settings.maxBps, 2000);
      expect(r.settings.allowance, 0.005);
      expect(r.settings.minGap, 0.0003);
      expect(r.settings.maxDuty, 0.10);
      expect(r.notes, hasLength(4));
      expect(r.notes.first, contains('Max BPS'));

      final low = SafetySettings.clamped(maxBps: 1, allowance: 1, minGap: 1);
      expect(low.settings.maxBps, 10);
      expect(low.settings.allowance, 0.1);
      expect(low.settings.minGap, 0.02);

      final ok = SafetySettings.clamped(
        maxBps: 400,
        allowance: 0.02,
        minGap: 0.0006,
      );
      expect(ok.changed, isFalse);

      final nan = SafetySettings.clamped(
        maxBps: double.nan,
        allowance: 0.02,
        minGap: 0.0006,
      );
      expect(nan.settings.maxBps, 10);
      expect(nan.changed, isTrue);
    });

    test('minimum gap is raised to pulse length + settle margin', () {
      const s = SafetySettings(minGap: 0.0003);
      final r = s.withGapForPulse(450e-6);
      expect(r.settings.minGap, closeTo(500e-6, 1e-15));
      expect(r.notes.single, contains('raised'));
      // Default gap already covers the default pulse.
      expect(const SafetySettings().withGapForPulse(450e-6).changed, isFalse);
    });

    test('effective limit with on-time (dev example: 180 µs at 5 % ≈ 277)', () {
      const s = SafetySettings(onTime: 180e-6);
      expect(s.effectiveMaxBps, closeTo(277.8, 0.1));
      expect(const SafetySettings().effectiveMaxBps, 400);
    });
  });

  group('rules', () {
    test('token bucket: 8 back-to-back at peak rate, then refill rate', () {
      const s = SafetySettings();
      // A 2000/s stream for 1 s, gap rule 0.6 ms passes every second event at most.
      final events = [for (var i = 0; i < 2000; i++) ev(1 + i / 2000)];
      final r = runSafety(events, s);
      // Over 1 s: ≤ 400 + 8 (+1).
      expect(r.accepted.length, lessThanOrEqualTo(409));
      expect(r.accepted.length, greaterThan(395));
      expect(r.counters.droppedGap, greaterThan(0));
      expect(r.counters.droppedLimit, greaterThan(0));
      expect(r.counters.offered, 2000);
    });

    test('a 300 Hz note under the 400 BPS limit passes untouched', () {
      final events = [for (var i = 0; i < 300; i++) ev(i / 300)];
      final r = runSafety(events, const SafetySettings());
      expect(r.accepted, hasLength(300));
      expect(r.dropped, isEmpty);
    });

    test('pulse closer than minimum gap to the last accepted is dropped', () {
      // Not testing the exact boundary: 1.0006 - 1.0 rounds to just under
      // 0.6 ms in doubles and is dropped, which errs on the safe side.
      final r = runSafety([
        ev(1.0),
        ev(1.0005),
        ev(1.00061),
        ev(1.0011),
      ], const SafetySettings());
      expect(r.accepted.map((e) => e.time), [1.0, 1.00061]);
      expect(r.dropped.map((d) => d.verdict), [
        Verdict.droppedGap,
        Verdict.droppedGap,
      ]);
    });

    test(
      'gap is measured to the last accepted pulse, not the last offered',
      () {
        // 1.0 accepted, 1.0004 dropped (gap), 1.0007 is 0.7 ms after 1.0: accepted.
        final r = runSafety([
          ev(1.0),
          ev(1.0004),
          ev(1.0007),
        ], const SafetySettings());
        expect(r.accepted.map((e) => e.time), [1.0, 1.0007]);
      },
    );

    test('pulses before time order are rejected loudly', () {
      final e = SafetyEngine(const SafetySettings())..offer(2);
      expect(() => e.offer(1), throwsArgumentError);
    });

    test('bucket is at least one pulse (Q-S2): low limits still play, '
        'at their average rate', () {
      const s = SafetySettings(maxBps: 10, allowance: 0.005); // 0.05 → 1
      expect(s.bucketSize, 1);
      // 5 pulses/s: below the limit, all pass.
      final slow = runSafety([for (var i = 0; i < 100; i++) ev(i * 0.2)], s);
      expect(slow.accepted, hasLength(100));
      // 1000 pulses/s for 10 s: limited to ≈ 10/s (+ the one-pulse bucket).
      // (Input every 1 ms, so waiting for the next event costs ≤ 1 ms.)
      final fast = runSafety([
        for (var i = 0; i < 10000; i++) ev(i * 0.001),
      ], s);
      expect(fast.accepted.length, inInclusiveRange(98, 101));
      // Default stays 8 (no change for normal settings).
      expect(const SafetySettings().bucketSize, closeTo(8, 1e-12));
    });

    test('duty bucket holds at least one on-time (Q-S2)', () {
      // 0.5 % × 5 ms = 25 µs < 180 µs on-time → 180 µs.
      const s = SafetySettings(
        maxDuty: 0.005,
        allowance: 0.005,
        onTime: 180e-6,
      );
      expect(s.dutyBucketSize, 180e-6);
      // 0.5 % at 180 µs → 27.8 bursts/s on average.
      final r = runSafety([for (var i = 0; i < 10000; i++) ev(i * 0.001)], s);
      expect(r.accepted.length / 10, closeTo(27.8, 1));
    });

    test('duty bucket limits on-time when on-time is set', () {
      // 180 µs at 5 % → 277.8 BPS average, stricter than 400.
      const s = SafetySettings(onTime: 180e-6);
      final events = [
        for (var i = 0; i < 4000; i++) ev(1 + i / 1000),
      ]; // 1 kHz, 4 s
      final r = runSafety(events, s);
      final perSecond = r.accepted.length / 4;
      expect(perSecond, closeTo(277.8, 3));
      expect(r.counters.droppedLimit, greaterThan(0));
    });
  });

  group('invariants (safety-engine.md §6), property tests', () {
    const cases = 60;

    test('1: accepted in any window ≤ MaxBPS × t + bucket (+1)', () {
      // For pulses i..j: (j − i + 1) ≤ MaxBPS·(t_j − t_i) + bucket + 1
      // ⟺ a_j − a_i ≤ bucket, with a_k = k − MaxBPS·t_k. Checked over every
      // pair in O(n) with a running minimum.
      final r = Random(42);
      for (var c = 0; c < cases; c++) {
        final s = randomSettings(r);
        final acc = runSafety(randomStream(r, 3000), s).accepted;
        var minA = double.infinity;
        for (var k = 0; k < acc.length; k++) {
          final a = k - s.maxBps * acc[k].time;
          if (a < minA) minA = a;
          final excess = a - minA;
          if (excess > s.bucketSize + 1e-9) {
            fail('case $c $s: window ending at pulse $k exceeds by $excess');
          }
        }
      }
    });

    test('2: no two accepted pulses closer than the minimum gap', () {
      final r = Random(7);
      for (var c = 0; c < cases; c++) {
        final s = randomSettings(r, withOnTime: c.isOdd);
        final acc = runSafety(randomStream(r, 3000), s).accepted;
        for (var i = 1; i < acc.length; i++) {
          expect(
            acc[i].time - acc[i - 1].time,
            greaterThanOrEqualTo(s.minGap),
            reason: 'case $c',
          );
        }
      }
    });

    test('3: with on-time, on-time over any window ≥ allowance ≤ '
        'Max duty × window + duty bucket (+ one on-time)', () {
      // NOTE open item Q-S1: safety-engine.md §6.3 omits the duty-bucket
      // term. A token bucket of size Max duty × allowance can exceed
      // Max duty × window by up to that size, so this tests the bound the
      // specified bucket actually guarantees.
      // Windows of length ≥ allowance containing pulses i..j:
      //  span ≥ allowance: (j−i+1)·on ≤ D·span + cap + on
      //    ⟺ b_j − b_i ≤ cap, b_k = k·on − D·t_k (running minimum).
      //  span < allowance (window = allowance): (j−i+1)·on ≤ D·allowance +
      //    cap + on, checked with a sliding window.
      final r = Random(99);
      for (var c = 0; c < cases; c++) {
        final s = randomSettings(r, withOnTime: true);
        final on = s.onTime!;
        final cap = s.dutyBucketSize;
        final acc = runSafety(randomStream(r, 3000), s).accepted;
        var minB = double.infinity;
        var lo = 0;
        for (var k = 0; k < acc.length; k++) {
          final b = k * on - s.maxDuty * acc[k].time;
          if (b < minB) minB = b;
          if (b - minB > cap + 1e-12) {
            fail(
              'case $c $s: duty bound exceeded at pulse $k by ${b - minB - cap}',
            );
          }
          while (acc[k].time - acc[lo].time >= s.allowance) {
            lo++;
          }
          final total = (k - lo + 1) * on;
          if (total > s.maxDuty * s.allowance + cap + on + 1e-12) {
            fail('case $c $s: $total s on-time within one allowance');
          }
        }
      }
    });

    test(
      '4: accepted pulse times are the input times (dropped, never shifted)',
      () {
        final r = Random(3);
        for (var c = 0; c < cases; c++) {
          final s = randomSettings(r, withOnTime: c.isEven);
          final input = randomStream(r, 2000);
          final res = runSafety(input, s);
          final inputSet = Set<PulseEvent>.identity()..addAll(input);
          for (final a in res.accepted) {
            expect(inputSet.contains(a), isTrue);
          }
          // accepted ∪ dropped == input, in order.
          final merged = [...res.accepted, ...res.dropped.map((d) => d.event)]
            ..sort((a, b) => a.time.compareTo(b.time));
          expect(
            merged.map((e) => e.time).toList(),
            input.map((e) => e.time).toList(),
          );
          expect(res.counters.offered, input.length);
        }
      },
    );

    test('5: deterministic', () {
      final r = Random(11);
      for (var c = 0; c < 20; c++) {
        final s = randomSettings(r, withOnTime: c.isOdd);
        final input = randomStream(r, 2000);
        final a = runSafety(input, s);
        final b = runSafety(input, s);
        expect(
          b.accepted.map((e) => e.time).toList(),
          a.accepted.map((e) => e.time).toList(),
        );
        expect(
          b.dropped.map((d) => d.verdict).toList(),
          a.dropped.map((d) => d.verdict).toList(),
        );
      }
    });
  });
}

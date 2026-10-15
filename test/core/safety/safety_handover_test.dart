import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:tesla_midi/core/safety/safety_engine.dart';
import 'package:tesla_midi/core/safety/safety_settings.dart';

import 'safety_engine_test.dart' show randomSettings, randomStream;

/// Live settings change: one engine runs with settings A, hands over at a
/// random time to an engine with settings B. The combined output must keep
/// the limits as if one engine had run: no reset, no burst after a change.
void main() {
  test('handover keeps gap and rate bounds across random changes', () {
    final r = Random(2026);
    for (var c = 0; c < 200; c++) {
      final a = randomSettings(r, withOnTime: r.nextBool());
      final b = randomSettings(r, withOnTime: r.nextBool());
      final stream = randomStream(r, 2500).map((e) => e.time).toList();
      final switchAt =
          stream.first + r.nextDouble() * (stream.last - stream.first);

      final ea = SafetyEngine(a);
      final acc = <double>[];
      var i = 0;
      for (; i < stream.length && stream[i] < switchAt; i++) {
        if (ea.offer(stream[i]) == Verdict.accepted) acc.add(stream[i]);
      }
      final split = acc.length;
      final eb = SafetyEngine.restore(b, ea.handover(b, switchAt));
      for (; i < stream.length; i++) {
        if (eb.offer(stream[i]) == Verdict.accepted) acc.add(stream[i]);
      }

      // Minimum gap: A's before, B's for every pair from the switch on,
      // including the pair that crosses it.
      for (var k = 1; k < acc.length; k++) {
        final gap = acc[k] - acc[k - 1];
        final need = k < split ? a.minGap : b.minGap;
        expect(gap, greaterThanOrEqualTo(need), reason: 'case $c pulse $k');
      }

      // Rate: any window holds at most maxRate·t + maxBucket + 1 pulses, with
      // the larger of the two settings (a change never adds a fresh bucket).
      final rate = max(a.maxBps, b.maxBps);
      final bucket = max(a.bucketSize, b.bucketSize);
      var minA = double.infinity;
      for (var k = 0; k < acc.length; k++) {
        final v = k - rate * acc[k];
        if (v < minA) minA = v;
        expect(v - minA, lessThanOrEqualTo(bucket + 1e-9), reason: 'case $c');
      }
    }
  });

  test('no fresh bucket after a change: a burst is not possible', () {
    // Bucket emptied by a dense stream under A, then switch to B (same
    // limits): pulses right after the switch are still limited.
    const s = SafetySettings(); // 400 BPS, 8 pulses
    final ea = SafetyEngine(s);
    for (var k = 0; k < 40; k++) {
      ea.offer(k * 0.0006); // 1667/s for 24 ms: bucket drained
    }
    final eb = SafetyEngine.restore(s, ea.handover(s, 0.024));
    var passed = 0;
    for (var k = 0; k < 10; k++) {
      if (eb.offer(0.024 + k * 0.00061) == Verdict.accepted) passed++;
    }
    expect(passed, lessThanOrEqualTo(2)); // a fresh engine would pass 8+
    final fresh = SafetyEngine(s);
    var freshPassed = 0;
    for (var k = 0; k < 10; k++) {
      if (fresh.offer(0.024 + k * 0.00061) == Verdict.accepted) freshPassed++;
    }
    expect(freshPassed, greaterThanOrEqualTo(8));
  });

  test('turning the duty limit on starts it empty (conservative)', () {
    const a = SafetySettings();
    const b = SafetySettings(onTime: 124e-6);
    final ea = SafetyEngine(a)..offer(0);
    final st = ea.handover(b, 1.0);
    expect(st.dutyTokens, 0);
    final eb = SafetyEngine.restore(b, st);
    expect(eb.offer(1.0), Verdict.droppedLimit);
    // 124 µs at 5 % refills in 2.48 ms.
    expect(eb.offer(1.003), Verdict.accepted);
  });
}

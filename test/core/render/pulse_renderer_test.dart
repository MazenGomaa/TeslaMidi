import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tesla_midi/core/render/pulse_renderer.dart';
import 'package:tesla_midi/core/render/pulse_shape.dart';
import 'package:tesla_midi/core/safety/safety_settings.dart';
import 'package:tesla_midi/core/synth/note_mapper.dart';

import '../../support/signal_models.dart';

const rates = [44100, 48000];

/// A spread of shapes across the developer ranges, plus the default.
List<PulseShape> shapes() => [
  PulseShape(),
  PulseShape(width: 100e-6, lobeRatio: 1.0, ramp: 50e-6),
  PulseShape(width: 100e-6, lobeRatio: 1.0, ramp: 300e-6), // H < 0 → R = 2W/k
  PulseShape(width: 1000e-6, lobeRatio: 0.3, ramp: 300e-6),
  PulseShape(width: 250e-6, lobeRatio: 0.45, ramp: 120e-6, amplitude: 1.0),
  PulseShape(amplitude: 0.05),
];

/// Random edge times with spacing ≥ P + S (what the safety engine allows).
List<double> randomTrain(
  Random r,
  PulseShape s,
  int n, {
  double maxGap = 0.02,
}) {
  final minGap = s.length + SafetySettings.settleMargin;
  final out = <double>[];
  var t = 0.5 + r.nextDouble() * 0.01;
  for (var i = 0; i < n; i++) {
    out.add(t);
    t += minGap + r.nextDouble() * (r.nextBool() ? 0.002 : maxGap);
  }
  return out;
}

Float32List renderAll(PulseRenderer pr, List<double> times) {
  final len = ((times.last + 0.01) * pr.sampleRate).ceil();
  return pr.render(times, 0, len);
}

void main() {
  group('shape (signal-design.md §3)', () {
    test('defaults: H = 200 µs, P = 450 µs, zero DC', () {
      final s = PulseShape();
      expect(s.amplitude, 0.8);
      expect(s.width, 150e-6);
      expect(s.lobe, closeTo(0.48, 1e-12));
      expect(s.hold, closeTo(200e-6, 1e-12));
      expect(s.ramp, 100e-6);
      expect(s.length, closeTo(450e-6, 1e-12));
      expect(s.integral(1, 1), closeTo(0, 1e-15));
    });

    test('negative H → H = 0 and R = 2W/k', () {
      final s = PulseShape(width: 100e-6, lobeRatio: 1.0, ramp: 300e-6);
      expect(s.hold, 0);
      expect(s.ramp, closeTo(200e-6, 1e-15));
      expect(s.integral(1, 1), closeTo(0, 1e-15));
    });

    test('values are clamped to their ranges', () {
      final s = PulseShape(amplitude: 2, width: 1e-6, lobeRatio: 0.1, ramp: 1);
      expect(s.amplitude, 1.0);
      expect(s.width, 100e-6);
      expect(s.lobeRatio, 0.3);
      expect(s.ramp, 300e-6);
    });
  });

  group('rendered pulses', () {
    test('zero sum per pulse, incl. the fractional first sample', () {
      final r = Random(5);
      for (final rate in rates) {
        for (final s in shapes()) {
          final pr = PulseRenderer(s, rate);
          for (var i = 0; i < 300; i++) {
            final edge = 1000 + r.nextDouble();
            final (first, v) = pr.pulseSamples(edge);
            // Sum of the float32 samples as output.
            final sum = v.fold<double>(0, (a, b) => a + b);
            expect(sum.abs(), lessThan(1e-7), reason: '$s at $rate');
            // First sample: A × fraction of that sample after the edge.
            expect(first, edge.floor());
            expect(v[0], closeTo(s.amplitude * (first + 1 - edge), 1e-7));
            // Then full +A until the positive width ends.
            expect(v[1], closeTo(s.amplitude, 1e-7));
          }
        }
      }
    });

    test('exact zero between pulses and in silence', () {
      final r = Random(8);
      for (final rate in rates) {
        for (final s in shapes()) {
          final pr = PulseRenderer(s, rate);
          final times = randomTrain(r, s, 200);
          final out = renderAll(pr, times);
          final inside = List<bool>.filled(out.length, false);
          for (final t in times) {
            final (first, v) = pr.pulseSamples(t * rate);
            for (var i = 0; i < v.length; i++) {
              inside[first + i] = true;
            }
          }
          for (var n = 0; n < out.length; n++) {
            if (!inside[n]) {
              expect(out[n], 0.0, reason: 'sample $n not exact zero');
            }
          }
          // Before the first pulse: 0.5 s of exact zero.
          expect(
            out.sublist(0, (0.5 * rate).floor()).every((v) => v == 0),
            isTrue,
          );
        }
      }
    });

    test('pulses never overlap; too-close pulses are refused', () {
      final s = PulseShape();
      final pr = PulseRenderer(s, 48000);
      // Exactly P + S apart: allowed, footprints are disjoint.
      final ok = [1.0, 1.0 + s.length + SafetySettings.settleMargin];
      final (f0, v0) = pr.pulseSamples(ok[0] * 48000);
      final (f1, _) = pr.pulseSamples(ok[1] * 48000);
      expect(f0 + v0.length, lessThanOrEqualTo(f1));
      expect(() => pr.render(ok, 47000, 2000), returnsNormally);
      // Closer than P + S: renderer refuses instead of summing.
      expect(() => pr.render([1.0, 1.0004], 47000, 2000), throwsStateError);
    });

    test('rendering in blocks equals rendering at once (chunk boundaries)', () {
      final r = Random(13);
      for (final rate in rates) {
        final s = PulseShape();
        final pr = PulseRenderer(s, rate);
        final times = randomTrain(r, s, 300, maxGap: 0.004);
        final whole = renderAll(pr, times);
        var pos = 0;
        while (pos < whole.length) {
          final len = min(1 + r.nextInt(97), whole.length - pos);
          final block = pr.render(times, pos, len);
          for (var i = 0; i < len; i++) {
            expect(block[i], whole[pos + i]);
          }
          pos += len;
        }
      }
    });

    test('inverted polarity: exact negation of every pulse sample, '
        'silence stays +0.0', () {
      final r = Random(77);
      for (final rate in rates) {
        final s = PulseShape();
        final times = randomTrain(r, s, 100);
        final len = ((times.last + 0.01) * rate).ceil();
        final normal = PulseRenderer(s, rate).render(times, 0, len);
        final inv = PulseRenderer(
          s,
          rate,
          polarity: OutputPolarity.inverted,
        ).render(times, 0, len);
        final bytes = ByteData.sublistView(inv);
        for (var i = 0; i < len; i++) {
          if (normal[i] == 0) {
            // +0.0 exactly (bit pattern 0), never −0.0.
            expect(bytes.getUint32(i * 4, Endian.little), 0);
          } else {
            expect(inv[i], -normal[i]);
          }
        }
        // First sample of each pulse now goes down.
        final first = inv.firstWhere((v) => v != 0);
        expect(first, lessThan(0));
      }
    });

    test('inverted polarity through an inverting receiver = normal pulse '
        'at the coil: one trigger per pulse at the event time', () {
      final r = Random(78);
      final rate = 48000;
      final s = PulseShape();
      final pr = PulseRenderer(s, rate, polarity: OutputPolarity.inverted);
      final times = randomTrain(r, s, 60, maxGap: 0.003);
      final atCoil = filter(
        renderAll(pr, times).map((v) => -v).toList(), // receiver inverts
        firLowPass(sampleRate: rate),
      );
      for (var pct = 10.0; pct <= 50.0001; pct += 2.5) {
        final trig = comparatorTriggers(
          atCoil,
          upper: s.amplitude * pct / 100,
          lower: 0,
        );
        expect(trig.length, times.length, reason: 'T = $pct %');
        for (var i = 0; i < times.length; i++) {
          expect((trig[i] - times[i] * rate).abs(), lessThan(3));
        }
      }
    });

    test('mono: both stereo channels identical', () {
      final pr = PulseRenderer(PulseShape(), 48000);
      final mono = renderAll(pr, [0.5, 0.501, 0.5031234]);
      final st = monoToStereo(mono);
      expect(st.length, mono.length * 2);
      for (var i = 0; i < mono.length; i++) {
        expect(st[2 * i], mono[i]);
        expect(st[2 * i + 1], mono[i]);
      }
    });
  });

  group('comparator simulation (testing.md §1)', () {
    // H = T: lower trip point at bias (UNVERIFIED, hardware.md §A).
    void expectOneTriggerPerPulse(
      List<double> signal,
      int pulses,
      double amplitude,
      double fromPct,
      String what,
    ) {
      for (var pct = fromPct; pct <= 50.0001; pct += 2.5) {
        final t = amplitude * pct / 100;
        final trig = comparatorTriggers(signal, upper: t, lower: t - t);
        expect(trig.length, pulses, reason: '$what, T = $pct %');
      }
    }

    test('raw output: one trigger per pulse for T 5–50 %', () {
      final r = Random(21);
      for (final rate in rates) {
        for (final s in shapes()) {
          final pr = PulseRenderer(s, rate);
          final times = randomTrain(r, s, 150);
          final out = renderAll(pr, times);
          expectOneTriggerPerPulse(
            out,
            times.length,
            s.amplitude,
            5,
            '$s @ $rate',
          );
        }
      }
    });

    test('after a codec-like low-pass (linear-phase FIR, 16 kHz): '
        'one trigger per pulse for T 10–50 %', () {
      final r = Random(34);
      for (final rate in rates) {
        final h = firLowPass(sampleRate: rate);
        for (final s in shapes()) {
          final pr = PulseRenderer(s, rate);
          final times = randomTrain(r, s, 60, maxGap: 0.003);
          final y = filter(renderAll(pr, times), h);
          expectOneTriggerPerPulse(
            y,
            times.length,
            s.amplitude,
            10,
            '$s @ $rate',
          );
          // Triggers land at the pulses' rising edges.
          final trig = comparatorTriggers(
            y,
            upper: 0.3 * s.amplitude,
            lower: 0,
          );
          for (var i = 0; i < times.length; i++) {
            expect((trig[i] - times[i] * rate).abs(), lessThan(3));
          }
        }
      }
    });

    test('inverted output (inverting receiver, device test 1): one trigger '
        'per pulse, on the −A → +L step (W later), but with less margin', () {
      // Inverted, the pulse is −A for W, then +L, then a ramp down to zero.
      // The firing edge is −A → +L, so the threshold must stay below L = k·A.
      // After the codec-like filter, the pre-ringing of the first (now
      // downward) step bumps the signal ≈ 9–12 % of A above zero just
      // before the pulse, which double-fires low thresholds. Measured margins
      // (this model): normal polarity is clean from T = 10 % of A, inverted
      // only from T = 15 % of A. See STATUS.md → Open items (polarity).
      final r = Random(55);
      for (final rate in rates) {
        final h = firLowPass(sampleRate: rate);
        for (final s in shapes()) {
          final pr = PulseRenderer(s, rate);
          final times = randomTrain(r, s, 60, maxGap: 0.003);
          final raw = renderAll(pr, times).map((v) => -v).toList();
          final lp = filter(raw, h);
          final top = min(0.5 * s.amplitude, 0.9 * s.lobe);
          for (final (signal, from) in [(raw, 0.05), (lp, 0.15)]) {
            for (
              var t = from * s.amplitude;
              t <= top;
              t += 0.025 * s.amplitude
            ) {
              final trig = comparatorTriggers(signal, upper: t, lower: 0);
              expect(
                trig.length,
                times.length,
                reason: '$s @ $rate, T = ${t / s.amplitude}·A',
              );
              for (var i = 0; i < times.length; i++) {
                final edge = (times[i] + s.width) * rate;
                expect((trig[i] - edge).abs(), lessThan(3));
              }
            }
          }
          // And the limitation itself, so it is not forgotten: inverted +
          // codec ringing double-fires at T = 5 % of A.
          final low = comparatorTriggers(
            lp,
            upper: 0.05 * s.amplitude,
            lower: 0,
          );
          expect(low.length, greaterThan(times.length));
        }
      }
    });

    test('through the KB0032 interrupter input (R10/C10 low-pass, C9 '
        'high-pass, LM393 +50 mV with ≈ 50 mV hysteresis; Q-D2): one '
        'trigger per pulse in both polarities, with or without codec '
        'ringing, from 0.1 to 1.5 V peak', () {
      final r = Random(91);
      for (final rate in rates) {
        final fir = firLowPass(sampleRate: rate);
        for (final s in shapes()) {
          final pr = PulseRenderer(s, rate);
          final times = randomTrain(r, s, 40, maxGap: 0.004);
          final raw = renderAll(pr, times);
          for (final inverted in [false, true]) {
            // Every level for the default shape (all built-ins); custom
            // shapes from 0.4 V: a short lobe (W 100 µs, H 75 µs) inverted
            // at 0.1 V never reaches +50 mV through τ ≈ 77 µs; the widest
            // (W 1000 µs) misfires once at 1.5 V raw (found here, STATUS.md
            // → Q-D2).
            final peaks = s == PulseShape()
                ? [0.1, 0.2, 0.4, 0.8, 1.0, 1.5]
                : [0.4, 0.8, 1.0];
            for (final peak in peaks) {
              final v = [
                for (final x in raw) (inverted ? -x : x) / s.amplitude * peak,
              ];
              for (final (name, sig) in [
                ('raw', v),
                ('codec', filter(v, fir)),
              ]) {
                final at = interrupterInput(sig, rate);
                final trig = comparatorTriggers(at, upper: 0.05, lower: 0);
                final why = '$s @ $rate, inverted $inverted, $peak V, $name';
                expect(trig.length, times.length, reason: why);
                // Normal fires on the +A step at the event; inverted on the
                // −A → +L step W later. The input low-pass adds a delay that
                // grows at low volume (slower approach to +50 mV); it must be
                // the same for every pulse (no jitter: same pitch).
                final delays = [
                  for (var i = 0; i < times.length; i++)
                    trig[i] - (times[i] + (inverted ? s.width : 0)) * rate,
                ];
                final lo = delays.reduce(min), hi = delays.reduce(max);
                expect(hi - lo, lessThanOrEqualTo(2), reason: why);
                // The codec model's pre-ringing may fire it a sample early.
                expect(lo, greaterThanOrEqualTo(-2), reason: why);
                expect(hi / rate, lessThan(0.0005), reason: why);
              }
            }
          }
          // Below the threshold nothing fires (50 mV, measured first pulses
          // at 170 mVpp sine: issue-log.md).
          final quiet = [for (final x in raw) x / s.amplitude * 0.04];
          expect(
            comparatorTriggers(
              interrupterInput(quiet, rate),
              upper: 0.05,
              lower: 0,
            ),
            isEmpty,
          );
        }
      }
    });

    test('sanity: the low-pass really rings (≈ 9 % overshoot on a step)', () {
      final h = firLowPass(sampleRate: 48000);
      final step = [for (var i = 0; i < 400; i++) i < 200 ? 0.0 : 1.0];
      final y = filter(step, h);
      final peak = y.reduce(max);
      expect(peak, greaterThan(1.07));
      expect(peak, lessThan(1.12));
    });
  });

  group('fractional edge', () {
    test(
      'mean interval matches the note period within 1 µs over a long run',
      () {
        for (final rate in rates) {
          final pr = PulseRenderer(PulseShape(), rate);
          final f = noteFrequency(
            60,
          ); // 261.63 Hz: not a whole number of samples
          final times = [for (var k = 0; k < 2600; k++) 0.5 + k / f]; // ~10 s
          final out = renderAll(pr, times);
          // Edge from the first sample: n + 1 − v/A.
          final edges = <double>[];
          for (var n = 1; n < out.length; n++) {
            if (out[n - 1] == 0 && out[n] > 0) {
              edges.add(n + 1 - out[n] / pr.shape.amplitude);
            }
          }
          expect(edges.length, times.length);
          final mean = (edges.last - edges.first) / (edges.length - 1) / rate;
          expect((mean - 1 / f).abs(), lessThan(1e-6));
          for (var i = 0; i < edges.length; i++) {
            expect(edges[i] / rate, closeTo(times[i], 1e-6));
          }
        }
      },
    );

    test('each edge after the codec low-pass is within 2 µs of its event time '
        '(whole-sample placement would be off by up to 10 µs)', () {
      // Addition to testing.md (open item Q-D1): the mean-interval test above
      // also passes with whole-sample rounding, so check every edge.
      for (final rate in rates) {
        final pr = PulseRenderer(PulseShape(), rate);
        final f = noteFrequency(60);
        final times = [for (var k = 0; k < 600; k++) 0.5 + k / f];
        final y = filter(renderAll(pr, times), firLowPass(sampleRate: rate));
        final cross = risingCrossings(y, 0.5 * pr.shape.amplitude);
        expect(cross.length, times.length);
        final errors = [
          for (var i = 0; i < times.length; i++) cross[i] / rate - times[i],
        ];
        final bias = errors.reduce((a, b) => a + b) / errors.length;
        final worst = errors.map((e) => (e - bias).abs()).reduce(max);
        expect(worst, lessThan(2e-6), reason: 'rate $rate, worst $worst');
      }
    });
  });
}

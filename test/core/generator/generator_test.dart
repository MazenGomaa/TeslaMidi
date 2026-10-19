import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tesla_midi/core/generator/generator_settings.dart';
import 'package:tesla_midi/core/generator/generator_synth.dart';
import 'package:tesla_midi/core/generator/waveform.dart';
import 'package:tesla_midi/core/render/pulse_renderer.dart';
import 'package:tesla_midi/core/render/pulse_shape.dart';
import 'package:tesla_midi/core/safety/safety_engine.dart';
import 'package:tesla_midi/core/safety/safety_settings.dart';

const rate = 48000;
const chunk = 480;

/// Runs [g] for [seconds]; returns accepted pulse times and the output.
({List<double> accepted, Float32List out}) run(
  GeneratorSynth g,
  double seconds, {
  void Function(double t)? each,
}) {
  final accepted = <double>[];
  final frames = (seconds * rate).round();
  final out = Float32List(frames);
  var seen = g.counters.offered;
  for (var f = 0; f < frames; f += chunk) {
    each?.call(g.now);
    final c = g.renderMono(chunk);
    out.setRange(f, f + chunk > frames ? frames : f + chunk, c);
    // The log holds the decisions of this chunk (a chunk has < 200).
    final newCount = g.counters.offered - seen;
    final recent = g.log.toList();
    for (final e in recent.skip(recent.length - newCount)) {
      if (e.verdict == Verdict.accepted) accepted.add(e.time);
    }
    seen = g.counters.offered;
  }
  return (accepted: accepted, out: out);
}

void main() {
  group('pulse train', () {
    test('frequency is exact: 100 Hz gives 100 pulses per second', () {
      final g = GeneratorSynth(const GeneratorSettings(frequency: 100), rate);
      final r = run(g, 10.5);
      expect(r.accepted.length, 1000);
      expect(r.accepted.first, closeTo(0.5, 1e-12));
      for (var i = 1; i < r.accepted.length; i++) {
        expect(r.accepted[i] - r.accepted[i - 1], closeTo(0.01, 1e-9));
      }
    });

    test('first 0.5 s is exact zero', () {
      final g = GeneratorSynth(const GeneratorSettings(frequency: 300), rate);
      final r = run(g, 1);
      for (var i = 0; i < rate ~/ 2; i++) {
        expect(r.out[i], 0.0);
      }
      expect(r.out.any((v) => v != 0), isTrue);
    });

    test('a frequency change never doubles a pulse', () {
      final g = GeneratorSynth(const GeneratorSettings(frequency: 100), rate);
      var changed = 0;
      final r = run(
        g,
        3,
        each: (t) {
          // Change on every chunk between 1 s and 2 s.
          if (t > 1 && t < 2) {
            g.update(
              g.settings.copyWith(
                frequency: (changed++).isEven ? 100.0 : 200.0,
              ),
            );
          }
        },
      );
      for (var i = 1; i < r.accepted.length; i++) {
        expect(
          r.accepted[i] - r.accepted[i - 1],
          greaterThanOrEqualTo(1 / 200 - 1e-9),
        );
      }
    });

    test('tone off and silence() give exact zero', () {
      final g = GeneratorSynth(const GeneratorSettings(frequency: 200), rate);
      run(g, 1);
      g.silence();
      // One pulse length may still finish; after that only zeros.
      run(g, 0.01);
      final r = run(g, 1);
      expect(r.out.every((v) => v == 0), isTrue);
      expect(r.accepted, isEmpty);
    });

    test('shots: exactly N pulses at the tone period, tone off', () {
      final g = GeneratorSynth(
        const GeneratorSettings(frequency: 50, shots: 3),
        rate,
        toneOn: false,
      );
      run(g, 0.6);
      g.fire();
      final r = run(g, 1);
      expect(r.accepted.length, 3);
      expect(r.accepted[1] - r.accepted[0], closeTo(0.02, 1e-9));
    });
  });

  group('gate', () {
    test('time gate: pulses only inside the on windows', () {
      final g = GeneratorSynth(
        const GeneratorSettings(
          frequency: 300,
          gate: GateMode.time,
          gateOn: 0.05,
          gateOff: 0.45,
        ),
        rate,
      );
      final r = run(g, 2.5);
      for (final t in r.accepted) {
        final into = (t - 0.5) % 0.5;
        expect(into, lessThan(0.05 + 1e-9));
      }
      // Four windows (0.5, 1.0, 1.5, 2.0 s), 15 pulses each.
      expect(r.accepted.length, 60);
      expect(r.accepted.where((t) => (t - 1.0).abs() < 1e-9), hasLength(1));
    });

    test('count gate: N pulses, then the pause', () {
      final g = GeneratorSynth(
        const GeneratorSettings(
          frequency: 100,
          gate: GateMode.count,
          gateCount: 5,
          gateOff: 0.1,
        ),
        rate,
      );
      final r = run(g, 1.5);
      expect(r.accepted.take(5).last - r.accepted.first, closeTo(0.04, 1e-9));
      // The 6th pulse comes 0.1 s after the 5th.
      expect(r.accepted[5] - r.accepted[4], closeTo(0.1, 1e-9));
    });
  });

  group('sweep and vibrato', () {
    test('linear sweep 100 → 200 Hz in 1 s, once', () {
      final g = GeneratorSynth(
        const GeneratorSettings(
          frequency: 100,
          sweepOn: true,
          sweepTo: 200,
          sweepTime: 1,
          sweepLog: false,
          sweepLoop: false,
        ),
        rate,
      );
      final r = run(g, 2.5);
      expect(r.accepted[1] - r.accepted[0], closeTo(0.01, 1e-4));
      final last = r.accepted.length - 1;
      expect(r.accepted[last] - r.accepted[last - 1], closeTo(0.005, 1e-6));
    });

    test('vibrato stays within ± depth', () {
      final g = GeneratorSynth(
        const GeneratorSettings(frequency: 200, fmDepth: 2, fmRate: 5),
        rate,
      );
      final r = run(g, 2);
      for (var i = 1; i < r.accepted.length; i++) {
        final f = 1 / (r.accepted[i] - r.accepted[i - 1]);
        expect(f, inInclusiveRange(200 * 0.890, 200 * 1.123));
      }
    });
  });

  group('safety', () {
    test('second tone merges into one stream; limits hold', () {
      final g = GeneratorSynth(
        const GeneratorSettings(
          frequency: 700,
          tone2On: true,
          tone2Frequency: 900,
        ),
        rate,
      );
      final r = run(g, 5.5);
      final s = g.safety;
      for (var i = 1; i < r.accepted.length; i++) {
        expect(
          r.accepted[i] - r.accepted[i - 1],
          greaterThanOrEqualTo(s.minGap - 1e-12),
        );
      }
      // Invariant 1: any 1 s window ≤ MaxBPS × 1 + bucket (+1).
      for (var i = 0; i < r.accepted.length; i++) {
        final inWindow = r.accepted
            .where((t) => t >= r.accepted[i] && t < r.accepted[i] + 1)
            .length;
        expect(inWindow, lessThanOrEqualTo(s.maxBps + s.bucketSize + 1));
      }
      expect(g.counters.droppedLimit + g.counters.droppedGap, greaterThan(0));
    });

    test('limits are clamped to the hard ranges', () {
      final s = const GeneratorSettings(
        frequency: 1e6,
        safety: SafetySettings(maxBps: 1e5, minGap: 0, allowance: 5),
      ).clamped();
      expect(s.frequency, GeneratorSettings.maxFrequency);
      expect(s.safety.maxBps, SafetySettings.maxMaxBps);
      expect(s.safety.minGap, SafetySettings.minMinGap);
      expect(s.safety.allowance, SafetySettings.maxAllowance);
      // The gap is raised to pulse length + settle margin (450 + 50 µs).
      expect(s.effectiveSafety.minGap, closeTo(0.0005, 1e-12));
    });

    test('a shorter pulse after a change never starts inside a longer one', () {
      final g = GeneratorSynth(
        const GeneratorSettings(frequency: 1000, width: 1000e-6),
        rate,
      );
      run(
        g,
        2,
        each: (t) {
          if (t > 1) g.update(g.settings.copyWith(width: 100e-6));
        },
      );
      // Rendering would throw on overlapping pulses; reaching here is the
      // check, plus the counters must show the guard or gap at work.
      expect(g.counters.droppedGap, greaterThan(0));
    });
  });

  group('pulse shapes', () {
    test('negative lobe off: +A for W, then exact zero', () {
      final g = GeneratorSynth(
        const GeneratorSettings(frequency: 1, lobeOff: true, width: 200e-6),
        rate,
      );
      final r = run(g, 0.6);
      final nonZero = [
        for (var i = 0; i < r.out.length; i++)
          if (r.out[i] != 0) r.out[i],
      ];
      expect(nonZero.every((v) => v > 0), isTrue);
      expect(nonZero.length, inInclusiveRange(9, 11)); // 200 µs at 48 kHz
      expect(g.settings.warnings, isNotEmpty);
    });

    test('pass-through: width = on-time × fraction; blockers', () {
      var s = const GeneratorSettings(passThrough: true, passWidth: 0.5);
      expect(s.blockers, hasLength(2));
      s = s.copyWith(
        polarityChecked: true,
        safety: const SafetySettings(onTime: 80e-6),
      );
      expect(s.blockers, isEmpty);
      expect(s.shape.width, closeTo(40e-6, 1e-12));
      expect(s.warnings.any((w) => w.contains('100 µs')), isTrue);
      // Lobe on: DC-free.
      final p = PulseRenderer(s.shape, rate).pulseSamples(10.3).$2;
      expect(p.fold<double>(0, (a, b) => a + b), closeTo(0, 1e-6));
    });

    test('pass-through is refused in waveform mode (Q-S4)', () {
      const s = GeneratorSettings(passThrough: true, mode: GenMode.waveform);
      expect(s.passThroughActive, isFalse);
      expect(s.blockers.single, contains('cannot be used with a waveform'));
      expect(s.copyWith(passThrough: false).blockers, isEmpty);
    });

    test('sine and triangle warn about extra triggers (Q-S5)', () {
      for (final w in TestWaveform.values) {
        final s = GeneratorSettings(mode: GenMode.waveform, waveform: w);
        final warned = s.warnings.any((x) => x.contains('more than once'));
        expect(
          warned,
          w == TestWaveform.sine || w == TestWaveform.triangle,
          reason: '$w',
        );
      }
      // Pulse mode never shows it.
      const p = GeneratorSettings(waveform: TestWaveform.sine);
      expect(p.warnings.any((x) => x.contains('more than once')), isFalse);
    });

    test('custom shape keeps the normal shape for normal widths', () {
      final a = PulseShape();
      final b = PulseShape.custom();
      expect(b.length, a.length);
      expect(b.hold, a.hold);
      expect(b.dcFree, isTrue);
      expect(PulseShape.custom(lobe: false).dcFree, isFalse);
    });
  });

  group('waveform mode', () {
    test('waveforms: start at zero going up, symmetric around zero', () {
      for (final w in TestWaveform.values) {
        var sum = 0.0;
        const n = 10000;
        for (var i = 0; i < n; i++) {
          final v = waveformValue(w, i / n);
          expect(v.abs(), lessThanOrEqualTo(1.0));
          sum += v;
        }
        expect(sum / n, closeTo(0, 1e-3), reason: '$w');
        expect(waveformValue(w, 0.01), greaterThan(0), reason: '$w');
      }
    });

    test('square cycles at ±A; dropped cycles are zero; limit holds', () {
      final g = GeneratorSynth(
        const GeneratorSettings(
          mode: GenMode.waveform,
          frequency: 1000,
          squareWidth: 0.3,
        ),
        rate,
      );
      final r = run(g, 3);
      final a = g.settings.amplitude;
      for (final v in r.out) {
        expect(v == 0 || (v - a).abs() < 1e-6 || (v + a).abs() < 1e-6, isTrue);
      }
      // 1000 Hz asked, 400 BPS allowed: dropped cycles leave zeros.
      expect(g.counters.droppedLimit, greaterThan(0));
      expect(r.out.sublist(rate).where((v) => v == 0).length, greaterThan(0));
    });

    test('mode switch: the cycle in flight plays to its end and the next '
        'pulse starts after it (review M3)', () {
      const wave = GeneratorSettings(
        mode: GenMode.waveform,
        waveform: TestWaveform.square,
        frequency: 70,
      );
      final g = GeneratorSynth(wave, rate);
      // 0.5 s lead-in + 3 cycles + a bit: switch mid-cycle at a chunk edge.
      final switchAt = 0.55;
      final r = run(
        g,
        1.0,
        each: (t) {
          if ((t - switchAt).abs() < 1e-9) {
            g.update(wave.copyWith(mode: GenMode.pulses));
          }
        },
      );
      final a = g.settings.amplitude;
      final cycleStart = r.accepted.lastWhere((x) => x < switchAt);
      final cycleEnd = cycleStart + 1 / 70;
      expect(cycleEnd, greaterThan(switchAt)); // it was mid-cycle
      // Not cut: ±A to the end of the cycle.
      final from = (switchAt * rate).ceil();
      final to = (cycleEnd * rate).floor();
      for (var n = from; n < to; n++) {
        expect((r.out[n].abs() - a).abs() < 1e-6, isTrue, reason: 'sample $n');
      }
      final firstPulse = r.accepted.firstWhere((x) => x >= switchAt);
      expect(firstPulse, greaterThanOrEqualTo(cycleEnd - 1e-9));
    });

    test('mode switch: no cycle starts inside a pulse still sounding', () {
      // 73 Hz: a chunk edge falls inside a pulse (70 Hz lines up with the
      // 10 ms chunks and never does).
      const pulses = GeneratorSettings(frequency: 73);
      final ref = run(GeneratorSynth(pulses, rate), 1.0);
      var edge = -1;
      for (var f = chunk; f < ref.out.length; f += chunk) {
        if (ref.out[f - 1] != 0 && ref.out[f] != 0) {
          edge = f;
          break;
        }
      }
      expect(edge, greaterThan(0));
      var end = edge;
      while (ref.out[end] != 0) {
        end++;
      }
      final g = GeneratorSynth(pulses, rate);
      final r = run(
        g,
        1.0,
        each: (t) {
          if ((t - edge / rate).abs() < 1e-9) {
            g.update(pulses.copyWith(mode: GenMode.waveform));
          }
        },
      );
      for (var n = edge; n < end; n++) {
        expect(r.out[n], ref.out[n], reason: 'sample $n');
      }
    });

    test('second tone is off in waveform mode (one voice only)', () {
      final g = GeneratorSynth(
        const GeneratorSettings(
          mode: GenMode.waveform,
          frequency: 100,
          tone2On: true,
        ),
        rate,
      );
      final r = run(g, 1.5);
      expect(r.accepted.length, 100);
    });
  });

  group('persistence', () {
    test('JSON round-trip keeps every setting', () {
      const s = GeneratorSettings(
        mode: GenMode.waveform,
        frequency: 123.4,
        tone2On: true,
        tone2Frequency: 222,
        gate: GateMode.count,
        gateOn: 0.2,
        gateOff: 0.3,
        gateCount: 7,
        sweepOn: true,
        sweepTo: 800,
        sweepTime: 5,
        sweepLog: false,
        sweepLoop: false,
        fmDepth: 3,
        fmRate: 2,
        waveform: TestWaveform.triangle,
        squareWidth: 0.25,
        amplitude: 0.5,
        width: 200e-6,
        lobeRatio: 0.8,
        ramp: 150e-6,
        lobeOff: true,
        passThrough: true,
        passWidth: 0.6,
        polarityChecked: true,
        safety: SafetySettings(
          maxBps: 600,
          allowance: 0.03,
          minGap: 0.001,
          maxDuty: 0.04,
          onTime: 120e-6,
        ),
        shots: 9,
      );
      final back = GeneratorSettings.fromJson(
        (jsonDecode(jsonEncode(s.toJson())) as Map).cast<String, Object?>(),
      );
      expect(back, s.clamped());
      expect(back.safety.onTime, 120e-6);
    });

    test('bad or missing values fall back to defaults', () {
      final s = GeneratorSettings.fromJson({'frequency': 'x', 'mode': 'nope'});
      expect(s, const GeneratorSettings().clamped());
    });

    test('presets round-trip; built-ins are valid', () {
      for (final p in builtinPresets) {
        expect(p.settings.clamped(), p.settings, reason: p.name);
        expect(p.settings.blockers, isEmpty, reason: p.name);
      }
      final p = GeneratorPreset('Mine', builtinPresets[2].settings);
      final back = GeneratorPreset.fromJson(
        (jsonDecode(jsonEncode(p.toJson())) as Map).cast<String, Object?>(),
      );
      expect(back.name, 'Mine');
      expect(back.settings, p.settings);
    });
  });

  group('changes while running never freeze (2026-10-18)', () {
    test('time gate switched on at any moment', () {
      // The device froze: a pulse exactly at a window start was counted in
      // the window before, and the gate "reopened" at the same instant.
      for (var i = 0; i < 300; i++) {
        final g = GeneratorSynth(const GeneratorSettings(frequency: 100), rate);
        for (var c = 0; c < 60 + i; c++) {
          g.renderMono(chunk);
        }
        g.update(g.settings.copyWith(gate: GateMode.time));
        for (var c = 0; c < 300; c++) {
          g.renderMono(chunk);
        }
      }
    }, timeout: const Timeout(Duration(seconds: 30)));

    test('random settings changes on random chunks', () {
      final r = math.Random(7);
      double pick(List<double> v) => v[r.nextInt(v.length)];
      final g = GeneratorSynth(const GeneratorSettings(), rate);
      for (var c = 0; c < 6000; c++) {
        if (r.nextInt(10) == 0) {
          final s = g.settings;
          g.update(switch (r.nextInt(9)) {
            0 => s.copyWith(gate: GateMode.values[r.nextInt(3)]),
            1 => s.copyWith(
              gateOn: pick([0.001, 0.01, 0.05, 0.3]),
              gateOff: pick([0.001, 0.02, 0.45, 1]),
            ),
            2 => s.copyWith(gateCount: r.nextInt(20) + 1),
            3 => s.copyWith(frequency: pick([0.1, 1, 50, 100, 333.3, 5000])),
            4 => s.copyWith(sweepOn: r.nextBool(), sweepLoop: r.nextBool()),
            5 => s.copyWith(fmDepth: pick([0, 1, 12]), fmRate: pick([0.1, 5])),
            6 => s.copyWith(tone2On: r.nextBool()),
            7 => s.copyWith(
              mode: r.nextBool() ? GenMode.pulses : GenMode.waveform,
            ),
            _ => s.copyWith(width: pick([100e-6, 150e-6, 1000e-6])),
          });
        }
        if (r.nextInt(50) == 0) g.toneOn = !g.toneOn;
        if (r.nextInt(80) == 0) g.fire(3);
        g.renderMono(chunk); // throws on overlapping pulses
      }
      expect(g.counters.offered, greaterThan(0));
    }, timeout: const Timeout(Duration(seconds: 60)));
  });

  test('scope shows the real output around the last pulse', () {
    final g = GeneratorSynth(const GeneratorSettings(frequency: 10), rate);
    run(g, 1);
    final s = g.scope(0.005);
    expect(s.length, 240);
    expect(s.any((v) => v > 0), isTrue);
    expect(s.first, 0.0); // pre-trigger is before the edge
  });
}

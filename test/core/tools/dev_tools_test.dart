import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tesla_midi/core/midi/smf_parser.dart';
import 'package:tesla_midi/core/profile/builtin_profiles.dart';
import 'package:tesla_midi/core/render/pulse_renderer.dart';
import 'package:tesla_midi/core/render/waveform_renderer.dart';
import 'package:tesla_midi/core/safety/safety_settings.dart';
import 'package:tesla_midi/core/song_render.dart';
import 'package:tesla_midi/core/synth/music_settings.dart';
import 'package:tesla_midi/core/tools/test_signals.dart';
import 'package:tesla_midi/core/tools/wav.dart';

import '../../support/midi_builder.dart';

const rate = 48000;
const w = 150e-6;

Float32List renderAll(RenderPlan plan, PulseRenderer r) {
  final tl = PlaybackTimeline(plan, r);
  final out = Float32List(tl.totalFrames);
  for (var f = 0; f < out.length; f += 4800) {
    final c = tl.chunk(f, 4800);
    for (var i = 0; i < c.length ~/ 2; i++) {
      out[f + i] = c[2 * i];
    }
  }
  return out;
}

void main() {
  group('test signals go through the safety engine', () {
    test('single pulse every second: 30 pulses, 1 s apart', () {
      final pass = singlePulsePass(rate, w);
      final plan = RenderPlan.from(pass, const SafetySettings());
      expect(plan.accepted, hasLength(30));
      expect(plan.accepted[1] - plan.accepted[0], closeTo(1, 1e-9));
    });

    test('fixed rate above the limit is thinned by it', () {
      final pass = fixedRatePass(rate, w, 1500);
      const s = SafetySettings(maxBps: 400);
      final plan = RenderPlan.from(pass, s);
      expect(
        plan.accepted.length,
        lessThanOrEqualTo(400 * 10 + s.bucketSize + 1),
      );
      expect(plan.droppedLimit, isNotEmpty);
    });

    test('sweep rate rises from 60 to 1000 per second', () {
      final e = sweepPass(rate, w).events;
      expect(1 / (e[1].time - e[0].time), closeTo(60, 3));
      final n = e.length;
      expect(1 / (e[n - 1].time - e[n - 2].time), closeTo(1000, 30));
    });
  });

  group('test waveforms', () {
    final t = TrackBuilder()
      ..noteOn(0, 0, 57, 100) // 220 Hz, 1 s
      ..noteOff(960, 0, 57);
    final song = parseMidi(smf(format: 0, division: 480, tracks: [t.build()]));
    final p = builtInProfiles.first.copyWith(
      music: const MusicSettings(minFrequency: 10, maxFrequency: 5000),
    );
    final pass = EventPass.run(song, p, rate);

    WaveformRenderer renderer(TestWaveform wave, RenderPlan plan) =>
        WaveformRenderer(
          wave,
          p.shape,
          rate,
          segments: pass.segments,
          songZero: plan.songZero,
          songStart: plan.songStart,
        );

    for (final wave in [
      TestWaveform.square,
      TestWaveform.saw,
      TestWaveform.triangle,
      TestWaveform.sine,
    ]) {
      test('$wave: one cycle per accepted event, symmetric, zero around', () {
        final plan = RenderPlan.from(pass, const SafetySettings(maxBps: 2000));
        final x = renderAll(plan, renderer(wave, plan));
        // Silence before the song is exact zero.
        expect(x.take(24000).every((v) => v == 0), isTrue);
        // Roughly DC-free over the song (symmetric waveform).
        var sum = 0.0, peak = 0.0;
        for (final v in x) {
          sum += v;
          if (v.abs() > peak) peak = v.abs();
        }
        expect(sum.abs() / x.length, lessThan(0.01));
        expect(peak, closeTo(p.shape.amplitude, 0.01));
      });
    }

    test('a dropped cycle stays exact zero (limits apply per cycle)', () {
      final plan = RenderPlan.from(pass, const SafetySettings(maxBps: 100));
      expect(plan.droppedLimit, isNotEmpty);
      final x = renderAll(plan, renderer(TestWaveform.square, plan));
      final dropped = plan.droppedLimit.first;
      final i = (dropped * rate).ceil() + 5;
      // Inside a dropped cycle (and before the next accepted one): zero.
      final next = plan.accepted.firstWhere((a) => a > dropped);
      if (next * rate > i + 1) expect(x[i], 0);
      // Square cycles drawn = accepted events: count upward jumps to +A.
      var ups = 0;
      for (var k = 1; k < x.length; k++) {
        if (x[k] > 0.5 && x[k - 1] <= 0.5) ups++;
      }
      expect(ups, plan.accepted.length);
    });
  });

  test('WAV: mono 16-bit header and samples', () {
    final mono = Float32List.fromList([0, 0.5, -0.5, 1, -1]);
    final b = encodeWav16(mono, 48000);
    final d = ByteData.sublistView(b);
    expect(String.fromCharCodes(b.sublist(0, 4)), 'RIFF');
    expect(String.fromCharCodes(b.sublist(8, 12)), 'WAVE');
    expect(d.getUint16(22, Endian.little), 1); // mono
    expect(d.getUint32(24, Endian.little), 48000);
    expect(d.getUint32(40, Endian.little), 10);
    expect(d.getInt16(44, Endian.little), 0);
    expect(d.getInt16(46, Endian.little), 16384);
    expect(d.getInt16(52, Endian.little), -32767);
  });
}

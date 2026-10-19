import 'package:flutter_test/flutter_test.dart';
import 'package:tesla_midi/core/midi/smf_parser.dart';
import 'package:tesla_midi/core/profile/builtin_profiles.dart';
import 'package:tesla_midi/core/safety/safety_settings.dart';
import 'package:tesla_midi/core/song_render.dart';
import 'package:tesla_midi/core/synth/burst_generator.dart';
import 'package:tesla_midi/core/synth/music_settings.dart';

import '../support/midi_builder.dart';

const tpq = 480; // 0.5 s per beat
const wide = MusicSettings(minFrequency: 10, maxFrequency: 5000);

void main() {
  group('voice segments (note view)', () {
    test('one voice, two notes: two segments with start, end, frequency', () {
      final t = TrackBuilder()
        ..noteOn(0, 0, 69, 100)
        ..noteOff(tpq, 0, 69)
        ..noteOn(0, 0, 81, 100)
        ..noteOff(tpq, 0, 81);
      final s = parseMidi(smf(format: 0, division: tpq, tracks: [t.build()]));
      final g = generate(s, wide);
      expect(g.segments, hasLength(2));
      final a = g.segments[0], b = g.segments[1];
      expect((a.note, a.start, a.end), (69, 0.0, 0.5));
      expect(a.frequency, closeTo(440, 1e-9));
      expect((b.note, b.start, b.end), (81, 0.5, 1.0));
      expect(b.frequency, closeTo(880, 1e-9));
    });

    test('frequency is the played one (after transpose)', () {
      final t = TrackBuilder()
        ..noteOn(0, 0, 93, 100) // A6 1760 Hz
        ..noteOff(tpq, 0, 93);
      final s = parseMidi(smf(format: 0, division: tpq, tracks: [t.build()]));
      final g = generate(s, const MusicSettings(transpose: -24));
      expect(g.segments.single.frequency, closeTo(440, 1e-9));
      expect(g.segments.single.note, 93); // the written note
    });

    test('segments carry the file track (colour by track)', () {
      final a = TrackBuilder()
        ..noteOn(0, 0, 72, 100)
        ..noteOff(tpq, 0, 72);
      final b = TrackBuilder()
        ..noteOn(tpq * 2, 0, 48, 100)
        ..noteOff(tpq, 0, 48);
      final s = parseMidi(
        smf(format: 1, division: tpq, tracks: [a.build(), b.build()]),
      );
      final g = generate(s, wide);
      expect(
        [for (final x in g.segments) (x.note, x.track)],
        [(72, 0), (48, 1)],
      );
    });

    test('a note that never gets a voice has no segment', () {
      final t = TrackBuilder()
        ..noteOn(0, 0, 69, 100)
        ..noteOn(0, 0, 60, 100)
        ..noteOff(tpq, 0, 69)
        ..noteOff(0, 0, 60);
      final s = parseMidi(smf(format: 0, division: tpq, tracks: [t.build()]));
      final g = generate(s, wide);
      expect(g.segments.map((x) => x.note), [69]);
    });

    test('two voices give overlapping segments; EventPass carries them', () {
      final t = TrackBuilder()
        ..noteOn(0, 0, 69, 100)
        ..noteOn(0, 0, 60, 100)
        ..noteOff(tpq, 0, 69)
        ..noteOff(0, 0, 60);
      final s = parseMidi(smf(format: 0, division: tpq, tracks: [t.build()]));
      final g = generate(s, wide.copyWith(polyphony: 2));
      expect(g.segments.map((x) => x.note).toSet(), {60, 69});
      final p = builtInProfiles.first.copyWith(
        music: wide.copyWith(polyphony: 2),
      );
      expect(EventPass.run(s, p, 48000).segments, hasLength(2));
    });

    test('segments follow tempo (playback seconds)', () {
      final t = TrackBuilder()
        ..noteOn(0, 0, 69, 100)
        ..noteOff(tpq * 2, 0, 69);
      final s = parseMidi(smf(format: 0, division: tpq, tracks: [t.build()]));
      final g = generate(s, wide.copyWith(tempo: 2));
      expect(g.segments.single.end, closeTo(0.5, 1e-9));
    });
  });

  group('BPS graph', () {
    test('bins count accepted pulses in song time', () {
      final t = TrackBuilder()
        ..noteOn(0, 0, 57, 100) // 220 Hz for 1 s
        ..noteOff(tpq * 2, 0, 57);
      final s = parseMidi(smf(format: 0, division: tpq, tracks: [t.build()]));
      final p = builtInProfiles.first.copyWith(music: wide);
      final pass = EventPass.run(s, p, 48000);
      final plan = RenderPlan.from(pass, p.effectiveSafety().settings);
      final g = BpsGraph.from(plan);
      expect(g.length, 4);
      expect(g.accepted.reduce((a, b) => a + b), plan.accepted.length);
      for (var i = 0; i < 4; i++) {
        expect(g.bpsAt(i), closeTo(220, 8));
        expect(g.dropped[i], 0);
      }
    });

    test('dropped pulses are marked where the limit acts', () {
      final t = TrackBuilder()
        ..noteOn(0, 0, 81, 100) // 880 Hz for 1 s
        ..noteOff(tpq * 2, 0, 81);
      final s = parseMidi(smf(format: 0, division: tpq, tracks: [t.build()]));
      final p = builtInProfiles.first.copyWith(
        music: wide,
        safety: const SafetySettings(maxBps: 400),
      );
      final pass = EventPass.run(s, p, 48000);
      final plan = RenderPlan.from(pass, p.effectiveSafety().settings);
      final g = BpsGraph.from(plan);
      expect(g.dropped.reduce((a, b) => a + b), greaterThan(0));
      expect(g.limitBps, 400);
      expect(g.bpsAt(2), lessThanOrEqualTo(400 + 8 / 0.25));
    });
  });
}

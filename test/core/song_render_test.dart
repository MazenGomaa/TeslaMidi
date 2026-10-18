import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tesla_midi/core/midi/smf_parser.dart';
import 'package:tesla_midi/core/profile/builtin_profiles.dart';
import 'package:tesla_midi/core/profile/profile.dart';
import 'package:tesla_midi/core/render/pulse_renderer.dart';
import 'package:tesla_midi/core/safety/safety_settings.dart';
import 'package:tesla_midi/core/song_render.dart';
import 'package:tesla_midi/core/synth/music_settings.dart';

import '../support/midi_builder.dart';
import '../support/signal_models.dart';

const tpq = 480;
const rate = 48000;

Profile bringUp() => builtInProfiles.firstWhere((p) => p.name == 'Bring-up');

/// Bring-up limits (400 BPS) but a range wide enough that 440 Hz is not
/// folded, so the limit has something to thin.
Profile wideRange() => Profile(
  name: 'test',
  music: const MusicSettings(minFrequency: 60, maxFrequency: 1000),
);

void main() {
  group('built-in profiles (music-and-profiles.md §2)', () {
    test('table values', () {
      final byName = {for (final p in builtInProfiles) p.name: p};
      expect(byName.keys, [
        'Bring-up',
        'Small SSTC',
        'Small DRSSTC',
        'Medium DRSSTC',
        'Chords (careful)',
        'KB0032 DRSSTC',
        'KB0032 DRSSTC duet',
        'KB0032 DRSSTC, RP1 at minimum',
        'KB0032 DRSSTC duet, RP1 at minimum',
        'All Voices',
        'Square test',
      ]);
      // RP1 fully down (user's scope, 2026-10-15): same 5 % duty.
      final low = byName['KB0032 DRSSTC, RP1 at minimum']!;
      expect(
        (
          low.music.polyphony,
          low.music.minFrequency,
          low.music.maxFrequency,
          low.safety.maxBps,
          low.safety.onTime,
          low.safety.maxDuty,
          low.safety.minGap,
        ),
        (1, 65, 988, 1000, 50e-6, 0.05, 0.0005),
      );
      expect(low.safety.effectiveMaxBps, closeTo(1000, 1e-9));
      expect(low.thinningNote, isNull);
      for (final name in ['KB0032 DRSSTC', 'KB0032 DRSSTC duet']) {
        final k = byName[name]!;
        expect(k.music.minFrequency, 65);
        expect(k.music.maxFrequency, 392);
        expect(k.music.rangeMode, RangeMode.fold);
        expect(k.safety.maxBps, 400);
        expect(k.safety.allowance, 0.020);
        expect(k.safety.minGap, 0.0005);
        expect(k.safety.onTime, 124e-6);
        expect(k.safety.maxDuty, 0.05);
        // 5 % / 124 µs ≈ 403 BPS: the 400 BPS limit is the stricter one.
        expect(k.safety.effectiveMaxBps, 400);
      }
      expect(byName['KB0032 DRSSTC']!.music.polyphony, 1);
      // G4 (392 Hz) on one voice stays under 400 BPS: no thinning note.
      expect(byName['KB0032 DRSSTC']!.thinningNote, isNull);
      final duet = byName['KB0032 DRSSTC duet']!;
      expect(
        (duet.music.polyphony, duet.music.priority),
        (2, VoicePriority.outer),
      );
      expect(duet.thinningNote, isNotNull);
      final b = byName['Bring-up']!;
      expect(
        (
          b.music.polyphony,
          b.safety.maxBps,
          b.music.minFrequency,
          b.music.maxFrequency,
        ),
        (1, 400, 60, 400),
      );
      final s = byName['Small SSTC']!;
      expect(
        (
          s.music.polyphony,
          s.safety.maxBps,
          s.music.minFrequency,
          s.music.maxFrequency,
        ),
        (1, 1000, 80, 1000),
      );
      final d = byName['Small DRSSTC']!;
      expect(
        (
          d.music.polyphony,
          d.music.priority,
          d.safety.maxBps,
          d.music.minFrequency,
          d.music.maxFrequency,
        ),
        (2, VoicePriority.outer, 700, 60, 700),
      );
      final m = byName['Medium DRSSTC']!;
      expect(
        (
          m.music.polyphony,
          m.music.priority,
          m.safety.maxBps,
          m.music.minFrequency,
          m.music.maxFrequency,
        ),
        (2, VoicePriority.outer, 500, 55, 600),
      );
      final c = byName['Chords (careful)']!;
      expect(
        (
          c.music.polyphony,
          c.music.priority,
          c.safety.maxBps,
          c.music.minFrequency,
          c.music.maxFrequency,
        ),
        (3, VoicePriority.newest, 800, 70, 600),
      );
      expect(byName['Square test']!.mode, ProfileMode.squareTest);
      for (final p in builtInProfiles) {
        expect(p.builtIn, isTrue);
        expect(p.safety.allowance, SafetySettings.defaultAllowance);
        // The KB0032 limits (All Voices uses the RP1-minimum ones).
        if (!p.name.startsWith('KB0032') && p.name != 'All Voices') {
          expect(p.safety.minGap, SafetySettings.defaultMinGap);
        }
        expect(p.effectiveSafety().notes, isEmpty, reason: p.name);
      }
    });

    test(
      'thinning note is informational and shows for the polyphonic ones',
      () {
        final withNote = builtInProfiles
            .where((p) => p.thinningNote != null)
            .map((p) => p.name);
        expect(
          withNote,
          containsAll(['Small DRSSTC', 'Medium DRSSTC', 'Chords (careful)']),
        );
        expect(withNote, isNot(contains('Bring-up')));
      },
    );

    test('all pulse-train profiles are offered; square test waits for M4', () {
      expect(builtInProfiles.where((p) => p.supportedNow).map((p) => p.name), [
        'Bring-up',
        'Small SSTC',
        'Small DRSSTC',
        'Medium DRSSTC',
        'Chords (careful)',
        'KB0032 DRSSTC',
        'KB0032 DRSSTC duet',
        'KB0032 DRSSTC, RP1 at minimum',
        'KB0032 DRSSTC duet, RP1 at minimum',
        'All Voices',
      ]);
    });
  });

  group('two-pass render', () {
    final song = parseMidi(
      smf(
        format: 0,
        division: tpq,
        tracks: [
          (TrackBuilder()
                ..noteOn(0, 0, 57, 100) // 220 Hz for 1 s
                ..noteOff(tpq * 2, 0, 57)
                ..noteOn(0, 0, 69, 100) // 440 Hz for 1 s: above 400 BPS
                ..noteOff(tpq * 2, 0, 69))
              .build(),
        ],
      ),
    );

    test(
      'event pass + plan: 0.5 s silence first, times shifted, not changed',
      () {
        final pass = EventPass.run(song, wideRange(), rate);
        final plan = RenderPlan.from(
          pass,
          wideRange().effectiveSafety().settings,
        );
        expect(plan.accepted.first, startSilence);
        final t = plan.totals;
        expect(t.sent + t.droppedGap + t.droppedLimit, pass.events.length);
        // 220 Hz passes untouched, 440 Hz is thinned to ≈ 400/s.
        expect(plan.statsAt(startSilence + 0.999).sent, 220);
        expect(t.droppedLimit, greaterThan(0));
        final second = plan.accepted.where((x) => x >= 1.5).length;
        expect(second, lessThanOrEqualTo(400 + 8 + 1));
        expect(second, greaterThan(390));
        // Each accepted time is an event time + 0.5 s exactly.
        final eventTimes = pass.events
            .map((e) => e.time + startSilence)
            .toSet();
        expect(plan.accepted.every(eventTimes.contains), isTrue);
        expect(plan.outputDuration, closeTo(2.5, 1e-9));
      },
    );

    test('resume from a position: silence, then full buckets from there', () {
      final pass = EventPass.run(song, wideRange(), rate);
      final safety = wideRange().effectiveSafety().settings;
      final plan = RenderPlan.from(pass, safety, songStart: 1.5);
      expect(plan.accepted.first, greaterThanOrEqualTo(startSilence));
      expect(plan.accepted.first, lessThan(startSilence + 1 / 440 + 1e-9));
      // Full bucket at resume: the first 8 events of the 440 Hz note pass.
      final firstEvents = pass.events.where((e) => e.time >= 1.5).take(8);
      expect(
        plan.accepted.take(8).toList(),
        firstEvents.map((e) => e.time - 1.5 + startSilence).toList(),
      );
      expect(plan.outputDuration, closeTo(1.0, 1e-9));
      expect(plan.songTimeAt(startSilence + 0.25), closeTo(1.75, 1e-12));
      expect(plan.songTimeAt(0.1), 1.5);
    });

    test(
      'PCM chunks: exact-zero start, stereo identical, one trigger per pulse',
      () {
        final profile = bringUp();
        final pass = EventPass.run(song, profile, rate);
        final plan = RenderPlan.from(pass, profile.effectiveSafety().settings);
        final chunker = PcmChunker(plan, PulseRenderer(profile.shape, rate));
        final mono = <double>[];
        for (var f = 0; f < chunker.totalFrames; f += 4800) {
          final c = chunker.chunk(f, 4800);
          for (var i = 0; i < c.length; i += 2) {
            expect(c[i + 1], c[i]);
            mono.add(c[i]);
          }
        }
        expect(mono.length, chunker.totalFrames);
        expect(
          mono.take((startSilence * rate).floor()).every((v) => v == 0),
          isTrue,
        );
        final trig = comparatorTriggers(
          mono,
          upper: 0.2 * profile.shape.amplitude,
          lower: 0,
        );
        expect(trig.length, plan.accepted.length);
        expect(chunker.chunk(chunker.totalFrames, 100), isEmpty);
      },
    );

    test('stats at a position: counters and 1 s BPS meter', () {
      final pass = EventPass.run(song, wideRange(), rate);
      final plan = RenderPlan.from(
        pass,
        wideRange().effectiveSafety().settings,
      );
      expect(plan.statsAt(0.25).sent, 0);
      final mid = plan.statsAt(startSilence + 1.0); // end of the 220 Hz note
      expect(mid.bps, inInclusiveRange(219, 221));
      final late = plan.statsAt(startSilence + 2.0);
      expect(late.bps, inInclusiveRange(395, 409));
      expect(late.droppedLimit, plan.totals.droppedLimit);
    });

    test('square-test profile is refused until M4', () {
      final sq = builtInProfiles.firstWhere(
        (p) => p.mode == ProfileMode.squareTest,
      );
      expect(() => EventPass.run(song, sq, rate), throwsUnsupportedError);
    });

    test('real 5-minute file renders with the M1 profiles', () {
      final bytes = File('test/fixtures/real/mozart_k525_mvt1.mid')
          .readAsBytesSync();
      final real = parseMidi(bytes);
      for (final profile in builtInProfiles.where((p) => p.supportedNow)) {
        final sw = Stopwatch()..start();
        final pass = EventPass.run(real, profile, rate);
        final safety = profile.effectiveSafety().settings;
        final plan = RenderPlan.from(pass, safety);
        sw.stop();
        expect(plan.accepted.length, greaterThan(10000));
        for (var i = 1; i < plan.accepted.length; i++) {
          expect(
            plan.accepted[i] - plan.accepted[i - 1],
            greaterThanOrEqualTo(safety.minGap),
          );
        }
        // Event pass is cheap (events, not samples).
        expect(sw.elapsedMilliseconds, lessThan(5000), reason: profile.name);
        // A few PCM chunks from the middle render without error.
        final chunker = PcmChunker(plan, PulseRenderer(profile.shape, rate));
        for (var f = rate * 100; f < rate * 103; f += 12000) {
          expect(chunker.chunk(f, 12000).length, 24000);
        }
      }
    });
  });
}

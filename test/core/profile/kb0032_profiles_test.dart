import 'package:flutter_test/flutter_test.dart';
import 'package:tesla_midi/core/midi/smf_parser.dart';
import 'package:tesla_midi/core/midi/smf_writer.dart';
import 'package:tesla_midi/core/profile/builtin_profiles.dart';
import 'package:tesla_midi/core/song_render.dart';
import 'package:tesla_midi/core/synth/note_mapper.dart';

/// The user's coil profiles (music-and-profiles.md, KB0032).
void main() {
  final kb = builtInProfiles.where((p) => p.name.startsWith('KB0032'));

  for (final p in kb) {
    group(p.name, () {
      final s = p.effectiveSafety();

      test('values are inside the hard ranges (nothing clamped)', () {
        expect(s.notes, isEmpty);
        expect(s.settings.maxBps, p.safety.maxBps);
        expect(s.settings.minGap, p.safety.minGap);
      });

      test('duty at the stated on-time stays at or below 5 %', () {
        final t = p.safety.onTime!;
        expect(s.settings.effectiveMaxBps * t, lessThanOrEqualTo(0.05 + 1e-9));
      });

      test('one voice is never thinned up to the top note', () {
        final voices = p.music.polyphony;
        if (voices == 1) {
          expect(
            p.music.maxFrequency,
            lessThanOrEqualTo(s.settings.effectiveMaxBps),
          );
        }
      });
    });
  }

  test('RP1-minimum profile: a chromatic run C2..B5 plays with no drops', () {
    final p = kb.firstWhere((p) => p.name.contains('RP1 at minimum'));
    expect(p.safety.onTime, 50e-6); // 47 µs measured + feedback half-cycle
    expect(p.music.maxFrequency, greaterThanOrEqualTo(noteFrequency(83)));
    final song = parseMidi(
      writeSmf([
        for (var n = 36; n <= 83; n++) TuneNote((n - 36) * 0.5, 0.45, n),
      ]),
    );
    final pass = EventPass.run(song, p, 48000);
    final plan = RenderPlan.from(pass, p.effectiveSafety().settings);
    expect(plan.droppedGap, isEmpty);
    expect(plan.droppedLimit, isEmpty);
    // ≈ f × 0.225 s pulses per note (TuneNote is in beats: 0.45 beat =
    // 0.225 s): every note at its own pitch.
    final expected = [for (var n = 36; n <= 83; n++) noteFrequency(n) * 0.225]
        .reduce((a, b) => a + b);
    expect(plan.accepted.length, closeTo(expected, 48));
  });

  test('RP1-minimum duet: same limits as the 1-voice profile, 2 voices', () {
    final one = kb.firstWhere((p) => p.name == 'KB0032 DRSSTC, RP1 at minimum');
    final duet = kb.firstWhere(
      (p) => p.name == 'KB0032 DRSSTC duet, RP1 at minimum',
    );
    expect(duet.music.polyphony, 2);
    expect(duet.safety.maxBps, one.safety.maxBps);
    expect(duet.safety.onTime, one.safety.onTime);
    expect(duet.safety.maxDuty, one.safety.maxDuty);
    expect(duet.safety.minGap, one.safety.minGap);
    expect(
      (duet.music.minFrequency, duet.music.maxFrequency),
      (one.music.minFrequency, one.music.maxFrequency),
    );
  });
}

import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:tesla_midi/core/midi/midi_song.dart';
import 'package:tesla_midi/core/midi/smf_parser.dart';
import 'package:tesla_midi/core/synth/burst_generator.dart';
import 'package:tesla_midi/core/synth/merger.dart';
import 'package:tesla_midi/core/synth/music_settings.dart';
import 'package:tesla_midi/core/synth/note_mapper.dart';

import '../../support/midi_builder.dart';

const tpq = 480; // at 120 bpm: 480 ticks = 0.5 s

MidiSong song(void Function(TrackBuilder t) build) {
  final t = TrackBuilder();
  build(t);
  return parseMidi(smf(format: 0, division: tpq, tracks: [t.build()]));
}

/// Wide range so tests are not affected by folding unless they want it.
const wide = MusicSettings(minFrequency: 10, maxFrequency: 5000);

List<double> times(List<Burst> b) => b.map((e) => e.time).toList();

void main() {
  group('note → frequency', () {
    test('A4 = 440 Hz, octaves, transpose, bend', () {
      expect(noteFrequency(69), 440);
      expect(noteFrequency(57), closeTo(220, 1e-9));
      expect(noteFrequency(60), closeTo(261.6255653, 1e-6));
      expect(noteFrequency(69, transpose: 12), closeTo(880, 1e-9));
      expect(noteFrequency(69, transpose: -36), closeTo(55, 1e-9));
      expect(noteFrequency(69, bend: 1), closeTo(466.1637615, 1e-6));
    });

    test('bend value → semitones with range', () {
      expect(bendSemitones(0, 2), 0);
      expect(bendSemitones(8191, 2), 2);
      expect(bendSemitones(-8192, 2), -2);
      expect(bendSemitones(4096, 12), closeTo(6, 0.001));
    });
  });

  group('single voice burst times', () {
    test('first burst at note-on, then one per period, exact', () {
      final s = song(
        (t) => t
          ..noteOn(tpq, 0, 69, 100) // 0.5 s, 440 Hz
          ..noteOff(tpq * 2, 0, 69),
      ); // 1.5 s
      final b = generateBursts(s, wide);
      expect(b.first.time, 0.5);
      expect(b, hasLength(440)); // [0.5, 1.5) at 440 Hz
      for (var k = 0; k < b.length; k++) {
        expect(b[k].time, closeTo(0.5 + k / 440, 1e-12));
      }
      expect(b.every((e) => e.note == 69 && e.velocity == 100), isTrue);
    });

    test('non-integer-sample period keeps exact fractional times', () {
      final s = song(
        (t) => t
          ..noteOn(0, 0, 60, 100)
          ..noteOff(tpq * 20, 0, 60),
      ); // 10 s
      final f = noteFrequency(60);
      final b = generateBursts(s, wide);
      expect(b.length, (10 * f).ceil());
      expect(b.last.time, closeTo((b.length - 1) / f, 1e-9));
    });

    test('transpose applies; a note outside the range plays as written', () {
      final s = song(
        (t) => t
          ..noteOn(0, 0, 81, 100) // 880 Hz
          ..noteOff(tpq * 2, 0, 81),
      ); // 1 s
      // Above the 400 Hz default range: never folded or dropped.
      expect(generateBursts(s, const MusicSettings()), hasLength(880));
      expect(
        generateBursts(s, const MusicSettings(transpose: -24)),
        hasLength(220),
      );
    });

    test('pitch bend changes rate without resetting phase', () {
      // 100 Hz-ish: use note 43 (97.9989 Hz). Bend +12 st (range 12) at 0.5 s.
      final s = song(
        (t) => t
          ..cc(0, 0, 101, 0)
          ..cc(0, 0, 100, 0)
          ..cc(0, 0, 6, 12)
          ..noteOn(0, 0, 43, 100)
          ..pitchBend(tpq, 0, 16383)
          ..noteOff(tpq, 0, 43),
      );
      final f0 = noteFrequency(43);
      final f1 = f0 * 2;
      final b = times(generateBursts(s, wide));
      final before = b.where((t) => t < 0.5).toList();
      expect(before.length, (0.5 * f0).ceil());
      final lastBefore = before.last;
      // Fraction of the period still to go at 0.5 s, then at the new rate.
      final remaining = (lastBefore + 1 / f0 - 0.5) * f0;
      final firstAfter = b.firstWhere((t) => t >= 0.5);
      expect(firstAfter, closeTo(0.5 + remaining / f1, 1e-12));
      expect(b[b.indexOf(firstAfter) + 1] - firstAfter, closeTo(1 / f1, 1e-12));
    });

    test('pitch bend off ignores bends', () {
      final s = song(
        (t) => t
          ..noteOn(0, 0, 69, 100)
          ..pitchBend(0, 0, 16383)
          ..noteOff(tpq * 2, 0, 69),
      );
      expect(
        generateBursts(s, wide.copyWith(pitchBend: false)),
        hasLength(440),
      );
      final bent = generateBursts(s, wide);
      expect(bent.length, closeTo(noteFrequency(69, bend: 2), 1)); // default ±2
    });

    test('sustain holds a released note until pedal up', () {
      final s = song(
        (t) => t
          ..cc(0, 0, 64, 127)
          ..noteOn(0, 0, 69, 100)
          ..noteOff(tpq, 0, 69) // 0.5 s, pedal still down
          ..cc(tpq, 0, 64, 0),
      ); // pedal up at 1.0 s
      expect(generateBursts(s, wide), hasLength(440));
    });

    test('all-sound-off ends a sustained note at once', () {
      final s = song(
        (t) => t
          ..cc(0, 0, 64, 127)
          ..noteOn(0, 0, 69, 100)
          ..cc(tpq, 0, 120, 0) // 0.5 s
          ..cc(tpq, 0, 64, 0),
      );
      expect(generateBursts(s, wide), hasLength(220));
    });

    test('channel 10 is muted by default; unmuting plays it', () {
      final s = song(
        (t) => t
          ..noteOn(0, 9, 69, 100)
          ..noteOff(tpq * 2, 9, 69),
      );
      expect(generateBursts(s, wide), isEmpty);
      expect(
        generateBursts(s, wide.copyWith(mutedChannels: {})),
        hasLength(440),
      );
    });

    test('zero-length notes produce nothing', () {
      final s = song(
        (t) => t
          ..noteOn(0, 0, 69, 100)
          ..noteOff(0, 0, 69),
      );
      expect(generateBursts(s, wide), isEmpty);
    });
  });

  group('arpeggio (M15)', () {
    MidiSong chord(List<int> notes, {int ticks = tpq * 2}) => song((t) {
      for (final n in notes) {
        t.noteOn(0, 0, n, 100);
      }
      for (final (i, n) in notes.indexed) {
        t.noteOff(i == 0 ? ticks : 0, 0, n);
      }
    });
    const arp = MusicSettings(
      minFrequency: 10,
      maxFrequency: 5000,
      priority: VoicePriority.arpeggio,
    );

    test('one voice steps through the chord, highest first, every 30 ms', () {
      final b = generateBursts(chord([60, 64, 67]), arp); // 1 s of C-E-G
      const st = MusicSettings.arpeggioStep;
      // Within each step all bursts belong to one note; steps go G, E, C.
      final byStep = <int, Set<int>>{};
      for (final e in b) {
        (byStep[(e.time / st + 1e-9).floor()] ??= {}).add(e.note);
      }
      for (final e in byStep.entries) {
        expect(e.value, hasLength(1), reason: 'step ${e.key}');
      }
      final order = [for (var k = 0; k < 6; k++) byStep[k]!.single];
      expect(order, [67, 64, 60, 67, 64, 60]);
    });

    test('no double pulse at a step: every interval lies between the '
        'shortest and longest period', () {
      final b = times(generateBursts(chord([60, 64, 67]), arp));
      final shortest = 1 / noteFrequency(67), longest = 1 / noteFrequency(60);
      for (var i = 1; i < b.length; i++) {
        final d = b[i] - b[i - 1];
        expect(d, greaterThan(shortest * 0.999), reason: 'burst $i');
        expect(d, lessThan(longest * 1.001), reason: 'burst $i');
      }
    });

    test('two voices over three notes rotate; few notes play as held', () {
      final two = arp.copyWith(polyphony: 2);
      final b = generateBursts(chord([60, 64, 67]), two);
      const st = MusicSettings.arpeggioStep;
      Set<int> at(int k) => {
        for (final e in b)
          if ((e.time / st + 1e-9).floor() == k) e.note,
      };
      expect(at(0), {67, 64});
      expect(at(1), {60, 67});
      expect(at(2), {64, 60});
      // Two notes, two voices: both all the time, like any priority.
      final duo = generateBursts(chord([60, 67]), two);
      final plain = generateBursts(
        chord([60, 67]),
        two.copyWith(priority: VoicePriority.highest),
      );
      expect(times(duo), times(plain));
    });

    test('a lead channel keeps voice 1; the other voice cycles', () {
      final s = parseMidi(
        smf(
          format: 1,
          division: tpq,
          tracks: [
            (TrackBuilder()
                  ..noteOn(0, 1, 72, 100)
                  ..noteOff(tpq * 2, 1, 72))
                .build(),
            (TrackBuilder()
                  ..noteOn(0, 0, 48, 100)
                  ..noteOn(0, 0, 52, 100)
                  ..noteOn(0, 0, 55, 100)
                  ..noteOff(tpq * 2, 0, 48)
                  ..noteOff(0, 0, 52)
                  ..noteOff(0, 0, 55))
                .build(),
          ],
        ),
      );
      final b = generateBursts(s, arp.copyWith(polyphony: 2, leadChannel: 1));
      const st = MusicSettings.arpeggioStep;
      final others = <int>{};
      for (var k = 0; k < 6; k++) {
        final notes = {
          for (final e in b)
            if ((e.time / st + 1e-9).floor() == k) e.note,
        };
        expect(notes, contains(72), reason: 'step $k');
        others.addAll(notes.difference({72}));
      }
      expect(others, {48, 52, 55});
    });
  });

  group('1-voice priority', () {
    // Low A3 (220 Hz) held 0–2 s; high A4 (440 Hz) held 0.5–1.0 s.
    MidiSong overlap() => song(
      (t) => t
        ..noteOn(0, 0, 57, 100)
        ..noteOn(tpq, 0, 69, 100)
        ..noteOff(tpq, 0, 69)
        ..noteOff(tpq * 2, 0, 57),
    );

    List<int> notesIn(List<Burst> b, double from, double to) => b
        .where((e) => e.time >= from && e.time < to)
        .map((e) => e.note)
        .toSet()
        .toList();

    test('highest: high note takes the voice, low note resumes after', () {
      final b = generateBursts(overlap(), wide);
      expect(notesIn(b, 0, 0.5), [57]);
      expect(notesIn(b, 0.5, 1.0), [69]);
      expect(notesIn(b, 1.0, 2.0), [57]);
      // Resumed note fires at once (new voice assignment).
      expect(b.firstWhere((e) => e.time >= 1.0).time, 1.0);
      expect(b.where((e) => e.time >= 0.5 && e.time < 1.0), hasLength(220));
    });

    test('lowest: low note keeps the voice', () {
      final b = generateBursts(
        overlap(),
        wide.copyWith(priority: VoicePriority.lowest),
      );
      expect(b.map((e) => e.note).toSet(), {57});
      expect(b, hasLength(440)); // 2 s at 220 Hz, phase never reset
    });

    test('newest: the later note wins', () {
      final s = song(
        (t) => t
          ..noteOn(0, 0, 69, 100)
          ..noteOn(tpq, 0, 57, 100) // lower but newer
          ..noteOff(tpq, 0, 57)
          ..noteOff(tpq * 2, 0, 69),
      );
      final b = generateBursts(
        s,
        wide.copyWith(priority: VoicePriority.newest),
      );
      expect(notesIn(b, 0.5, 1.0), [57]);
      final hi = generateBursts(s, wide);
      expect(notesIn(hi, 0.5, 1.0), [69]);
    });

    test('outer with one voice = top note', () {
      final b = generateBursts(
        overlap(),
        wide.copyWith(priority: VoicePriority.outer),
      );
      expect(notesIn(b, 0.5, 1.0), [69]);
    });

    test('re-striking a sustained note retriggers instead of doubling', () {
      final s = song(
        (t) => t
          ..cc(0, 0, 64, 127)
          ..noteOn(0, 0, 69, 100)
          ..noteOff(tpq, 0, 69)
          ..noteOn(0, 0, 69, 50) // 0.5 s, re-strike while sustained
          ..noteOff(tpq, 0, 69)
          ..cc(0, 0, 64, 0),
      ); // 1.0 s
      final b = generateBursts(s, wide.copyWith(polyphony: 2));
      // One voice only: second strike restarts phase at 0.5 s.
      expect(b.where((e) => e.time < 0.5), hasLength(220));
      expect(b.where((e) => e.time >= 0.5), hasLength(220));
      expect(b.firstWhere((e) => e.time >= 0.5).time, 0.5);
      expect(b.firstWhere((e) => e.time >= 0.5).velocity, 50);
    });
  });

  group('note changes keep the voice phase (no double pulse)', () {
    double minInterval(List<Burst> b) {
      var m = double.infinity;
      for (var i = 1; i < b.length; i++) {
        final d = b[i].time - b[i - 1].time;
        if (d < m) m = d;
      }
      return m;
    }

    test('legato melody: no interval shorter than the higher period', () {
      // A4, C5, E4, A5 back to back, each 0.1037 s (not a whole number of
      // periods, so a restart would fire right after the previous burst).
      const len = 100; // ticks: 0.1042 s
      final s = song(
        (t) => t
          ..noteOn(0, 0, 69, 100)
          ..noteOff(len, 0, 69)
          ..noteOn(0, 0, 72, 100)
          ..noteOff(len, 0, 72)
          ..noteOn(0, 0, 64, 100)
          ..noteOff(len, 0, 64)
          ..noteOn(0, 0, 81, 100)
          ..noteOff(len, 0, 81),
      );
      final b = generateBursts(s, wide);
      expect(
        minInterval(b),
        greaterThanOrEqualTo(1 / noteFrequency(81) - 1e-12),
      );
      // Each change: interval between the two notes' periods.
      for (var i = 1; i < b.length; i++) {
        if (b[i].note == b[i - 1].note) continue;
        final d = b[i].time - b[i - 1].time;
        final p1 = 1 / noteFrequency(b[i - 1].note);
        final p2 = 1 / noteFrequency(b[i].note);
        expect(d, greaterThanOrEqualTo(math.min(p1, p2) - 1e-12));
        expect(d, lessThanOrEqualTo(math.max(p1, p2) + 1e-12));
      }
    });

    test('a short rest shorter than a period does not restart the phase', () {
      final s = song(
        (t) => t
          ..noteOn(0, 0, 57, 100) // 220 Hz; burst 22 at 0.1 s
          ..noteOff(97, 0, 57) // 0.101 s, just after it
          ..noteOn(1, 0, 57, 100) // 1 tick (≈1 ms) later
          ..noteOff(100, 0, 57),
      );
      final b = generateBursts(s, wide);
      expect(minInterval(b), greaterThanOrEqualTo(1 / 220 - 1e-12));
    });

    test('after a rest longer than a period the note fires at note-on', () {
      final s = song(
        (t) => t
          ..noteOn(0, 0, 69, 100)
          ..noteOff(tpq, 0, 69)
          ..noteOn(48, 0, 72, 100) // 0.55 s, 50 ms rest
          ..noteOff(tpq, 0, 72),
      );
      final b = generateBursts(s, wide);
      expect(b.firstWhere((e) => e.note == 72).time, closeTo(0.55, 1e-12));
    });

    test('a bass note taking the voice in a melody gap keeps the phase', () {
      // Bass held throughout; melody notes with 1-tick gaps (highest wins).
      final s = song(
        (t) => t
          ..noteOn(0, 0, 45, 100)
          ..noteOn(0, 0, 76, 100)
          ..noteOff(97, 0, 76)
          ..noteOn(1, 0, 79, 100)
          ..noteOff(97, 0, 79)
          ..noteOn(1, 0, 76, 100)
          ..noteOff(97, 0, 76)
          ..noteOff(0, 0, 45),
      );
      final b = generateBursts(s, wide);
      expect(
        minInterval(b),
        greaterThanOrEqualTo(1 / noteFrequency(79) - 1e-12),
      );
    });
  });

  group('merger', () {
    test('bursts in the same sample merge to one event, earliest kept', () {
      final bursts = [
        const Burst(1.00001, 60, 0, 100),
        const Burst(1.00002, 64, 1, 90), // same sample at 48 kHz
        const Burst(1.0001, 67, 0, 80), // 4 samples later
      ];
      final ev = mergeBursts(bursts, sampleRate: 48000, width: 150e-6);
      expect(ev, hasLength(2));
      expect(ev[0].time, 1.00001);
      expect(ev[0].note, 60);
      expect(ev[0].mergedCount, 2);
      expect(ev[0].width, 150e-6);
      expect(ev[1].time, 1.0001);
      expect(ev[1].mergedCount, 1);
    });

    test('generator output is time-sorted across channels', () {
      final s = song(
        (t) => t
          ..noteOn(0, 0, 69, 100)
          ..noteOn(0, 1, 64, 100)
          ..noteOff(tpq * 2, 0, 69)
          ..noteOff(0, 1, 64),
      );
      final b = generateBursts(s, wide.copyWith(polyphony: 2));
      for (var i = 1; i < b.length; i++) {
        expect(b[i].time, greaterThanOrEqualTo(b[i - 1].time));
      }
      final ev = mergeBursts(b, sampleRate: 48000, width: 150e-6);
      // Both notes start at 0: merged into one event there.
      expect(ev.first.mergedCount, 2);
      for (var i = 1; i < ev.length; i++) {
        expect(
          (ev[i].time * 48000).floor(),
          greaterThan((ev[i - 1].time * 48000).floor()),
        );
      }
    });
  });
}

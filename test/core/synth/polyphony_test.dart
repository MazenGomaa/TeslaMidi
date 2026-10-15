import 'package:flutter_test/flutter_test.dart';
import 'package:tesla_midi/core/midi/midi_song.dart';
import 'package:tesla_midi/core/midi/smf_parser.dart';
import 'package:tesla_midi/core/synth/burst_generator.dart';
import 'package:tesla_midi/core/synth/merger.dart';
import 'package:tesla_midi/core/synth/music_settings.dart';
import 'package:tesla_midi/core/synth/note_mapper.dart';

import '../../support/midi_builder.dart';

const tpq = 480; // 480 ticks = 0.5 s

/// A chord held 0–1 s: notes [48, 55, 60, 64, 67] (C3 G3 C4 E4 G4), each
/// started 1 tick apart in this order so "newest" is well defined.
MidiSong chord() {
  final t = TrackBuilder();
  const notes = [48, 55, 60, 64, 67];
  for (var i = 0; i < notes.length; i++) {
    t.noteOn(i == 0 ? 0 : 1, 0, notes[i], 100);
  }
  t.noteOff(tpq * 2 - 4, 0, 48);
  for (final n in notes.skip(1)) {
    t.noteOff(0, 0, n);
  }
  return parseMidi(smf(format: 0, division: tpq, tracks: [t.build()]));
}

const wide = MusicSettings(minFrequency: 10, maxFrequency: 5000);

Set<int> voicedNotes(List<Burst> b, {double from = 0.1, double to = 0.9}) =>
    b.where((e) => e.time >= from && e.time < to).map((e) => e.note).toSet();

void main() {
  final cases = <(VoicePriority, int, Set<int>)>[
    (VoicePriority.highest, 1, {67}),
    (VoicePriority.highest, 2, {67, 64}),
    (VoicePriority.highest, 3, {67, 64, 60}),
    (VoicePriority.highest, 4, {67, 64, 60, 55}),
    (VoicePriority.lowest, 1, {48}),
    (VoicePriority.lowest, 2, {48, 55}),
    (VoicePriority.lowest, 4, {48, 55, 60, 64}),
    (VoicePriority.newest, 1, {67}),
    (VoicePriority.newest, 2, {67, 64}),
    (VoicePriority.newest, 3, {67, 64, 60}),
    (VoicePriority.outer, 1, {67}),
    (VoicePriority.outer, 2, {67, 48}),
    (VoicePriority.outer, 3, {67, 48, 64}), // top, bottom, then newest
    (VoicePriority.outer, 4, {67, 48, 64, 60}),
  ];
  for (final (prio, voices, expected) in cases) {
    test('$prio with $voices voice(s) sounds $expected', () {
      final b = generateBursts(
        chord(),
        wide.copyWith(polyphony: voices, priority: prio),
      );
      expect(voicedNotes(b), expected);
    });
  }

  test('newest differs from highest when the newest note is low', () {
    final t = TrackBuilder()
      ..noteOn(0, 0, 72, 100)
      ..noteOn(1, 0, 67, 100)
      ..noteOn(1, 0, 40, 100) // newest, lowest
      ..noteOff(tpq * 2, 0, 72)
      ..noteOff(0, 0, 67)
      ..noteOff(0, 0, 40);
    final s = parseMidi(smf(format: 0, division: tpq, tracks: [t.build()]));
    final newest = generateBursts(
      s,
      wide.copyWith(polyphony: 2, priority: VoicePriority.newest),
    );
    expect(voicedNotes(newest), {40, 67});
    final highest = generateBursts(s, wide.copyWith(polyphony: 2));
    expect(voicedNotes(highest), {72, 67});
  });

  test('each voice keeps its own exact period; streams interleave', () {
    final b = generateBursts(
      chord(),
      wide.copyWith(polyphony: 2, priority: VoicePriority.outer),
    );
    for (final note in [48, 67]) {
      final f = noteFrequency(note);
      final times = b.where((e) => e.note == note).map((e) => e.time).toList();
      for (var i = 1; i < times.length; i++) {
        expect(times[i] - times[i - 1], closeTo(1 / f, 1e-9));
      }
    }
    for (var i = 1; i < b.length; i++) {
      expect(b[i].time, greaterThanOrEqualTo(b[i - 1].time));
    }
  });

  test('merged stream: one event per burst, coincident bursts become one', () {
    final s = wide.copyWith(polyphony: 4);
    final bursts = generateBursts(chord(), s);
    final ev = mergeBursts(bursts, sampleRate: 48000, width: 150e-6);
    expect(ev.fold<int>(0, (a, e) => a + e.mergedCount), bursts.length);
    for (var i = 1; i < ev.length; i++) {
      expect(
        (ev[i].time * 48000).floor(),
        greaterThan((ev[i - 1].time * 48000).floor()),
      );
    }
  });

  test('a released voice is taken over by the next note in priority', () {
    // Highest with 2 voices on the chord; at 0.5 s G4 (67) is released.
    final t = TrackBuilder()
      ..noteOn(0, 0, 60, 100)
      ..noteOn(0, 0, 64, 100)
      ..noteOn(0, 0, 67, 100)
      ..noteOff(tpq, 0, 67)
      ..noteOff(tpq, 0, 60)
      ..noteOff(0, 0, 64);
    final s = parseMidi(smf(format: 0, division: tpq, tracks: [t.build()]));
    final b = generateBursts(s, wide.copyWith(polyphony: 2));
    expect(voicedNotes(b, from: 0.05, to: 0.45), {67, 64});
    expect(voicedNotes(b, from: 0.55, to: 0.95), {64, 60});
    // 60 takes over G4's voice at 0.5 s and continues its phase: the gap
    // from G4's last burst lies between the two periods (no double pulse).
    final last67 = b.lastWhere((e) => e.note == 67).time;
    final first60 = b.firstWhere((e) => e.note == 60).time;
    expect(first60, greaterThanOrEqualTo(0.5));
    expect(
      first60 - last67,
      greaterThanOrEqualTo(1 / noteFrequency(67) - 1e-12),
    );
    expect(first60 - last67, lessThanOrEqualTo(1 / noteFrequency(60) + 1e-12));
  });
}

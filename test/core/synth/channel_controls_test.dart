import 'package:flutter_test/flutter_test.dart';
import 'package:tesla_midi/core/midi/midi_song.dart';
import 'package:tesla_midi/core/midi/smf_parser.dart';
import 'package:tesla_midi/core/profile/builtin_profiles.dart';
import 'package:tesla_midi/core/profile/song_settings.dart';
import 'package:tesla_midi/core/synth/burst_generator.dart';
import 'package:tesla_midi/core/synth/music_settings.dart';

import '../../support/midi_builder.dart';

const tpq = 480; // 120 bpm: 480 ticks = 0.5 s
const wide = MusicSettings(minFrequency: 10, maxFrequency: 5000);

/// Channel 1 plays a melody (A3, 220 Hz) under a held chord note on
/// channel 0 (E5, 659 Hz) for 1 s.
MidiSong melodyUnderChord() {
  final t = TrackBuilder()
    ..noteOn(0, 0, 76, 100)
    ..noteOn(0, 1, 57, 100)
    ..noteOff(tpq * 2, 1, 57)
    ..noteOff(0, 0, 76);
  return parseMidi(smf(format: 0, division: tpq, tracks: [t.build()]));
}

Set<int> channelsIn(List<Burst> b) => {for (final x in b) x.channel};

void main() {
  group('lead channel', () {
    test('without lead the higher note on another channel takes the voice', () {
      final b = generateBursts(melodyUnderChord(), wide);
      expect(channelsIn(b), {0});
    });

    test('with lead = channel 1 its note always gets voice 1', () {
      final b = generateBursts(
        melodyUnderChord(),
        wide.copyWith(leadChannel: 1),
      );
      expect(channelsIn(b), {1});
      expect(b.every((x) => x.note == 57), isTrue);
    });

    test('two voices: lead + the best of the rest', () {
      final b = generateBursts(
        melodyUnderChord(),
        wide.copyWith(polyphony: 2, leadChannel: 1),
      );
      expect(channelsIn(b), {0, 1});
    });

    test('the lead is only preferred while it plays', () {
      // Lead channel 1 is silent: channel 0 plays as usual.
      final t = TrackBuilder()
        ..noteOn(0, 0, 69, 100)
        ..noteOff(tpq, 0, 69);
      final s = parseMidi(smf(format: 0, division: tpq, tracks: [t.build()]));
      final b = generateBursts(s, wide.copyWith(leadChannel: 1));
      expect(b, hasLength(220));
    });
  });

  group('channel octave', () {
    test('+1 octave doubles that channel only', () {
      final s = melodyUnderChord();
      final m = wide.copyWith(polyphony: 2, channelOctave: {1: 1});
      final b = generateBursts(s, m);
      final ch1 = b.where((x) => x.channel == 1).toList();
      expect(ch1.first.note, 69); // 57 + 12
      expect(ch1[1].time - ch1[0].time, closeTo(1 / 440, 1e-9));
      final ch0 = b.where((x) => x.channel == 0).toList();
      expect(ch0.first.note, 76);
    });

    test('octave is clamped to ±3', () {
      expect(wide.copyWith(channelOctave: {0: 9}).octaveOf(0), 3);
      expect(wide.copyWith(channelOctave: {0: -9}).octaveOf(0), -3);
    });
  });

  group('channel level', () {
    int count(MusicSettings m, int ch) => generateBursts(
      melodyUnderChord(),
      m,
    ).where((x) => x.channel == ch).length;

    test('50 % sends half of that channel\'s pulses, others untouched', () {
      final m = wide.copyWith(polyphony: 2);
      final full1 = count(m, 1), full0 = count(m, 0);
      final half = m.copyWith(channelLevel: {1: 0.5});
      expect(count(half, 1), closeTo(full1 / 2, 1));
      expect(count(half, 0), full0);
    });

    test('0 % silences the channel completely', () {
      final m = wide.copyWith(polyphony: 2, channelLevel: {1: 0});
      expect(count(m, 1), 0);
    });

    test('deterministic', () {
      final m = wide.copyWith(polyphony: 2, channelLevel: {1: 0.3});
      final a = generateBursts(melodyUnderChord(), m);
      final b = generateBursts(melodyUnderChord(), m);
      expect(a.map((x) => x.time), b.map((x) => x.time));
    });
  });

  group('per-song storage', () {
    test('round-trips and maps onto the music settings', () {
      const s = SongSettings(lead: 1, octave: {1: -1}, level: {0: 40});
      final back = SongSettings.fromJson(s.toJson());
      expect(back.lead, 1);
      expect(back.octave, {1: -1});
      expect(back.level, {0: 40});
      final m = back.applyTo(builtInProfiles.first);
      expect(m.leadChannel, 1);
      expect(m.octaveOf(1), -1);
      expect(m.levelOf(0), closeTo(0.4, 1e-9));
    });

    test('bad values are clamped or dropped', () {
      final s = SongSettings.fromJson({
        'lead': 99,
        'octave': {'1': 7, 'x': 1, '20': 1},
        'level': {'0': 250, '2': -5},
      });
      expect(s.lead, isNull);
      expect(s.octave, {1: 3});
      expect(s.level, {0: 100, 2: 0});
    });

    test('copyWith can clear the lead channel', () {
      const s = SongSettings(lead: 2);
      expect(s.copyWith(lead: null).lead, isNull);
      expect(s.copyWith(transpose: 1).lead, 2);
    });
  });
}

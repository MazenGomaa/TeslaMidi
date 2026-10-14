import 'package:flutter_test/flutter_test.dart';
import 'package:tesla_midi/core/midi/channel_info.dart';
import 'package:tesla_midi/core/midi/midi_song.dart';
import 'package:tesla_midi/core/midi/smf_parser.dart';
import 'package:tesla_midi/core/profile/profile.dart';
import 'package:tesla_midi/core/song_render.dart';
import 'package:tesla_midi/core/synth/burst_generator.dart';
import 'package:tesla_midi/core/synth/music_settings.dart';

import '../../support/midi_builder.dart';

const tpq = 480; // 0.5 s

const wide = MusicSettings(minFrequency: 10, maxFrequency: 5000);

/// A4 on channel 1 (0-based 0), E4 on channel 2, a drum on channel 10, all
/// 0–1 s; A4 velocity 127, E4 velocity 32.
MidiSong threeChannels() {
  final lead = TrackBuilder()
    ..trackName(0, 'Lead')
    ..program(0, 0, 80)
    ..noteOn(0, 0, 69, 127)
    ..noteOff(tpq * 2, 0, 69);
  final bass = TrackBuilder()
    ..trackName(0, 'Bass')
    ..noteOn(0, 1, 64, 32)
    ..noteOn(0, 1, 52, 32)
    ..noteOff(tpq * 2, 1, 64)
    ..noteOff(0, 1, 52);
  final drums = TrackBuilder()
    ..noteOn(0, 9, 36, 100)
    ..noteOff(tpq * 2, 9, 36);
  return parseMidi(
    smf(
      format: 1,
      division: tpq,
      tracks: [lead.build(), bass.build(), drums.build()],
    ),
  );
}

Set<int> channelsIn(List<Burst> b) => b.map((e) => e.channel).toSet();

void main() {
  test('channel summary: count, range, program, track name', () {
    final info = channelSummaries(threeChannels());
    expect(info.map((c) => c.number), [1, 2, 10]);
    expect(info[0].noteCount, 1);
    expect(info[0].program, 80);
    expect(info[0].trackName, 'Lead');
    expect(
      (info[1].noteCount, info[1].lowestNote, info[1].highestNote),
      (2, 52, 64),
    );
    expect(info[1].trackName, 'Bass');
    expect(info[2].isDrums, isTrue);
    expect(noteName(60), 'C4');
    expect(noteName(69), 'A4');
    expect(noteName(36), 'C2');
    expect(noteName(67), 'G4');
    expect(noteName(61), 'C#4');
  });

  test('mute and solo: solo wins, channel 10 muted by default', () {
    final s = threeChannels();
    final poly = wide.copyWith(polyphony: 4);
    expect(channelsIn(generateBursts(s, poly)), {0, 1});
    expect(
      channelsIn(generateBursts(s, poly.copyWith(mutedChannels: {1, 9}))),
      {0},
    );
    expect(channelsIn(generateBursts(s, poly.copyWith(soloChannels: {9}))), {
      9,
    });
    expect(channelsIn(generateBursts(s, poly.copyWith(soloChannels: {1, 9}))), {
      1,
      9,
    });
  });

  test('tempo changes timing, not pitch', () {
    final s = threeChannels();
    final normal = generateBursts(s, wide.copyWith(soloChannels: {0}));
    final fast = generateBursts(
      s,
      wide.copyWith(soloChannels: {0}, tempo: 2.0),
    );
    final slow = generateBursts(
      s,
      wide.copyWith(soloChannels: {0}, tempo: 0.5),
    );
    expect(normal, hasLength(440)); // 1 s at 440 Hz
    expect(fast, hasLength(220)); // 0.5 s at 440 Hz
    expect(slow, hasLength(880)); // 2 s at 440 Hz
    expect(fast[1].time - fast[0].time, closeTo(1 / 440, 1e-12));
    expect(slow.last.time, lessThan(2.0));
    expect(slow.last.time, greaterThan(1.99));
  });

  test('tempo scales the song length in the event pass', () {
    final p = Profile(name: 't', music: wide.copyWith(tempo: 2.0));
    expect(EventPass.run(threeChannels(), p, 48000).songDuration, 0.5);
  });

  test(
    'velocity density: share of bursts = velocity / 127, first burst kept',
    () {
      final s = threeChannels();
      final dens = wide.copyWith(velocity: VelocityMode.density);
      final loud = generateBursts(s, dens.copyWith(soloChannels: {0}));
      expect(loud, hasLength(440)); // velocity 127: everything
      final quiet = generateBursts(s, dens.copyWith(soloChannels: {1}));
      final ignore = generateBursts(s, wide.copyWith(soloChannels: {1}));
      // E4 at velocity 32 (lowest priority voice: highest = E4 with 1 voice)
      expect(quiet.length / ignore.length, closeTo(32 / 127, 0.01));
      expect(quiet.first.time, 0); // note-on burst always sent
    },
  );

  test('velocity density is deterministic', () {
    final s = threeChannels();
    final d = wide.copyWith(velocity: VelocityMode.density, polyphony: 2);
    expect(
      generateBursts(s, d).map((b) => b.time).toList(),
      generateBursts(s, d).map((b) => b.time).toList(),
    );
  });
}

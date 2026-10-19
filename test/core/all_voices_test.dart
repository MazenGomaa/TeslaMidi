import 'package:flutter_test/flutter_test.dart';
import 'package:tesla_midi/core/midi/channel_info.dart';
import 'package:tesla_midi/core/midi/midi_song.dart';
import 'package:tesla_midi/core/midi/smf_parser.dart';
import 'package:tesla_midi/core/midi/smf_writer.dart';
import 'package:tesla_midi/core/profile/builtin_profiles.dart';
import 'package:tesla_midi/core/profile/profile_json.dart';
import 'package:tesla_midi/core/profile/song_settings.dart';
import 'package:tesla_midi/core/song_render.dart';
import 'package:tesla_midi/core/synth/burst_generator.dart';
import 'package:tesla_midi/core/synth/music_settings.dart';

import '../support/midi_builder.dart';

/// All Voices profile and per-track mute (user 2026-10-18; STATUS.md M8).
void main() {
  final all = builtInProfiles.firstWhere((p) => p.name == 'All Voices');
  const wide = MusicSettings(
    polyphony: MusicSettings.allVoices,
    minFrequency: 10,
    maxFrequency: 5000,
  );

  /// [count] notes starting together, a semitone apart from [low].
  MidiSong chord(int count, {int low = 48, double beats = 2}) => parseMidi(
    writeSmf([for (var i = 0; i < count; i++) TuneNote(0, beats, low + i)]),
  );

  Set<int> notesIn(List<Burst> b) => b.map((e) => e.note).toSet();

  group('All voices', () {
    test('every held note gets a voice up to 16', () {
      expect(notesIn(generateBursts(chord(6), wide)).length, 6);
      expect(notesIn(generateBursts(chord(16), wide)).length, 16);
    });

    test('beyond 16 held notes the priority picks', () {
      final top = generateBursts(
        chord(20),
        wide.copyWith(priority: VoicePriority.highest),
      );
      expect(notesIn(top), {for (var n = 52; n < 68; n++) n});
    });

    test('built-in All Voices: RP1-minimum limits, inside the hard ranges', () {
      final one = builtInProfiles.firstWhere(
        (p) => p.name == 'KB0032 DRSSTC, RP1 at minimum',
      );
      expect(all.music.polyphony, MusicSettings.allVoices);
      expect(all.safety.maxBps, one.safety.maxBps);
      expect(all.safety.onTime, one.safety.onTime);
      expect(all.safety.maxDuty, one.safety.maxDuty);
      expect(all.safety.minGap, one.safety.minGap);
      expect(all.safety.allowance, one.safety.allowance);
      expect(
        (all.music.minFrequency, all.music.maxFrequency),
        (one.music.minFrequency, one.music.maxFrequency),
      );
      final s = all.effectiveSafety();
      expect(s.notes, isEmpty); // nothing clamped
      expect(
        s.settings.effectiveMaxBps * all.safety.onTime!,
        lessThanOrEqualTo(0.05 + 1e-9),
      );
      expect(all.voicesLabel, 'All voices');
      expect(all.thinningNote, isNotNull); // informational, by design
    });

    test('a dense 8-note chord stays within the limits (dropped, not '
        'delayed)', () {
      final song = chord(8, low: 60, beats: 4); // C4..G4, 2 s
      final pass = EventPass.run(song, all, 48000);
      final safety = all.effectiveSafety().settings;
      final plan = RenderPlan.from(pass, safety);
      final a = plan.accepted;
      expect(a, isNotEmpty);
      expect(plan.droppedGap.length + plan.droppedLimit.length, greaterThan(0));
      // Minimum gap between accepted pulses.
      for (var i = 1; i < a.length; i++) {
        expect(a[i] - a[i - 1], greaterThanOrEqualTo(safety.minGap - 1e-9));
      }
      // BPS: any 1 s window ≤ Max BPS + bucket size (+1 for the edge).
      final bucket = (safety.effectiveMaxBps * safety.allowance).ceil();
      var j = 0;
      for (var i = 0; i < a.length; i++) {
        while (a[j] < a[i] - 1) {
          j++;
        }
        expect(
          i - j + 1,
          lessThanOrEqualTo(safety.effectiveMaxBps + bucket + 1),
        );
      }
      // Every accepted pulse is one of the offered event times.
      final offered = plan.offered.toSet();
      expect(a.every(offered.contains), isTrue);
    });

    test('profile JSON: "all" round trip, numbers 1–16, clamps above', () {
      final j = profileToJson(all);
      expect((j['music']! as Map)['voices'], 'all');
      expect(profileFromJson(j).profile.music.polyphony, 16);
      (j['music']! as Map)['voices'] = 6;
      expect(profileFromJson(j).profile.music.polyphony, 6);
      (j['music']! as Map)['voices'] = 40;
      final r = profileFromJson(j);
      expect(r.profile.music.polyphony, 16);
      expect(r.notes.any((n) => n.startsWith('Voices')), isTrue);
    });
  });

  group('per-track mute / solo', () {
    // Two tracks on the same channel: melody C5 in track 0, bass C3 in 1.
    MidiSong twoTracks() {
      final melody = TrackBuilder()
        ..trackName(0, 'Melody')
        ..noteOn(0, 0, 72, 100)
        ..noteOff(960, 0, 72);
      final bass = TrackBuilder()
        ..trackName(0, 'Bass')
        ..noteOn(0, 0, 48, 100)
        ..noteOff(960, 0, 48);
      return parseMidi(
        smf(format: 1, division: 480, tracks: [melody.build(), bass.build()]),
      );
    }

    final duo = wide.copyWith(polyphony: 2);

    test('track summaries', () {
      final t = trackSummaries(twoTracks());
      expect(t.map((e) => '${e.track} ${e.label} ${e.channels}'), [
        '0 Melody [0]',
        '1 Bass [0]',
      ]);
    });

    test('mute and solo act per track, on the same channel', () {
      final s = twoTracks();
      expect(notesIn(generateBursts(s, duo)), {72, 48});
      expect(notesIn(generateBursts(s, duo.copyWith(mutedTracks: {1}))), {72});
      expect(notesIn(generateBursts(s, duo.copyWith(soloTracks: {1}))), {48});
      // Solo wins over mute within the track list.
      expect(
        notesIn(
          generateBursts(s, duo.copyWith(mutedTracks: {1}, soloTracks: {1})),
        ),
        {48},
      );
      // A note needs its channel too.
      expect(
        generateBursts(s, duo.copyWith(soloTracks: {1}, mutedChannels: {0})),
        isEmpty,
      );
    });

    test('song settings: applied and saved', () {
      const s = SongSettings(mutedTracks: {2}, soloTracks: {1, 3});
      final m = s.applyTo(all);
      expect(m.mutedTracks, {2});
      expect(m.soloTracks, {1, 3});
      final back = SongSettings.fromJson(s.toJson());
      expect(back.mutedTracks, {2});
      expect(back.soloTracks, {1, 3});
      final old = SongSettings.fromJson(const {'transpose': 1});
      expect(old.mutedTracks, isEmpty);
      expect(old.soloTracks, isEmpty);
    });
  });
}

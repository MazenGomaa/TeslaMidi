import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:tesla_midi/app/ui/player/note_colors.dart';
import 'package:tesla_midi/app/ui/theme.dart';
import 'package:tesla_midi/core/midi/channel_info.dart';
import 'package:tesla_midi/core/profile/builtin_profiles.dart';
import 'package:tesla_midi/core/profile/song_settings.dart';

PartInfo _part(int t, int ch) => PartInfo(
  track: t,
  channel: ch,
  noteCount: 1,
  lowestNote: 60,
  highestNote: 60,
);

void main() {
  test('part colours in order of the parts; drum parts grey', () {
    // Track 0 holds only the tempo (no notes), as in most files.
    final c = NoteColors([_part(1, 0), _part(1, 9), _part(2, 1), _part(3, 0)]);
    expect(c.note(0, 1), Tokens.channelColors[0]);
    expect(c.note(9, 1), Tokens.legendDim);
    expect(c.note(1, 2), Tokens.channelColors[1]);
    expect(c.note(0, 3), Tokens.channelColors[2]); // same channel, own colour
    expect(c.note(5, 7), Tokens.channel(5)); // unknown part: channel colour
  });

  test('parts: solo wins over mute; a new song mutes its drum parts', () {
    final parts = [_part(1, 0), _part(1, 9), _part(2, 1)];
    final s = const SongSettings().resolveParts(parts);
    expect(s.usesParts, isTrue);
    expect(s.mutedParts, {partKey(1, 9)});
    expect(s.partPlays(1, 9), isFalse);
    expect(s.partPlays(1, 0), isTrue);
    final solo = s.withPartsSolo([partKey(2, 1)], true);
    expect(solo.partPlays(2, 1), isTrue);
    expect(solo.partPlays(1, 0), isFalse);
    // The music settings follow the parts alone (no channel-10 mute).
    final m = s
        .withPartsMuted([partKey(1, 9)], false)
        .applyTo(builtInProfiles.first);
    expect(m.noteAudible(9, 1), isTrue);
    expect(m.noteAudible(0, 1), isTrue);
    expect(s.applyTo(builtInProfiles.first).noteAudible(9, 1), isFalse);
    expect(s.resolveParts(parts), same(s)); // converted once
  });

  test('old channel / track mutes convert to parts: same notes play', () {
    final rnd = Random(16);
    Set<int> some(int n) => {
      for (var i = 0; i < n; i++)
        if (rnd.nextInt(4) == 0) i,
    };
    final profile = builtInProfiles.first;
    for (var run = 0; run < 300; run++) {
      final parts = <PartInfo>[
        for (var t = 0; t < 4; t++)
          for (var ch = 0; ch < 16; ch++)
            if (rnd.nextInt(5) == 0) _part(t, ch),
      ];
      final old = SongSettings(
        muted: some(16),
        solo: rnd.nextBool() ? some(16) : const {},
        mutedTracks: some(4),
        soloTracks: rnd.nextInt(3) == 0 ? some(4) : const {},
      );
      final before = old.applyTo(profile);
      final after = old.resolveParts(parts).applyTo(profile);
      for (final p in parts) {
        expect(
          after.noteAudible(p.channel, p.track),
          before.noteAudible(p.channel, p.track),
          reason: 'run $run, track ${p.track}, ch ${p.channel}',
        );
      }
    }
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:tesla_midi/app/ui/format.dart';
import 'package:tesla_midi/core/midi/channel_info.dart';
import 'package:tesla_midi/core/profile/song_settings.dart';

PartInfo _part(int t, int ch) => PartInfo(
  track: t,
  channel: ch,
  noteCount: 1,
  lowestNote: 60,
  highestNote: 60,
);

void main() {
  test('fit text is short', () {
    expect(fitText(FitMode.asWritten, 12), 'As written');
    expect(fitText(FitMode.anyKey, 0), 'Fits, no shift');
    expect(fitText(FitMode.octaves, -12), 'Shift −1 oct');
    expect(fitText(FitMode.anyKey, 24), 'Shift +2 oct');
    expect(fitText(FitMode.anyKey, -3), 'Shift −3 st (new key)');
  });

  test('edits summary lists only what changed', () {
    final parts = [_part(1, 0), _part(2, 1), _part(3, 9)];
    final d = const SongSettings().resolveParts(parts);
    expect(editsText(d, parts), ''); // drum part muted = default
    final s = d
        .withPartsMuted([partKey(3, 9)], false) // drums on
        .withPartsMuted([partKey(1, 0)], true)
        .copyWith(
          transpose: -2,
          tempo: 0.9,
          octave: {0: 1, 1: 0},
          level: {2: 100, 3: 50},
        );
    expect(
      editsText(s, parts),
      'Transpose −2 · Tempo 90 % · 2 parts edited · 2 ch edited',
    );
  });
}

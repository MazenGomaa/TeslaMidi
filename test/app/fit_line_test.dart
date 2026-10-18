import 'package:flutter_test/flutter_test.dart';
import 'package:tesla_midi/app/ui/player/player_page.dart';
import 'package:tesla_midi/core/song_settings.dart';

void main() {
  test('fit text is short', () {
    expect(fitText(FitMode.asWritten, 12), 'As written');
    expect(fitText(FitMode.anyKey, 0), 'Fits, no shift');
    expect(fitText(FitMode.octaves, -12), 'Shift −1 oct');
    expect(fitText(FitMode.anyKey, 24), 'Shift +2 oct');
    expect(fitText(FitMode.anyKey, -3), 'Shift −3 st (new key)');
  });

  test('edits summary lists only what changed', () {
    expect(editsText(const SongSettings()), '');
    final s = const SongSettings().copyWith(
      transpose: -2,
      tempo: 0.9,
      muted: {},
      octave: {0: 1, 1: 0},
      level: {2: 100, 3: 50},
    );
    expect(editsText(s), 'Transpose −2 · Tempo 90 % · 3 ch edited');
  });
}

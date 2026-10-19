// Writes the MIDI files for device test 1 (testing.md §3) into
// tool/device_test_1/. Run from the repo root:
//   dart run tool/make_device_test_files.dart
//
// Kept from M1 (before the Generator tab existed): these files produce the
// test signals through the normal file path and the safety engine.
import 'dart:io';

import '../test/support/midi_builder.dart';

const tpq = 480; // 120 bpm: 1 tick ≈ 1.04 ms, 960 ticks = 1 s

void main() {
  final dir = Directory('tool/device_test_1')..createSync(recursive: true);

  // 1. Single pulse every 1 s for 30 s: a 1-tick note fires exactly one burst
  //    (its first burst at note-on; the next would be one period later).
  final single = TrackBuilder()..trackName(0, 'Single pulse every 1 s');
  for (var i = 0; i < 30; i++) {
    single
      ..noteOn(i == 0 ? 0 : 959, 0, 69, 100)
      ..noteOff(1, 0, 69);
  }
  _write(dir, 'dt1_single_pulse_1s.mid', single);

  // 2. Tones inside the Bring-up range (60–400 Hz), 5 s each, 1 s apart:
  //    B1 61.7 Hz, G3 196 Hz, G4 392 Hz.
  final tones = TrackBuilder()..trackName(0, 'Tones 62 / 196 / 392 Hz');
  var gap = 0;
  for (final note in [35, 55, 67]) {
    tones
      ..noteOn(gap, 0, note, 100)
      ..noteOff(960 * 5, 0, note);
    gap = 960;
  }
  _write(dir, 'dt1_tones_62_196_392.mid', tones);

  // 3. B5 987.8 Hz for 5 s. Play with the Small SSTC profile (80–1000 Hz,
  //    1000 BPS); with Bring-up the song fit shifts it down.
  final high = TrackBuilder()
    ..trackName(0, 'Tone 988 Hz (use Small SSTC)')
    ..noteOn(0, 0, 83, 100)
    ..noteOff(960 * 5, 0, 83);
  _write(dir, 'dt1_tone_988.mid', high);
}

void _write(Directory dir, String name, TrackBuilder t) {
  final f = File('${dir.path}/$name')
    ..writeAsBytesSync(smf(format: 0, division: tpq, tracks: [t.build()]));
  stdout.writeln('wrote ${f.path}');
}

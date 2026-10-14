import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tesla_midi/core/midi/smf_parser.dart';
import 'package:tesla_midi/core/profile/builtin_profiles.dart';
import 'package:tesla_midi/core/song_render.dart';

/// The device-test-1 files (tool/device_test_1) produce what the test needs.
void main() {
  RenderPlan plan(String file, String profileName) {
    final song = parseMidi(File('tool/device_test_1/$file').readAsBytesSync());
    final p = builtInProfiles.firstWhere((x) => x.name == profileName);
    return RenderPlan.from(
      EventPass.run(song, p, 48000),
      p.effectiveSafety().settings,
    );
  }

  test('single pulse every 1 s: 30 pulses exactly 1 s apart', () {
    final a = plan('dt1_single_pulse_1s.mid', 'Bring-up').accepted;
    expect(a, hasLength(30));
    for (var i = 1; i < a.length; i++) {
      expect(a[i] - a[i - 1], closeTo(1.0, 1e-9));
    }
  });

  test('tones 62 / 196 / 392 Hz pass Bring-up without drops', () {
    final p = plan('dt1_tones_62_196_392.mid', 'Bring-up');
    expect(p.totals.droppedGap + p.totals.droppedLimit, 0);
    expect(p.accepted.length, closeTo(5 * (61.735 + 195.998 + 391.995), 3));
  });

  test('988 Hz tone with Small SSTC: about 988 pulses per second', () {
    final p = plan('dt1_tone_988.mid', 'Small SSTC');
    expect(p.accepted.length, closeTo(5 * 987.77, 25));
  });
}

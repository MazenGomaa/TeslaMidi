import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tesla_midi/core/midi/smf_parser.dart';
import 'package:tesla_midi/core/profile/builtin_profiles.dart';
import 'package:tesla_midi/core/profile/song_settings.dart';
import 'package:tesla_midi/core/song_render.dart';
import 'package:tesla_midi/core/synth/range_fit.dart';
import 'package:tesla_midi/core/tunes/builtin_tunes.dart';

/// Golden stats (testing.md §2): pulses and drops by reason for each built-in
/// tune × each built-in pulse-train profile, at 48 kHz, with the default song
/// settings (as the app plays a newly opened song).
///
/// A difference fails the test. If the change is intended, review it, then
/// regenerate:  UPDATE_GOLDEN=1 flutter test test/golden
const goldenPath = 'test/golden/builtin_stats.json';

Map<String, Object> computeStats() {
  final out = <String, Object>{};
  for (final tune in builtInTunes) {
    final song = parseMidi(tune.bytes);
    for (final p in builtInProfiles) {
      // As the app plays it: default song settings (fit: shift the whole
      // song into the range, any key), every note at its own pitch.
      const fit = SongSettings();
      final music = fit.applyTo(p);
      final shift = fit.autoOctave
          ? bestShift(song, music, keyChange: fit.keyChange)
          : 0;
      final played = p.copyWith(
        music: music.copyWith(transpose: music.transpose + shift),
        builtIn: p.builtIn,
      );
      final pass = EventPass.run(song, played, 48000);
      final plan = RenderPlan.from(pass, p.effectiveSafety().settings);
      final t = plan.totals;
      out['${tune.id} × ${p.name}'] = {
        'events': pass.events.length,
        'sent': t.sent,
        'droppedGap': t.droppedGap,
        'droppedLimit': t.droppedLimit,
      };
    }
  }
  return out;
}

void main() {
  test('built-in tunes parse', () {
    for (final t in builtInTunes) {
      final s = parseMidi(t.bytes);
      expect(s.notes, isNotEmpty, reason: t.id);
    }
    expect(builtInTunes.map((t) => t.id), ['scale', 'melody_bass', 'chords']);
  });

  test('golden stats match $goldenPath', () {
    final actual = computeStats();
    final pretty = const JsonEncoder.withIndent('  ').convert(actual);
    final file = File(goldenPath);
    if (Platform.environment['UPDATE_GOLDEN'] == '1') {
      file.writeAsStringSync('$pretty\n');
      return;
    }
    expect(
      file.existsSync(),
      isTrue,
      reason: 'Missing $goldenPath; run with UPDATE_GOLDEN=1 once.',
    );
    final expected = jsonDecode(file.readAsStringSync());
    expect(jsonDecode(pretty), expected);
  });
}

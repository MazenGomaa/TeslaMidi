import 'package:flutter_test/flutter_test.dart';
import 'package:tesla_midi/core/generator/generator_settings.dart';
import 'package:tesla_midi/core/generator/generator_synth.dart';
import 'package:tesla_midi/core/live/live_synth.dart';
import 'package:tesla_midi/core/midi/smf_parser.dart';
import 'package:tesla_midi/core/profile/builtin_profiles.dart';
import 'package:tesla_midi/core/song_render.dart';
import 'package:tesla_midi/core/tunes/builtin_tunes.dart';

/// Output → Silence before playing (2026-10-18): 0.5 s minimum, up to 2 s,
/// exact zero for that long in every output path.
void main() {
  final profile = builtInProfiles.first;
  const rate = 48000;

  test('clamped to 0.5–2 s', () {
    expect(clampLeadIn(0), startSilence);
    expect(clampLeadIn(1), 1);
    expect(clampLeadIn(9), maxLeadIn);
  });

  test('file plan: first pulse after the lead-in', () {
    final song = parseMidi(builtInTunes.first.bytes);
    final pass = EventPass.run(song, profile, rate);
    final s = profile.effectiveSafety().settings;
    for (final lead in [0.5, 1.0, 2.0]) {
      final plan = RenderPlan.from(pass, s, leadIn: lead);
      expect(plan.songZero, lead);
      expect(plan.accepted.first, greaterThanOrEqualTo(lead));
    }
    // Never shorter than the safety minimum.
    expect(RenderPlan.from(pass, s, leadIn: 0.1).songZero, startSilence);
  });

  test('live and generator: exact zero for the whole lead-in', () {
    final live = LiveSynth(profile, rate, leadIn: 1.0)..noteOn(0, 57, 100);
    final g = GeneratorSynth(const GeneratorSettings(), rate, leadIn: 2.0);
    for (var i = 0; i < 200; i++) {
      final a = live.renderMono(480);
      final b = g.renderMono(480);
      final t = i * 0.01;
      if (t < 1.0 - 0.01) expect(a.every((v) => v == 0), isTrue);
      if (t < 2.0 - 0.01) expect(b.every((v) => v == 0), isTrue);
    }
    expect(live.renderMono(4800).any((v) => v != 0), isTrue);
    expect(g.renderMono(4800).any((v) => v != 0), isTrue);
  });
}

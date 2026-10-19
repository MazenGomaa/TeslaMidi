import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tesla_midi/core/live/live_synth.dart';
import 'package:tesla_midi/core/live/midi_stream.dart';
import 'package:tesla_midi/core/midi/smf_parser.dart';
import 'package:tesla_midi/core/profile/builtin_profiles.dart';
import 'package:tesla_midi/core/profile/profile.dart';
import 'package:tesla_midi/core/render/pulse_renderer.dart';
import 'package:tesla_midi/core/render/pulse_shape.dart';
import 'package:tesla_midi/core/safety/safety_settings.dart';
import 'package:tesla_midi/core/song_render.dart';
import 'package:tesla_midi/core/synth/music_settings.dart';

import '../../support/midi_builder.dart';

const rate = 48000;
const chunk = 480; // 10 ms
final bringUp = builtInProfiles.first;
final wideProfile = bringUp.copyWith(
  music: const MusicSettings(minFrequency: 10, maxFrequency: 5000),
  safety: const SafetySettings(maxBps: 2000),
);

/// Renders [seconds] in 10 ms chunks; [at] runs before the chunk that
/// starts at that output time (seconds, multiple of 10 ms).
Float32List run(
  LiveSynth s,
  double seconds, [
  Map<double, void Function()> at = const {},
]) {
  final n = (seconds * rate).round();
  final out = Float32List(n);
  for (var f = 0; f < n; f += chunk) {
    final t = f / rate;
    for (final e in at.entries) {
      if ((e.key - t).abs() < 1e-9) e.value();
    }
    out.setAll(f, s.renderMono(chunk));
  }
  return out;
}

int risingEdges(Float32List x, double threshold) {
  var n = 0;
  for (var i = 1; i < x.length; i++) {
    if (x[i] > threshold && x[i - 1] <= threshold) n++;
  }
  return n;
}

void main() {
  group('MIDI byte stream', () {
    test('note on/off, running status, velocity 0 = off', () {
      final p = MidiStreamParser();
      final m = p.add([0x90, 60, 100, 64, 90, 60, 0, 0x80, 64, 0]);
      expect(m, hasLength(4));
      expect((m[0] as LiveNoteOn).note, 60);
      expect((m[1] as LiveNoteOn).velocity, 90);
      expect(m[2], isA<LiveNoteOff>());
      expect((m[3] as LiveNoteOff).note, 64);
    });

    test('real-time bytes inside a message, SysEx skipped, split input', () {
      final p = MidiStreamParser();
      expect(p.add([0x91, 0xF8, 62]), isEmpty); // clock in the middle
      final a = p.add([0xFE, 70]); // active sensing, then the velocity
      expect((a.single as LiveNoteOn).channel, 1);
      final b = p.add([0xF0, 1, 2, 3, 0xF7, 0xB0, 64, 127]);
      final c = b.single as LiveControl;
      expect((c.controller, c.value), (64, 127));
    });

    test('pitch bend value is centred on 0', () {
      final p = MidiStreamParser();
      expect((p.add([0xE0, 0, 64]).single as LivePitchBend).value, 0);
      expect((p.add([0xE0, 127, 127]).single as LivePitchBend).value, 8191);
      expect((p.add([0xE0, 0, 0]).single as LivePitchBend).value, -8192);
    });
  });

  group('live synth', () {
    test('first 0.5 s is exact zero, even with a note held', () {
      final s = LiveSynth(wideProfile, rate)..noteOn(0, 69, 100);
      final x = run(s, 0.5);
      expect(x.every((v) => v == 0), isTrue);
    });

    test('a held A4 gives 440 pulses per second; release → exact zero', () {
      final s = LiveSynth(wideProfile, rate)..noteOn(0, 69, 100);
      run(s, 0.5);
      final x = run(s, 1.0);
      expect(risingEdges(x, 0.4), inInclusiveRange(439, 441));
      s.noteOff(0, 69);
      run(s, 0.01); // the last pulse's tail
      final y = run(s, 0.5);
      expect(y.every((v) => v == 0), isTrue);
    });

    test('live output equals the file path sample for sample', () {
      // Same notes through the file path…
      final t = TrackBuilder()
        ..noteOn(0, 0, 69, 100)
        ..noteOn(240, 0, 76, 100) // 0.25 s
        ..noteOff(240, 0, 76) // 0.5 s
        ..noteOff(240, 0, 69); // 0.75 s
      final song = parseMidi(
        smf(format: 0, division: 480, tracks: [t.build()]),
      );
      final p = wideProfile;
      final pass = EventPass.run(song, p, rate);
      final plan = RenderPlan.from(pass, p.effectiveSafety().settings);
      final tl = PlaybackTimeline(plan, PulseRenderer(p.shape, rate));
      final fileOut = Float32List(rate * 2);
      for (var f = 0; f < fileOut.length; f += 4800) {
        final c = tl.chunk(f, 4800);
        for (var i = 0; i < c.length ~/ 2 && f + i < fileOut.length; i++) {
          fileOut[f + i] = c[2 * i];
        }
      }
      // …and live, the song starting after the 0.5 s silence.
      final s = LiveSynth(p, rate);
      final liveOut = run(s, 2.0, {
        0.5: () => s.noteOn(0, 69, 100),
        0.75: () => s.noteOn(0, 76, 100),
        1.0: () => s.noteOff(0, 76),
        1.25: () => s.noteOff(0, 69),
      });
      expect(liveOut, fileOut);
    });

    test('every pulse goes through the safety engine', () {
      final p = wideProfile.copyWith(safety: const SafetySettings(maxBps: 100));
      final s = LiveSynth(p, rate)..noteOn(0, 81, 100); // 880 Hz
      final x = run(s, 2.5); // 0.5 s silence + 2 s
      final edges = risingEdges(x, 0.4);
      expect(edges, lessThanOrEqualTo(100 * 2 + p.safety.bucketSize + 1));
      expect(s.counters.droppedLimit, greaterThan(0));
      expect(s.counters.sent, edges);
    });

    test('sustain pedal holds released notes until pedal up', () {
      final s = LiveSynth(wideProfile, rate);
      run(s, 0.5);
      s
        ..sustain(0, true)
        ..noteOn(0, 69, 100)
        ..noteOff(0, 69);
      expect(risingEdges(run(s, 0.5), 0.4), greaterThan(200));
      s.sustain(0, false);
      run(s, 0.01);
      expect(run(s, 0.2).every((v) => v == 0), isTrue);
    });

    test('voice choice follows the profile (highest of two with 1 voice)', () {
      final s = LiveSynth(wideProfile, rate);
      run(s, 0.5);
      s
        ..noteOn(0, 60, 100)
        ..noteOn(0, 72, 100);
      expect(s.sounding.map((n) => n.note), [72]);
    });

    test('inverted polarity negates pulses; silence stays +0.0', () {
      final a = LiveSynth(wideProfile, rate)..noteOn(0, 69, 100);
      final b = LiveSynth(wideProfile, rate, polarity: OutputPolarity.inverted)
        ..noteOn(0, 69, 100);
      final x = run(a, 0.6), y = run(b, 0.6);
      for (var i = 0; i < x.length; i++) {
        expect(y[i], x[i] == 0 ? 0 : -x[i]);
      }
    });

    test('a profile change carries the safety state: no burst after it', () {
      final tight = wideProfile.copyWith(
        safety: const SafetySettings(maxBps: 200),
      );
      final s = LiveSynth(tight, rate)..noteOn(0, 81, 100);
      run(s, 1.5); // bucket drained by 880 Hz against 200 BPS
      final loose = wideProfile.copyWith(
        safety: const SafetySettings(maxBps: 400),
      );
      s.setProfile(loose);
      final x = run(s, 0.02);
      // A fresh engine would allow a full bucket (8) at once.
      expect(risingEdges(x, 0.4), lessThanOrEqualTo(10));
      expect(s.profile, same(loose));
    });

    test('a polarity or profile change never re-shapes a pulse that is '
        'still sounding (review H3)', () {
      // A note with a pulse that crosses a chunk edge (440 Hz never does:
      // its pulses line up with the 10 ms chunks).
      var note = 70;
      var edge = -1;
      late Float32List ref;
      for (; note < 80 && edge < 0; note++) {
        ref = run(LiveSynth(wideProfile, rate)..noteOn(0, note, 100), 1.0);
        for (var f = chunk; f < ref.length; f += chunk) {
          if (ref[f - 1] != 0 && ref[f] != 0) {
            edge = f;
            break;
          }
        }
      }
      note--;
      expect(edge, greaterThan(0), reason: 'no pulse crosses a chunk edge');
      var end = edge;
      while (ref[end] != 0) {
        end++;
      }
      final wider = wideProfile.copyWith(
        shape: PulseShape(width: PulseShape.defaultWidth * 2),
      );
      for (final change in <void Function(LiveSynth)>[
        (s) => s.polarity = OutputPolarity.inverted,
        (s) => s.setProfile(wider),
      ]) {
        final s = LiveSynth(wideProfile, rate)..noteOn(0, note, 100);
        final out = run(s, 1.0, {edge / rate: () => change(s)});
        // The pulse in flight ends exactly as it started: same shape, same
        // sign, so it still sums to zero (no DC, no extra edge).
        for (var i = edge; i < end; i++) {
          expect(out[i], ref[i], reason: 'sample $i');
        }
      }
    });

    test('a profile change retunes held notes (new transpose at once)', () {
      final s = LiveSynth(wideProfile, rate)..noteOn(0, 69, 100);
      run(s, 0.6);
      expect(s.sounding.single.frequency, closeTo(440, 1e-9));
      s.setProfile(
        wideProfile.copyWith(music: wideProfile.music.copyWith(transpose: 12)),
      );
      expect(s.sounding.single.frequency, closeTo(880, 1e-9));
    });

    test('arpeggio (M15): one voice steps through a held chord every 30 ms, '
        'no double pulse', () {
      final arp = wideProfile.copyWith(
        music: wideProfile.music.copyWith(priority: VoicePriority.arpeggio),
      );
      final s = LiveSynth(arp, rate)
        ..noteOn(0, 60, 100)
        ..noteOn(0, 64, 100)
        ..noteOn(0, 67, 100);
      final seen = <int>{};
      final out = <double>[];
      for (var f = 0; f < rate; f += chunk) {
        out.addAll(s.renderMono(chunk));
        if (f > rate ~/ 2) seen.add(s.sounding.single.note);
      }
      expect(seen, {60, 64, 67});
      // Rising edges: intervals between the shortest and longest period.
      final x = Float32List.fromList(out);
      final edges = <int>[];
      for (var i = 1; i < x.length; i++) {
        if (x[i] > 0.4 && x[i - 1] <= 0.4) edges.add(i);
      }
      final shortest = rate / 392.0, longest = rate / 261.6;
      for (var i = 1; i < edges.length; i++) {
        final d = edges[i] - edges[i - 1];
        expect(d, greaterThan(shortest - 2), reason: 'edge $i');
        expect(d, lessThan(longest + 2), reason: 'edge $i');
      }
    });

    test('stereo output is the same signal on both channels', () {
      final s = LiveSynth(wideProfile, rate)..noteOn(0, 69, 100);
      run(s, 0.5);
      final st = s.renderStereo(4800);
      for (var i = 0; i < st.length; i += 2) {
        expect(st[i], st[i + 1]);
      }
    });

    test('all notes off silences at once', () {
      final s = LiveSynth(wideProfile, rate)
        ..noteOn(0, 69, 100)
        ..noteOn(0, 72, 100);
      run(s, 0.7);
      s.handle(const LiveControl(0, 123, 0));
      run(s, 0.01);
      expect(run(s, 0.2).every((v) => v == 0), isTrue);
      expect(s.sounding, isEmpty);
    });
  });

  test('profiles stay usable for live (sanity)', () {
    for (final Profile p in builtInProfiles) {
      final s = LiveSynth(p, rate)..noteOn(0, 60, 100);
      expect(() => run(s, 0.7), returnsNormally);
    }
  });
}

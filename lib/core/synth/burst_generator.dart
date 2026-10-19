/// Notes → voices → burst times (signal-design.md §2).
///
/// Each voice is a phase accumulator in double precision. A burst is emitted
/// each time the phase wraps, at the exact (fractional) wrap time. Nothing is
/// summed: the output is a list of times.
library;

import 'dart:math' as math;

import '../midi/midi_song.dart';
import 'music_settings.dart';
import 'note_mapper.dart';
import 'voice_choice.dart';

/// One burst wanted by one voice, before merging.
class Burst {
  final double time;
  final int note;
  final int channel;
  final int velocity;
  const Burst(this.time, this.note, this.channel, this.velocity);
}

class _Instance implements HeldNote {
  @override
  final int id;
  @override
  final int channel;
  @override
  final int note;
  final int velocity;
  @override
  final double start;
  double release;
  final int track;

  _Instance(
    this.id,
    this.channel,
    this.note,
    this.velocity,
    this.start,
    this.release,
    this.track,
  );
}

class _Voice {
  double frequency;

  /// Velocity density accumulator: a burst is sent when it reaches 1.
  double density = 1.0;

  /// Next burst time = anchor + count / frequency. Recomputing from an anchor
  /// avoids accumulating rounding error over long notes.
  double anchor;
  int count = 0;
  _Voice(this.frequency, this.anchor);

  /// Takes over from [old] at [t] (old's next burst is at or after [t]),
  /// keeping its phase: the interval from old's last burst to the first new
  /// burst lies between the two periods.
  _Voice.continuing(_Voice old, double t, this.frequency)
    : anchor = t + (old.next - t) * old.frequency / frequency;

  double get next => anchor + count / frequency;

  /// Changes frequency at [t] without resetting phase.
  void retune(double t, double newFrequency) {
    if (newFrequency == frequency) return;
    final remainingCycles = (next - t) * frequency; // in (0, 1]
    anchor = t + remainingCycles / newFrequency;
    count = 0;
    frequency = newFrequency;
  }
}

/// [step]: an arpeggio step (only with [VoicePriority.arpeggio]).
enum _Kind { release, start, bend, bendRange, step }

class _Point {
  final double time;
  final _Kind kind;
  final int order;
  final _Instance? instance;
  final ChannelEvent? event;
  _Point(this.time, this.kind, this.order, {this.instance, this.event});
}

/// One note holding one voice from [start] to [end] (playback seconds), at
/// [frequency] (after transpose and channel octave). For the note view.
class VoiceSegment {
  final int note;
  final int channel;
  final double start;
  final double end;
  final double frequency;

  /// File track of the note (colour by track, long-press info).
  final int track;
  const VoiceSegment(
    this.note,
    this.channel,
    this.start,
    this.end,
    this.frequency, {
    this.track = 0,
  });
}

/// Bursts plus the voice segments that produced them.
class Generated {
  final List<Burst> bursts;

  /// Sorted by start.
  final List<VoiceSegment> segments;
  const Generated(this.bursts, this.segments);
}

/// Generates burst times for [song] with [settings]. Output is sorted by time
/// (ties: in voice-processing order).
List<Burst> generateBursts(MidiSong song, MusicSettings settings) =>
    generate(song, settings).bursts;

/// [generateBursts] plus who held each voice when.
Generated generate(MidiSong song, MusicSettings settings) {
  final points = _points(song, settings);
  final out = <Burst>[];
  final voiced = <VoiceSegment>[];
  _run(points, settings, out, voiced);
  // Stable: List.sort is not, and ties must stay in voice-processing order
  // (which note a merged event reports).
  final order = List<int>.generate(out.length, (i) => i)
    ..sort((i, j) {
      final c = out[i].time.compareTo(out[j].time);
      return c != 0 ? c : i.compareTo(j);
    });
  final sorted = [for (final i in order) out[i]];
  out
    ..clear()
    ..addAll(sorted);
  voiced.sort((a, b) => a.start.compareTo(b.start));
  return Generated(out, voiced);
}

List<_Point> _points(MidiSong song, MusicSettings settings) {
  final instances = _instances(song, settings);
  final points = <_Point>[];
  var order = 0;
  for (final i in instances) {
    points.add(_Point(i.start, _Kind.start, order++, instance: i));
    points.add(_Point(i.release, _Kind.release, order++, instance: i));
  }
  if (settings.pitchBend) {
    for (final e in song.channelEvents) {
      if (!settings.audible(e.channel)) continue;
      final t = e.time / settings.tempo;
      if (e is PitchBendEvent) {
        points.add(_Point(t, _Kind.bend, order++, event: e));
      } else if (e is BendRangeEvent) {
        points.add(_Point(t, _Kind.bendRange, order++, event: e));
      }
    }
  }
  if (settings.priority == VoicePriority.arpeggio && instances.isNotEmpty) {
    // The 30 ms step grid over the notes' span: the voices are chosen again
    // at every step (same grid as live mode: playback time).
    var end = 0.0;
    for (final i in instances) {
      if (i.release > end) end = i.release;
    }
    const st = MusicSettings.arpeggioStep;
    for (var k = (instances.first.start / st).ceil(); k * st < end; k++) {
      points.add(_Point(k * st, _Kind.step, order++));
    }
  }
  // At equal times: releases first, then starts, then controller changes,
  // then arpeggio steps.
  points.sort((a, b) {
    final c = a.time.compareTo(b.time);
    if (c != 0) return c;
    final k = a.kind.index.compareTo(b.kind.index);
    return k != 0 ? k : a.order.compareTo(b.order);
  });
  return points;
}

/// Plays [points]: allocates voices, emits bursts into [out] and records
/// who held each voice when in [voiced].
void _run(
  List<_Point> points,
  MusicSettings settings,
  List<Burst> out,
  List<VoiceSegment> voiced,
) {
  final bendRaw = List<int>.filled(16, 0);
  final bendRange = List<double>.filled(16, 2);
  double bendOf(int ch) =>
      settings.pitchBend ? bendSemitones(bendRaw[ch], bendRange[ch]) : 0;

  // Every note at its own pitch: never folded or dropped for the range.
  double freqOf(_Instance i) => noteFrequency(
    i.note,
    transpose: settings.transpose,
    bend: bendOf(i.channel),
  );

  final held = <_Instance>[];
  final voices = <_Instance, _Voice>{};
  final freed = <_Voice>[];
  final since = <_Instance, double>{};
  void close(_Instance inst, double end, _Voice v) {
    final s = since.remove(inst);
    if (s != null && end > s) {
      voiced.add(
        VoiceSegment(
          inst.note,
          inst.channel,
          s,
          end,
          v.frequency,
          track: inst.track,
        ),
      );
    }
  }

  var p = 0;
  while (p < points.length) {
    final t = points[p].time;
    final touchedChannels = <int>{};
    for (; p < points.length && points[p].time == t; p++) {
      final pt = points[p];
      switch (pt.kind) {
        case _Kind.release:
          held.remove(pt.instance);
        case _Kind.start:
          held.add(pt.instance!);
        case _Kind.bend:
          final e = pt.event! as PitchBendEvent;
          bendRaw[e.channel] = e.value;
          touchedChannels.add(e.channel);
        case _Kind.bendRange:
          final e = pt.event! as BendRangeEvent;
          bendRange[e.channel] = e.semitones;
          touchedChannels.add(e.channel);
        case _Kind.step:
          break; // only re-chooses the voices below
      }
    }

    // Allocate voices. A voice that loses its note keeps its pending burst
    // time; a note taking over before that time continues its phase instead
    // of firing at once (no double pulse at a note change).
    final chosen = chooseVoices(
      held,
      settings.polyphony,
      settings.priority,
      lead: settings.leadChannel,
      step: arpeggioStepAt(t),
    );
    voices.removeWhere((inst, v) {
      if (chosen.contains(inst)) return false;
      close(inst, t, v);
      freed.add(v);
      return true;
    });
    freed.removeWhere((v) => v.next < t);
    for (final inst in chosen) {
      final v = voices[inst];
      if (v == null) {
        since[inst] = t;
        final f = freqOf(inst);
        voices[inst] = freed.isEmpty
            ? _Voice(f, t) // first burst at t
            : _Voice.continuing(freed.removeLast(), t, f);
      } else if (touchedChannels.contains(inst.channel)) {
        // A bend starts a new segment, so each one has one frequency.
        close(inst, t, v);
        since[inst] = t;
        v.retune(t, freqOf(inst));
      }
    }

    // Emit bursts in [t, next point).
    final end = p < points.length ? points[p].time : t;
    for (final entry in voices.entries) {
      final inst = entry.key, v = entry.value;
      final share =
          (settings.velocity == VelocityMode.density
              ? inst.velocity / 127
              : 1.0) *
          settings.levelOf(inst.channel);
      while (v.next < end) {
        if (v.density >= 1) {
          out.add(Burst(v.next, inst.note, inst.channel, inst.velocity));
          v.density -= 1;
        }
        v.density += share;
        v.count++;
      }
    }
  }

  final last = points.isEmpty ? 0.0 : points.last.time;
  for (final e in voices.entries.toList()) {
    close(e.key, last, e.value);
  }
}

List<_Instance> _instances(MidiSong song, MusicSettings settings) {
  // Sustain events per channel, in time order.
  final sustain = <int, List<SustainEvent>>{};
  for (final e in song.channelEvents.whereType<SustainEvent>()) {
    (sustain[e.channel] ??= []).add(e);
  }

  double releaseTime(NoteSpan n) {
    if (n.endKind == NoteEndKind.allSoundOff ||
        n.endKind == NoteEndKind.endOfTrack) {
      return n.end;
    }
    final list = sustain[n.channel];
    if (list == null) return n.end;
    var down = false;
    for (final e in list) {
      if (e.time <= n.end) {
        down = e.down;
      } else if (down && !e.down) {
        return e.time; // pedal up after the note-off
      }
    }
    return down ? math.max(n.end, song.duration) : n.end;
  }

  final result = <_Instance>[];
  final lastByKey = <int, _Instance>{};
  var id = 0;
  for (final n in song.notes) {
    if (!settings.noteAudible(n.channel, n.track)) continue;
    if (settings.levelOf(n.channel) <= 0) continue; // level 0 = silent
    if (n.end <= n.start) continue;
    final inst = _Instance(
      id++,
      n.channel,
      (n.note + 12 * settings.octaveOf(n.channel)).clamp(0, 127),
      n.velocity,
      n.start / settings.tempo,
      releaseTime(n) / settings.tempo,
      n.track,
    );
    // Re-striking the same pitch on the same channel ends the previous
    // instance (no doubled voice for one key).
    final key = n.channel * 128 + inst.note;
    final prev = lastByKey[key];
    if (prev != null && prev.release > inst.start) prev.release = inst.start;
    lastByKey[key] = inst;
    result.add(inst);
  }
  result.removeWhere((i) => i.release <= i.start);
  return result;
}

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

/// One burst wanted by one voice, before merging.
class Burst {
  final double time;
  final int note;
  final int channel;
  final int velocity;
  const Burst(this.time, this.note, this.channel, this.velocity);
}

class _Instance {
  final int id;
  final int channel;
  final int note;
  final int velocity;
  final double start;
  double release;

  /// Octave shift fixed at note start (fold), or null if dropped.
  int? octaveShift;

  _Instance(
    this.id,
    this.channel,
    this.note,
    this.velocity,
    this.start,
    this.release,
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

enum _Kind { release, start, bend, bendRange }

class _Point {
  final double time;
  final _Kind kind;
  final int order;
  final _Instance? instance;
  final ChannelEvent? event;
  _Point(this.time, this.kind, this.order, {this.instance, this.event});
}

/// Generates burst times for [song] with [settings]. Output is sorted by time
/// (ties: in voice-processing order).
List<Burst> generateBursts(MidiSong song, MusicSettings settings) {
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
  // At equal times: releases first, then starts, then controller changes.
  points.sort((a, b) {
    final c = a.time.compareTo(b.time);
    if (c != 0) return c;
    final k = a.kind.index.compareTo(b.kind.index);
    return k != 0 ? k : a.order.compareTo(b.order);
  });

  final bendRaw = List<int>.filled(16, 0);
  final bendRange = List<double>.filled(16, 2);
  double bendOf(int ch) =>
      settings.pitchBend ? bendSemitones(bendRaw[ch], bendRange[ch]) : 0;

  double freqOf(_Instance i) =>
      noteFrequency(
        i.note,
        transpose: settings.transpose,
        bend: bendOf(i.channel),
      ) *
      math.pow(2, i.octaveShift!).toDouble();

  final held = <_Instance>[];
  final voices = <_Instance, _Voice>{};
  final freed = <_Voice>[];
  final out = <Burst>[];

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
          final i = pt.instance!;
          final base = noteFrequency(
            i.note,
            transpose: settings.transpose,
            bend: bendOf(i.channel),
          );
          i.octaveShift = octaveShiftIntoRange(
            base,
            settings.minFrequency,
            settings.maxFrequency,
            settings.rangeMode,
          );
          if (i.octaveShift != null) held.add(i);
        case _Kind.bend:
          final e = pt.event! as PitchBendEvent;
          bendRaw[e.channel] = e.value;
          touchedChannels.add(e.channel);
        case _Kind.bendRange:
          final e = pt.event! as BendRangeEvent;
          bendRange[e.channel] = e.semitones;
          touchedChannels.add(e.channel);
      }
    }

    // Allocate voices. A voice that loses its note keeps its pending burst
    // time; a note taking over before that time continues its phase instead
    // of firing at once (no double pulse at a note change).
    final chosen = _choose(held, settings.polyphony, settings.priority);
    voices.removeWhere((inst, v) {
      if (chosen.contains(inst)) return false;
      freed.add(v);
      return true;
    });
    freed.removeWhere((v) => v.next < t);
    for (final inst in chosen) {
      final v = voices[inst];
      if (v == null) {
        final f = freqOf(inst);
        voices[inst] = freed.isEmpty
            ? _Voice(f, t) // first burst at t
            : _Voice.continuing(freed.removeLast(), t, f);
      } else if (touchedChannels.contains(inst.channel)) {
        v.retune(t, freqOf(inst));
      }
    }

    // Emit bursts in [t, next point).
    final end = p < points.length ? points[p].time : t;
    for (final entry in voices.entries) {
      final inst = entry.key, v = entry.value;
      final share = settings.velocity == VelocityMode.density
          ? inst.velocity / 127
          : 1.0;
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

  out.sort((a, b) => a.time.compareTo(b.time));
  return out;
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
    if (!settings.audible(n.channel)) continue;
    if (n.end <= n.start) continue;
    final inst = _Instance(
      id++,
      n.channel,
      n.note,
      n.velocity,
      n.start / settings.tempo,
      releaseTime(n) / settings.tempo,
    );
    // Re-striking the same pitch on the same channel ends the previous
    // instance (no doubled voice for one key).
    final key = n.channel * 128 + n.note;
    final prev = lastByKey[key];
    if (prev != null && prev.release > inst.start) prev.release = inst.start;
    lastByKey[key] = inst;
    result.add(inst);
  }
  result.removeWhere((i) => i.release <= i.start);
  return result;
}

List<_Instance> _choose(List<_Instance> held, int n, VoicePriority priority) {
  if (held.length <= n) return held.toList();
  int newestFirst(_Instance a, _Instance b) {
    final c = b.start.compareTo(a.start);
    return c != 0 ? c : b.id.compareTo(a.id);
  }

  final sorted = held.toList();
  switch (priority) {
    case VoicePriority.highest:
      sorted.sort((a, b) {
        final c = b.note.compareTo(a.note);
        return c != 0 ? c : newestFirst(a, b);
      });
      return sorted.take(n).toList();
    case VoicePriority.lowest:
      sorted.sort((a, b) {
        final c = a.note.compareTo(b.note);
        return c != 0 ? c : newestFirst(a, b);
      });
      return sorted.take(n).toList();
    case VoicePriority.newest:
      sorted.sort(newestFirst);
      return sorted.take(n).toList();
    case VoicePriority.outer:
      sorted.sort((a, b) {
        final c = b.note.compareTo(a.note);
        return c != 0 ? c : newestFirst(a, b);
      });
      final picked = <_Instance>[sorted.first];
      if (n >= 2) picked.add(sorted.last);
      final rest = sorted.sublist(1, sorted.length - 1)..sort(newestFirst);
      picked.addAll(rest.take(n - picked.length));
      return picked;
  }
}

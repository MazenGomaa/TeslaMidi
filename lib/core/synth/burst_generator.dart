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

/// Melody focus (2026-10-15): with one voice, a lower note that only fills
/// a short rest between two melody notes is skipped, so the rest stays a
/// rest. Shorter than this…
const melodyGapMax = 0.3; // seconds of playback time

/// …and at least this many semitones below the melody notes on both sides.
/// Both values are tuned on the user's songs (Soviet March: accompaniment
/// A3s between melody notes), UNVERIFIED as general rules.
const melodyGapInterval = 5;

/// One note holding one voice from [start] to [end] (playback seconds), at
/// [frequency] (after transpose, channel octave and folding). For the note
/// view.
class VoiceSegment {
  final int note;
  final int channel;
  final double start;
  final double end;
  final double frequency;
  const VoiceSegment(
    this.note,
    this.channel,
    this.start,
    this.end,
    this.frequency,
  );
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
  var mutes = const <_Mute>[];
  if (settings.melodyFocus && settings.polyphony == 1) {
    // First pass: who holds the voice when. Second pass: without fill-ins.
    mutes = _fillInMutes(_run(points, settings, const [], null, null));
  }
  final out = <Burst>[];
  final voiced = <VoiceSegment>[];
  _run(points, settings, mutes, out, voiced);
  out.sort((a, b) => a.time.compareTo(b.time));
  voiced.sort((a, b) => a.start.compareTo(b.start));
  return Generated(out, voiced);
}

/// Notes at or below [ceiling] may not take the voice in [start, end).
class _Mute {
  final double start;
  final double end;
  final int ceiling;
  const _Mute(this.start, this.end, this.ceiling);
}

/// From [start] on, [instance] holds the (single) voice; null = silent.
class _Segment {
  final double start;
  final _Instance? instance;
  const _Segment(this.start, this.instance);
}

List<_Mute> _fillInMutes(List<_Segment> segs) {
  final mutes = <_Mute>[];
  for (var a = 0; a < segs.length - 1; a++) {
    final top = segs[a].instance;
    if (top == null) continue;
    final gapStart = segs[a + 1].start;
    int? lowMax;
    for (var b = a + 1; b < segs.length; b++) {
      if (segs[b].start - gapStart >= melodyGapMax) break;
      final inst = segs[b].instance;
      if (inst == null) continue;
      // A note well above the fill-in so far closes the gap: the next
      // melody note.
      if (lowMax != null && inst.note - lowMax >= melodyGapInterval) {
        mutes.add(_Mute(gapStart, segs[b].start, lowMax));
        break;
      }
      // Otherwise a note well below the melody note before is a fill-in.
      if (inst.note <= top.note - melodyGapInterval) {
        lowMax = lowMax == null ? inst.note : math.max(lowMax, inst.note);
        continue;
      }
      break;
    }
  }
  mutes.sort((x, y) => x.start.compareTo(y.start));
  return mutes;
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
  // At equal times: releases first, then starts, then controller changes.
  points.sort((a, b) {
    final c = a.time.compareTo(b.time);
    if (c != 0) return c;
    final k = a.kind.index.compareTo(b.kind.index);
    return k != 0 ? k : a.order.compareTo(b.order);
  });
  return points;
}

/// Plays [points]: allocates voices (skipping [mutes]) and, when [out] is
/// given, emits bursts into it. Returns who held the first voice when.
List<_Segment> _run(
  List<_Point> points,
  MusicSettings settings,
  List<_Mute> mutes,
  List<Burst>? out,
  List<VoiceSegment>? voiced,
) {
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
  final segments = <_Segment>[];
  final since = <_Instance, double>{};
  void close(_Instance inst, double end, _Voice v) {
    final s = since.remove(inst);
    if (voiced != null && s != null && end > s) {
      voiced.add(VoiceSegment(inst.note, inst.channel, s, end, v.frequency));
    }
  }

  var m = 0; // first mute that may still apply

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
    // Mutes are sorted by start; nested ones may overlap: take the highest
    // ceiling of those active at t.
    while (m < mutes.length && mutes[m].end <= t) {
      m++;
    }
    int? ceiling;
    for (var k = m; k < mutes.length && mutes[k].start <= t; k++) {
      final mu = mutes[k];
      if (mu.end > t && (ceiling == null || mu.ceiling > ceiling)) {
        ceiling = mu.ceiling;
      }
    }
    final eligible = ceiling == null
        ? held
        : held.where((i) => i.note > ceiling!).toList();
    final chosen = _choose(
      eligible,
      settings.polyphony,
      settings.priority,
      settings.leadChannel,
    );
    final first = chosen.isEmpty ? null : chosen.first;
    if (segments.isEmpty || segments.last.instance != first) {
      segments.add(_Segment(t, first));
    }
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
          out?.add(Burst(v.next, inst.note, inst.channel, inst.velocity));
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
  return segments;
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
    if (settings.levelOf(n.channel) <= 0) continue; // level 0 = silent
    if (n.end <= n.start) continue;
    final inst = _Instance(
      id++,
      n.channel,
      (n.note + 12 * settings.octaveOf(n.channel)).clamp(0, 127),
      n.velocity,
      n.start / settings.tempo,
      releaseTime(n) / settings.tempo,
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

List<_Instance> _choose(
  List<_Instance> held,
  int n,
  VoicePriority priority,
  int? lead,
) {
  if (held.length <= n) return held.toList();
  if (lead != null) {
    // The lead channel's highest note takes voice 1; the rest share the
    // other voices by the normal priority.
    _Instance? top;
    for (final i in held) {
      if (i.channel == lead && (top == null || i.note > top.note)) top = i;
    }
    if (top != null) {
      final rest = held.where((i) => i != top).toList();
      return [top, if (n > 1) ..._choose(rest, n - 1, priority, null)];
    }
  }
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

/// Minimal Standard MIDI File writer (format 0) for the built-in tunes.
library;

import 'dart:typed_data';

/// A note for [writeSmf]: times in beats (quarter notes).
class TuneNote {
  final double start;
  final double length;
  final int note;
  final int channel;
  final int velocity;
  const TuneNote(
    this.start,
    this.length,
    this.note, {
    this.channel = 0,
    this.velocity = 100,
  });
}

/// Writes a format-0 file at [bpm] with 480 ticks per quarter note.
/// [trackName] goes into a track-name meta event.
Uint8List writeSmf(
  List<TuneNote> notes, {
  double bpm = 120,
  String? trackName,
  int ticksPerQuarter = 480,
}) {
  final events = <(int tick, int order, List<int> bytes)>[];
  for (final n in notes) {
    final on = (n.start * ticksPerQuarter).round();
    final off = ((n.start + n.length) * ticksPerQuarter).round();
    // Note-offs sort before note-ons at the same tick (order: 0 before 1).
    events.add((off, 0, [0x80 | n.channel, n.note, 64]));
    events.add((on, 1, [0x90 | n.channel, n.note, n.velocity]));
  }
  events.sort((a, b) {
    final c = a.$1.compareTo(b.$1);
    return c != 0 ? c : a.$2.compareTo(b.$2);
  });

  final body = <int>[];
  if (trackName != null) {
    final name = trackName.codeUnits;
    body.addAll([0x00, 0xFF, 0x03, ..._vlq(name.length), ...name]);
  }
  final us = (60e6 / bpm).round();
  body.addAll([
    0x00,
    0xFF,
    0x51,
    0x03,
    us >> 16 & 0xFF,
    us >> 8 & 0xFF,
    us & 0xFF,
  ]);
  var last = 0;
  for (final (tick, _, bytes) in events) {
    body.addAll(_vlq(tick - last));
    body.addAll(bytes);
    last = tick;
  }
  body.addAll([0x00, 0xFF, 0x2F, 0x00]);

  return Uint8List.fromList([
    ...'MThd'.codeUnits,
    0,
    0,
    0,
    6,
    0,
    0,
    0,
    1,
    ticksPerQuarter >> 8,
    ticksPerQuarter & 0xFF,
    ...'MTrk'.codeUnits,
    ..._u32(body.length),
    ...body,
  ]);
}

List<int> _u32(int v) => [
  v >> 24 & 0xFF,
  v >> 16 & 0xFF,
  v >> 8 & 0xFF,
  v & 0xFF,
];

List<int> _vlq(int value) {
  final out = <int>[value & 0x7F];
  value >>= 7;
  while (value > 0) {
    out.insert(0, (value & 0x7F) | 0x80);
    value >>= 7;
  }
  return out;
}

/// Standard MIDI File parser: format 0/1, RIFF .rmi wrapper.
///
/// Never throws anything but [MidiParseException] for bad input
/// (architecture.md §1: error message, never a crash).
library;

import 'dart:collection';
import 'dart:typed_data';

import 'midi_song.dart';

/// Maximum accepted file size. Real MIDI files are far smaller.
const int maxMidiFileBytes = 16 * 1024 * 1024;

MidiSong parseMidi(Uint8List bytes) {
  if (bytes.length > maxMidiFileBytes) {
    throw const MidiParseException('File is too large to be a MIDI file.');
  }
  try {
    return _Parser(_unwrapRiff(bytes)).parse();
  } on MidiParseException {
    rethrow;
  } on RangeError {
    throw const MidiParseException('The file is truncated.');
  } catch (e) {
    // Defensive: any other failure is reported as a malformed file.
    throw MidiParseException('The file is malformed ($e).');
  }
}

bool _tag(Uint8List b, int at, String tag) {
  if (at + 4 > b.length) return false;
  for (var i = 0; i < 4; i++) {
    if (b[at + i] != tag.codeUnitAt(i)) return false;
  }
  return true;
}

int _le32(Uint8List b, int at) =>
    b[at] | (b[at + 1] << 8) | (b[at + 2] << 16) | (b[at + 3] << 24);

Uint8List _unwrapRiff(Uint8List b) {
  if (!_tag(b, 0, 'RIFF')) return b;
  if (!_tag(b, 8, 'RMID')) {
    throw const MidiParseException('RIFF file is not an RMID (.rmi) file.');
  }
  var pos = 12;
  while (pos + 8 <= b.length) {
    final size = _le32(b, pos + 4);
    if (_tag(b, pos, 'data')) {
      if (pos + 8 + size > b.length) {
        throw const MidiParseException('The file is truncated.');
      }
      return Uint8List.sublistView(b, pos + 8, pos + 8 + size);
    }
    pos += 8 + size + (size & 1);
  }
  throw const MidiParseException('RIFF (.rmi) file has no MIDI data chunk.');
}

/// A channel or tempo event at an absolute tick, before tick → seconds.
class _RawEvent {
  final int tick;
  final int track;
  final int order; // position in the file, for stable sorting
  final int status; // 0x80..0xEF, or 0xFF51 for tempo
  final int a;
  final int b;
  const _RawEvent(
    this.tick,
    this.track,
    this.order,
    this.status,
    this.a,
    this.b,
  );
}

class _Parser {
  final Uint8List b;
  int pos = 0;
  _Parser(this.b);

  int _u8() {
    if (pos >= b.length) {
      throw const MidiParseException('The file is truncated.');
    }
    return b[pos++];
  }

  int _u16() => (_u8() << 8) | _u8();
  int _u32() => (_u16() << 16) | _u16();

  int _vlq(int end) {
    var v = 0;
    for (var i = 0; i < 4; i++) {
      if (pos >= end) throw const MidiParseException('The file is truncated.');
      final c = b[pos++];
      v = (v << 7) | (c & 0x7F);
      if (c & 0x80 == 0) return v;
    }
    throw const MidiParseException('Malformed variable-length number.');
  }

  MidiSong parse() {
    if (!_tag(b, 0, 'MThd')) {
      throw const MidiParseException('This is not a MIDI file.');
    }
    pos = 4;
    final headerLen = _u32();
    if (headerLen < 6) throw const MidiParseException('Malformed MIDI header.');
    final headerEnd = pos + headerLen;
    final format = _u16();
    final ntrks = _u16();
    final division = _u16();
    pos = headerEnd;
    if (format == 2) {
      throw const MidiParseException(
        'MIDI format 2 (independent sequences) is not supported.',
      );
    }
    if (format > 2) {
      throw MidiParseException('Unknown MIDI format $format.');
    }
    if (division & 0x8000 != 0) {
      throw const MidiParseException(
        'SMPTE time division is not supported (only ticks per quarter note).',
      );
    }
    if (division == 0) {
      throw const MidiParseException(
        'Invalid time division (0 ticks per quarter).',
      );
    }
    if (ntrks == 0) throw const MidiParseException('The file has no tracks.');

    final events = <_RawEvent>[];
    final trackNames = List<String?>.filled(ntrks, null);
    final trackEndTicks = <int>[];
    var order = 0;
    var track = 0;
    while (track < ntrks) {
      if (pos + 8 > b.length) {
        throw MidiParseException(
          'The file is truncated: $ntrks tracks declared, $track found.',
        );
      }
      final isTrack = _tag(b, pos, 'MTrk');
      pos += 4;
      final len = _u32();
      final end = pos + len;
      if (end > b.length) {
        throw const MidiParseException('The file is truncated.');
      }
      if (!isTrack) {
        pos = end; // unknown chunk: skip
        continue;
      }
      var tick = 0;
      int? running;
      while (pos < end) {
        tick += _vlq(end);
        if (pos >= end) {
          throw const MidiParseException('The file is truncated.');
        }
        var status = b[pos];
        if (status & 0x80 != 0) {
          pos++;
        } else {
          if (running == null) {
            throw const MidiParseException(
              'Malformed track: data byte without running status.',
            );
          }
          status = running;
        }
        if (status == 0xFF) {
          running = null;
          final type = _u8();
          final mlen = _vlq(end);
          if (pos + mlen > end) {
            throw const MidiParseException('The file is truncated.');
          }
          if (type == 0x2F) {
            pos += mlen;
            break; // End Of Track
          }
          if (type == 0x51 && mlen == 3) {
            final us = (b[pos] << 16) | (b[pos + 1] << 8) | b[pos + 2];
            if (us > 0) {
              events.add(_RawEvent(tick, track, order++, 0xFF51, us, 0));
            }
          } else if (type == 0x03 && trackNames[track] == null) {
            trackNames[track] = String.fromCharCodes(
              b.sublist(pos, pos + mlen).where((c) => c >= 0x20 && c < 0x7F),
            );
          }
          pos += mlen;
        } else if (status == 0xF0 || status == 0xF7) {
          running = null;
          final slen = _vlq(end);
          if (pos + slen > end) {
            throw const MidiParseException('The file is truncated.');
          }
          pos += slen;
        } else if (status >= 0xF0) {
          throw MidiParseException(
            'Malformed track: unexpected status byte 0x${status.toRadixString(16)}.',
          );
        } else {
          running = status;
          final kind = status & 0xF0;
          final a = _dataByte(end);
          final bb = (kind == 0xC0 || kind == 0xD0) ? 0 : _dataByte(end);
          events.add(_RawEvent(tick, track, order++, status, a, bb));
        }
      }
      pos = end;
      trackEndTicks.add(tick);
      track++;
    }

    return _build(format, division, ntrks, trackNames, events, trackEndTicks);
  }

  int _dataByte(int end) {
    if (pos >= end) throw const MidiParseException('The file is truncated.');
    final v = b[pos++];
    if (v & 0x80 != 0) {
      throw const MidiParseException('Malformed track: missing data byte.');
    }
    return v;
  }
}

class _TempoMap {
  final List<TempoChange> changes;
  final int tpq;
  _TempoMap(this.changes, this.tpq);

  factory _TempoMap.from(List<_RawEvent> tempoEvents, int tpq) {
    final sorted = [...tempoEvents]
      ..sort((x, y) {
        final c = x.tick.compareTo(y.tick);
        return c != 0 ? c : x.order.compareTo(y.order);
      });
    final changes = <TempoChange>[];
    var lastTick = 0;
    var lastTime = 0.0;
    var us = 500000; // 120 bpm default
    for (final e in sorted) {
      lastTime += (e.tick - lastTick) * us / (tpq * 1e6);
      lastTick = e.tick;
      us = e.a;
      if (changes.isNotEmpty && changes.last.tick == e.tick) {
        changes.removeLast();
      }
      changes.add(TempoChange(e.tick, lastTime, us));
    }
    return _TempoMap(changes, tpq);
  }

  double seconds(int tick) {
    // Binary search for the last change at or before tick.
    var lo = 0, hi = changes.length - 1, idx = -1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (changes[mid].tick <= tick) {
        idx = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    if (idx < 0) return tick * 500000 / (tpq * 1e6);
    final c = changes[idx];
    return c.time + (tick - c.tick) * c.microsPerQuarter / (tpq * 1e6);
  }
}

class _Open {
  final int velocity;
  final int track;
  final int tick;
  _Open(this.velocity, this.track, this.tick);
}

MidiSong _build(
  int format,
  int tpq,
  int ntrks,
  List<String?> trackNames,
  List<_RawEvent> events,
  List<int> trackEndTicks,
) {
  final tempo = _TempoMap.from(
    events.where((e) => e.status == 0xFF51).toList(),
    tpq,
  );
  // Merge tracks: by tick, then file order.
  final channelEvents = events.where((e) => e.status != 0xFF51).toList()
    ..sort((x, y) {
      final c = x.tick.compareTo(y.tick);
      return c != 0 ? c : x.order.compareTo(y.order);
    });

  final open = <int, Queue<_Open>>{}; // key: channel * 128 + note
  final notes = <NoteSpan>[];
  final ctl = <ChannelEvent>[];
  final firstProgram = <int, int>{};
  final rpnMsb = List<int>.filled(16, 127);
  final rpnLsb = List<int>.filled(16, 127);
  final bendSemis = List<int>.filled(16, 2);
  final bendCents = List<int>.filled(16, 0);

  void close(int ch, int note, int tick, NoteEndKind kind, {bool all = false}) {
    final q = open[ch * 128 + note];
    if (q == null || q.isEmpty) return;
    do {
      final o = q.removeFirst();
      notes.add(
        NoteSpan(
          channel: ch,
          note: note,
          velocity: o.velocity,
          track: o.track,
          startTick: o.tick,
          endTick: tick,
          start: tempo.seconds(o.tick),
          end: tempo.seconds(tick),
          endKind: kind,
        ),
      );
    } while (all && q.isNotEmpty);
  }

  for (final e in channelEvents) {
    final ch = e.status & 0x0F;
    final t = tempo.seconds(e.tick);
    switch (e.status & 0xF0) {
      case 0x90 when e.b > 0:
        (open[ch * 128 + e.a] ??= Queue()).add(_Open(e.b, e.track, e.tick));
      case 0x80 || 0x90:
        close(ch, e.a, e.tick, NoteEndKind.noteOff);
      case 0xB0:
        switch (e.a) {
          case 64:
            ctl.add(SustainEvent(t, e.tick, ch, e.b >= 64));
          case 120 || 123:
            final kind = e.a == 120
                ? NoteEndKind.allSoundOff
                : NoteEndKind.allNotesOff;
            for (var n = 0; n < 128; n++) {
              close(ch, n, e.tick, kind, all: true);
            }
          case 101:
            rpnMsb[ch] = e.b;
          case 100:
            rpnLsb[ch] = e.b;
          case 98 || 99: // NRPN select deselects RPN
            rpnMsb[ch] = 127;
            rpnLsb[ch] = 127;
          case 6 || 38:
            if (rpnMsb[ch] == 0 && rpnLsb[ch] == 0) {
              if (e.a == 6) {
                bendSemis[ch] = e.b;
              } else {
                bendCents[ch] = e.b;
              }
              ctl.add(
                BendRangeEvent(
                  t,
                  e.tick,
                  ch,
                  bendSemis[ch] + bendCents[ch] / 100.0,
                ),
              );
            }
        }
      case 0xC0:
        firstProgram.putIfAbsent(ch, () => e.a);
      case 0xE0:
        ctl.add(PitchBendEvent(t, e.tick, ch, ((e.b << 7) | e.a) - 8192));
    }
  }

  // Notes still open end at their own track's end.
  for (final entry in open.entries) {
    final ch = entry.key ~/ 128, note = entry.key % 128;
    for (final o in entry.value) {
      final endTick = trackEndTicks[o.track];
      notes.add(
        NoteSpan(
          channel: ch,
          note: note,
          velocity: o.velocity,
          track: o.track,
          startTick: o.tick,
          endTick: endTick,
          start: tempo.seconds(o.tick),
          end: tempo.seconds(endTick),
          endKind: NoteEndKind.endOfTrack,
        ),
      );
    }
  }

  // Stable sort by start tick (List.sort is not stable: sort by index too).
  final indexed = notes.asMap().entries.toList()
    ..sort((x, y) {
      final c = x.value.startTick.compareTo(y.value.startTick);
      return c != 0 ? c : x.key.compareTo(y.key);
    });

  final lastTick = trackEndTicks.fold<int>(0, (m, t) => t > m ? t : m);
  return MidiSong(
    format: format,
    ticksPerQuarter: tpq,
    trackCount: ntrks,
    trackNames: List.unmodifiable(trackNames),
    notes: List.unmodifiable(indexed.map((e) => e.value)),
    channelEvents: List.unmodifiable(ctl),
    firstProgram: Map.unmodifiable(firstProgram),
    tempoMap: List.unmodifiable(tempo.changes),
    duration: tempo.seconds(lastTick),
  );
}

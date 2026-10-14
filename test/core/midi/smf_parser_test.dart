import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tesla_midi/core/midi/midi_song.dart';
import 'package:tesla_midi/core/midi/smf_parser.dart';

import '../../support/midi_builder.dart';

const tpq = 480;

Matcher closeTo6(double v) => closeTo(v, 1e-9);

Uint8List simpleSong({bool runningStatus = false}) {
  final t = TrackBuilder(runningStatus: runningStatus)
    ..trackName(0, 'Lead')
    ..noteOn(0, 0, 60, 100)
    ..noteOff(tpq, 0, 60)
    ..noteOn(0, 0, 62, 90)
    ..noteOff(tpq, 0, 62);
  return smf(format: 0, division: tpq, tracks: [t.build()]);
}

void main() {
  group('basic parsing', () {
    test('format 0, default tempo 120 bpm', () {
      final song = parseMidi(simpleSong());
      expect(song.format, 0);
      expect(song.ticksPerQuarter, tpq);
      expect(song.trackNames, ['Lead']);
      expect(song.notes, hasLength(2));
      expect(song.notes[0].note, 60);
      expect(song.notes[0].start, closeTo6(0));
      expect(song.notes[0].end, closeTo6(0.5));
      expect(song.notes[1].note, 62);
      expect(song.notes[1].velocity, 90);
      expect(song.notes[1].start, closeTo6(0.5));
      expect(song.notes[1].end, closeTo6(1.0));
      expect(song.duration, closeTo6(1.0));
    });

    test('running status gives the same result', () {
      final a = parseMidi(simpleSong());
      final b = parseMidi(simpleSong(runningStatus: true));
      expect(
        b.notes.map((n) => [n.note, n.start, n.end]).toList(),
        a.notes.map((n) => [n.note, n.start, n.end]).toList(),
      );
    });

    test('running status with note-on velocity 0 as note-off', () {
      final t = TrackBuilder(runningStatus: true)
        ..noteOn(0, 2, 64, 80)
        ..noteOn(tpq, 2, 64, 0) // running status, vel 0 = off
        ..noteOn(0, 2, 65, 80)
        ..noteOn(tpq ~/ 2, 2, 65, 0);
      final song = parseMidi(
        smf(format: 0, division: tpq, tracks: [t.build()]),
      );
      expect(song.notes, hasLength(2));
      expect(song.notes[0].end, closeTo6(0.5));
      expect(song.notes[0].endKind, NoteEndKind.noteOff);
      expect(song.notes[1].start, closeTo6(0.5));
      expect(song.notes[1].end, closeTo6(0.75));
      expect(song.notes.every((n) => n.channel == 2), isTrue);
    });

    test('format 1: tempo map in track 0 applies to all tracks', () {
      final conductor = TrackBuilder()
        ..tempo(0, 500000) // 120 bpm
        ..tempo(tpq * 2, 1000000); // 60 bpm from tick 960 (1.0 s)
      final melody = TrackBuilder()
        ..trackName(0, 'Melody')
        ..noteOn(tpq, 0, 60, 100) // 0.5 s
        ..noteOff(
          tpq * 2,
          0,
          60,
        ); // tick 1440: 1.0 s + 480 ticks at 60 bpm = 2.0 s
      final song = parseMidi(
        smf(
          format: 1,
          division: tpq,
          tracks: [conductor.build(), melody.build()],
        ),
      );
      expect(song.format, 1);
      expect(song.trackCount, 2);
      expect(song.trackNames, [null, 'Melody']);
      expect(song.tempoMap.map((t) => t.microsPerQuarter), [500000, 1000000]);
      expect(song.tempoMap[1].time, closeTo6(1.0));
      expect(song.notes.single.start, closeTo6(0.5));
      expect(song.notes.single.end, closeTo6(2.0));
      expect(song.notes.single.track, 1);
    });

    test('tempo change in a non-zero track (format 1) also counts', () {
      final a = TrackBuilder()
        ..noteOn(0, 0, 60, 1)
        ..noteOff(tpq * 4, 0, 60);
      final b = TrackBuilder()..tempo(tpq, 250000); // 240 bpm from 0.5 s
      final song = parseMidi(
        smf(format: 1, division: tpq, tracks: [a.build(), b.build()]),
      );
      // 480 ticks at 0.5 s/qn + 1440 ticks at 0.25 s/qn = 0.5 + 0.75
      expect(song.notes.single.end, closeTo6(1.25));
    });

    test('multiple tempo changes accumulate exactly', () {
      final t = TrackBuilder()
        ..tempo(0, 400000)
        ..noteOn(0, 0, 60, 100)
        ..tempo(tpq, 600000)
        ..tempo(tpq, 300000)
        ..noteOff(tpq, 0, 60);
      final song = parseMidi(
        smf(format: 0, division: tpq, tracks: [t.build()]),
      );
      expect(song.notes.single.end, closeTo6(0.4 + 0.6 + 0.3));
    });
  });

  group('note matching', () {
    test('overlapping same-pitch notes are matched FIFO', () {
      final t = TrackBuilder()
        ..noteOn(0, 0, 60, 10) // A at 0
        ..noteOn(tpq, 0, 60, 20) // B at 0.5
        ..noteOff(tpq, 0, 60) // closes A at 1.0
        ..noteOff(tpq, 0, 60); // closes B at 1.5
      final song = parseMidi(
        smf(format: 0, division: tpq, tracks: [t.build()]),
      );
      expect(song.notes, hasLength(2));
      final a = song.notes.firstWhere((n) => n.velocity == 10);
      final b = song.notes.firstWhere((n) => n.velocity == 20);
      expect(a.start, closeTo6(0));
      expect(a.end, closeTo6(1.0));
      expect(b.start, closeTo6(0.5));
      expect(b.end, closeTo6(1.5));
    });

    test('same pitch on different channels is matched per channel', () {
      final t = TrackBuilder()
        ..noteOn(0, 0, 60, 10)
        ..noteOn(0, 1, 60, 20)
        ..noteOff(tpq, 1, 60)
        ..noteOff(tpq, 0, 60);
      final song = parseMidi(
        smf(format: 0, division: tpq, tracks: [t.build()]),
      );
      final ch0 = song.notes.firstWhere((n) => n.channel == 0);
      final ch1 = song.notes.firstWhere((n) => n.channel == 1);
      expect(ch1.end, closeTo6(0.5));
      expect(ch0.end, closeTo6(1.0));
    });

    test('note-off without note-on is ignored', () {
      final t = TrackBuilder()
        ..noteOff(0, 0, 61)
        ..noteOn(0, 0, 60, 10)
        ..noteOff(tpq, 0, 60);
      final song = parseMidi(
        smf(format: 0, division: tpq, tracks: [t.build()]),
      );
      expect(song.notes.single.note, 60);
    });

    test('notes still on at end of track end there', () {
      final t = TrackBuilder()..noteOn(0, 0, 60, 10);
      final song = parseMidi(
        smf(
          format: 0,
          division: tpq,
          tracks: [t.build(endDelta: tpq * 2)],
        ),
      );
      expect(song.notes.single.end, closeTo6(1.0));
      expect(song.notes.single.endKind, NoteEndKind.endOfTrack);
      expect(song.duration, closeTo6(1.0));
    });

    test('CC 123 / CC 120 end all open notes on that channel only', () {
      final t = TrackBuilder()
        ..noteOn(0, 0, 60, 10)
        ..noteOn(0, 0, 64, 10)
        ..noteOn(0, 1, 67, 10)
        ..cc(tpq, 0, 123, 0) // all notes off ch 0 at 0.5 s
        ..noteOn(0, 0, 72, 10)
        ..cc(tpq, 0, 120, 0) // all sound off ch 0 at 1.0 s
        ..noteOff(tpq, 1, 67);
      final song = parseMidi(
        smf(format: 0, division: tpq, tracks: [t.build()]),
      );
      final byNote = {for (final n in song.notes) n.note: n};
      expect(byNote[60]!.end, closeTo6(0.5));
      expect(byNote[60]!.endKind, NoteEndKind.allNotesOff);
      expect(byNote[64]!.end, closeTo6(0.5));
      expect(byNote[72]!.end, closeTo6(1.0));
      expect(byNote[72]!.endKind, NoteEndKind.allSoundOff);
      expect(byNote[67]!.end, closeTo6(1.5));
    });
  });

  group('controllers', () {
    test('sustain, pitch bend and RPN 0 bend range', () {
      final t = TrackBuilder()
        ..cc(0, 3, 64, 127)
        ..cc(0, 3, 101, 0) // RPN MSB 0
        ..cc(0, 3, 100, 0) // RPN LSB 0 -> pitch bend sensitivity
        ..cc(0, 3, 6, 12) // 12 semitones
        ..cc(0, 3, 38, 50) // + 50 cents
        ..pitchBend(tpq, 3, 16383)
        ..pitchBend(0, 3, 0)
        ..pitchBend(0, 3, 8192)
        ..cc(tpq, 3, 64, 0)
        ..cc(0, 3, 101, 0) // RPN 1 (fine tuning): data entry must be ignored
        ..cc(0, 3, 100, 1)
        ..cc(0, 3, 6, 5);
      final song = parseMidi(
        smf(format: 0, division: tpq, tracks: [t.build()]),
      );
      final ev = song.channelEvents;
      expect(ev.every((e) => e.channel == 3), isTrue);
      final sustain = ev.whereType<SustainEvent>().toList();
      expect(sustain.map((e) => e.down), [true, false]);
      expect(sustain[1].time, closeTo6(1.0));
      final bends = ev.whereType<PitchBendEvent>().toList();
      expect(bends.map((e) => e.value), [8191, -8192, 0]);
      expect(bends[0].time, closeTo6(0.5));
      final ranges = ev.whereType<BendRangeEvent>().toList();
      expect(ranges.map((e) => e.semitones), [12.0, 12.5]);
    });

    test('first program change per channel and track names', () {
      final t = TrackBuilder()
        ..trackName(0, 'Piano')
        ..program(0, 0, 5)
        ..program(0, 0, 7)
        ..program(0, 9, 0)
        ..trackName(0, 'Ignored second name');
      final song = parseMidi(
        smf(format: 0, division: tpq, tracks: [t.build()]),
      );
      expect(song.firstProgram, {0: 5, 9: 0});
      expect(song.trackNames, ['Piano']);
    });

    test(
      'meta, sysex and escaped sysex are skipped and cancel nothing else',
      () {
        final t = TrackBuilder(runningStatus: true)
          ..noteOn(0, 0, 60, 100)
          ..sysex(0, [0x7E, 0x7F, 0x09, 0x01, 0xF7])
          ..sysex(0, [0xF3, 0x01], escaped: true)
          ..meta(0, 0x01, 'text'.codeUnits)
          ..meta(0, 0x7F, [1, 2, 3]) // sequencer specific
          ..noteOff(tpq, 0, 60);
        final song = parseMidi(
          smf(format: 0, division: tpq, tracks: [t.build()]),
        );
        expect(song.notes.single.end, closeTo6(0.5));
      },
    );
  });

  group('containers and chunks', () {
    test('RIFF .rmi wrapper', () {
      final plain = parseMidi(simpleSong());
      final wrapped = parseMidi(rmi(simpleSong()));
      expect(wrapped.notes.length, plain.notes.length);
      expect(wrapped.notes.last.end, plain.notes.last.end);
    });

    test('RIFF with other chunks before data', () {
      final s = simpleSong();
      final info = [...ascii('LIST'), ...le32(3), 1, 2, 3, 0]; // padded
      final body = [
        ...ascii('RMID'),
        ...info,
        ...ascii('data'),
        ...le32(s.length),
        ...s,
      ];
      final bytes = Uint8List.fromList([
        ...ascii('RIFF'),
        ...le32(body.length),
        ...body,
      ]);
      expect(parseMidi(bytes).notes, hasLength(2));
    });

    test('unknown chunks between tracks are skipped', () {
      final t = TrackBuilder()
        ..noteOn(0, 0, 60, 1)
        ..noteOff(tpq, 0, 60);
      final alien = [...ascii('XFIH'), ...u32(4), 1, 2, 3, 4];
      final bytes = Uint8List.fromList([
        ...ascii('MThd'),
        ...u32(6),
        ...u16(0),
        ...u16(1),
        ...u16(tpq),
        ...alien,
        ...t.build(),
      ]);
      expect(parseMidi(bytes).notes, hasLength(1));
    });

    test('header longer than 6 bytes is accepted', () {
      final t = TrackBuilder()
        ..noteOn(0, 0, 60, 1)
        ..noteOff(tpq, 0, 60);
      final bytes = Uint8List.fromList([
        ...ascii('MThd'),
        ...u32(8),
        ...u16(0),
        ...u16(1),
        ...u16(tpq),
        0,
        0,
        ...t.build(),
      ]);
      expect(parseMidi(bytes).notes, hasLength(1));
    });

    test('track without End Of Track meta ends at the chunk end', () {
      final t = TrackBuilder()
        ..noteOn(0, 0, 60, 1)
        ..noteOff(tpq, 0, 60);
      final song = parseMidi(
        smf(format: 0, division: tpq, tracks: [t.build(endOfTrack: false)]),
      );
      expect(song.notes.single.end, closeTo6(0.5));
    });
  });

  group('rejections with clear messages', () {
    Matcher throwsParse(String text) => throwsA(
      isA<MidiParseException>().having(
        (e) => e.message,
        'message',
        contains(text),
      ),
    );

    test('format 2', () {
      final t = TrackBuilder()..noteOn(0, 0, 60, 1);
      expect(
        () => parseMidi(smf(format: 2, division: tpq, tracks: [t.build()])),
        throwsParse('format 2'),
      );
    });

    test('SMPTE time division', () {
      final t = TrackBuilder()..noteOn(0, 0, 60, 1);
      // -25 fps, 40 ticks per frame
      expect(
        () => parseMidi(smf(format: 0, division: 0xE728, tracks: [t.build()])),
        throwsParse('SMPTE'),
      );
    });

    test('not a MIDI file', () {
      expect(
        () => parseMidi(Uint8List.fromList('hello world, not midi'.codeUnits)),
        throwsParse('not a MIDI file'),
      );
      expect(() => parseMidi(Uint8List(0)), throwsParse('not a MIDI file'));
    });

    test('RIFF without data chunk', () {
      final body = [...ascii('RMID'), ...ascii('LIST'), ...le32(0)];
      final bytes = Uint8List.fromList([
        ...ascii('RIFF'),
        ...le32(body.length),
        ...body,
      ]);
      expect(() => parseMidi(bytes), throwsParse('RIFF'));
    });

    test('zero ticks per quarter', () {
      final t = TrackBuilder()..noteOn(0, 0, 60, 1);
      expect(
        () => parseMidi(smf(format: 0, division: 0, tracks: [t.build()])),
        throwsParse('division'),
      );
    });

    test('truncated in the middle of a track', () {
      final full = simpleSong();
      final cut = Uint8List.sublistView(full, 0, full.length - 5);
      expect(() => parseMidi(cut), throwsParse('truncated'));
    });

    test('fewer tracks than declared', () {
      final t = TrackBuilder()
        ..noteOn(0, 0, 60, 1)
        ..noteOff(1, 0, 60);
      expect(
        () => parseMidi(
          smf(format: 1, division: tpq, tracks: [t.build()], declaredTracks: 3),
        ),
        throwsParse('truncated'),
      );
    });

    test('data byte with no running status', () {
      final t = TrackBuilder()..raw([0x00, 0x40, 0x40]);
      expect(
        () => parseMidi(smf(format: 0, division: tpq, tracks: [t.build()])),
        throwsParse('running status'),
      );
    });

    test('random truncations and byte flips never throw anything else', () {
      final rnd = Random(1234);
      final base = smf(
        format: 1,
        division: tpq,
        tracks: [
          (TrackBuilder()
                ..tempo(0, 450000)
                ..trackName(0, 'x'))
              .build(),
          (TrackBuilder(runningStatus: true)
                ..program(0, 0, 3)
                ..noteOn(0, 0, 60, 100)
                ..cc(10, 0, 64, 127)
                ..pitchBend(5, 0, 9000)
                ..sysex(3, [1, 2, 3, 0xF7])
                ..noteOn(7, 0, 60, 0)
                ..noteOn(1, 0, 67, 90)
                ..noteOff(200, 0, 67))
              .build(),
        ],
      );
      for (var i = 0; i < 3000; i++) {
        var bytes = Uint8List.fromList(base);
        if (rnd.nextBool()) {
          bytes = Uint8List.sublistView(bytes, 0, rnd.nextInt(bytes.length));
        }
        final flips = rnd.nextInt(4);
        for (var f = 0; f < flips && bytes.isNotEmpty; f++) {
          bytes[rnd.nextInt(bytes.length)] = rnd.nextInt(256);
        }
        try {
          final song = parseMidi(bytes);
          for (final n in song.notes) {
            expect(n.end, greaterThanOrEqualTo(n.start));
            expect(n.start.isFinite, isTrue);
          }
        } on MidiParseException catch (e) {
          expect(e.message, isNotEmpty);
        }
      }
    });
  });
}

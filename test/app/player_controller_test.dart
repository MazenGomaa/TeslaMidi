import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tesla_midi/app/output/arm_controller.dart';
import 'package:tesla_midi/app/output/audio_output.dart';
import 'package:tesla_midi/app/player/player_controller.dart';
import 'package:tesla_midi/app/storage/recent_files.dart';
import 'package:tesla_midi/core/tunes/builtin_tunes.dart';
import 'package:tesla_midi/core/synth/burst_generator.dart';
import 'package:tesla_midi/core/safety/safety_engine.dart' show Verdict;
import 'package:tesla_midi/core/song_settings.dart';
import 'package:tesla_midi/core/render/pulse_renderer.dart';

import '../support/midi_builder.dart';

/// Fake native side: mirrors the native arm gate and records writes.
class FakeOutput implements AudioOutput {
  final events$ = StreamController<OutputEvent>.broadcast();
  bool nativeArmed = false;
  bool running = false;
  bool focusAvailable = true;
  int writtenFrames = 0;
  int playedFrames = 0;
  final writesWhileDisarmed = <int>[];
  int stops = 0;
  double? firstNonZero; // first non-zero sample ever written
  int starts = 0;
  int _sessionFrames = 0;

  /// Per started session: frame index of its first non-zero sample.
  final firstNonZeroFrame = <int?>[];
  Completer<void>? gate; // when set, write() waits on it (back-pressure)

  @override
  Future<int> nativeSampleRate() async => 48000;

  @override
  Future<void> setArmed(bool armed) async {
    if (!armed) await stop();
    nativeArmed = armed;
  }

  bool lastLowLatency = false;

  /// When set, start() waits on it (a slow platform call).
  Completer<void>? startGate;

  @override
  Future<StartResult> start(int sampleRate, {bool lowLatency = false}) async {
    if (startGate != null) await startGate!.future;
    lastLowLatency = lowLatency;
    if (!nativeArmed) return StartResult.notArmed;
    if (!focusAvailable) return StartResult.noFocus;
    running = true;
    playedFrames = 0;
    starts++;
    _sessionFrames = 0;
    firstNonZeroFrame.add(null);
    return StartResult.ok;
  }

  /// Like the real track's buffer: write() waits while this many frames
  /// are written but not yet played. Null: no back-pressure.
  int? aheadLimit;

  /// Channel-0 samples of every accepted write, in order.
  final samples = <double>[];

  @override
  Future<bool> write(Float32List data) async {
    // Like the native generation: a write queued before a start or stop
    // never reaches the new track.
    final gen = starts + stops;
    if (gate != null) await gate!.future;
    while (aheadLimit != null &&
        running &&
        writtenFrames - playedFrames >= aheadLimit!) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    if (!nativeArmed || !running) {
      writesWhileDisarmed.add(data.length);
      return false;
    }
    if (gen != starts + stops) return false;
    if (firstNonZeroFrame.isNotEmpty && firstNonZeroFrame.last == null) {
      for (var i = 0; i < data.length; i++) {
        if (data[i] != 0) {
          firstNonZeroFrame[firstNonZeroFrame.length - 1] =
              _sessionFrames + i ~/ 2;
          break;
        }
      }
    }
    _sessionFrames += data.length ~/ 2;
    writtenFrames += data.length ~/ 2;
    for (var i = 0; i < data.length; i += 2) {
      samples.add(data[i]);
    }
    if (firstNonZero == null) {
      for (final v in data) {
        if (v != 0) {
          firstNonZero = v;
          break;
        }
      }
    }
    return true;
  }

  @override
  Future<int> playbackFrames() async => playedFrames;

  int underrunCount = 0;
  @override
  Future<int> underruns() async => underrunCount;

  @override
  Future<({double buffered, double? total})> delay() async =>
      (buffered: 0.02, total: null);

  int volume = 10;
  int maxVolume = 15;
  @override
  Future<({int current, int max})> mediaVolume() async =>
      (current: volume, max: maxVolume);

  @override
  Future<void> stop() async {
    running = false;
    stops++;
  }

  @override
  Stream<OutputEvent> get events => events$.stream;
}

class FakeSettings implements SettingsStore {
  final values = <String, String>{};
  @override
  Future<String?> getString(String key) async => values[key];
  @override
  Future<void> setString(String key, String value) async => values[key] = value;
  @override
  Future<String> filesDir() async => Directory.systemTemp.path;
}

class FakeFiles implements FileSource {
  PickedFile? next;
  @override
  Future<PickedFile?> pick() async => next;
  @override
  Future<PickedFile?> takeIncoming() async => next;
  @override
  Future<PickedFile?> pickJson() async => next;
  final saved = <String, Uint8List>{};
  @override
  Future<bool> save(String name, String mime, Uint8List bytes) async {
    saved[name] = bytes;
    return true;
  }

  /// A fake picked folder: uri → (file name → bytes).
  final folders = <String, Map<String, Uint8List>>{};
  ({String uri, String name})? nextFolder;
  @override
  Future<({String uri, String name})?> pickFolder() async => nextFolder;
  @override
  Future<List<({String name, String uri})>> listFolder(String uri) async {
    final f = folders[uri];
    if (f == null) throw const FileReadException('Cannot open the folder.');
    return [for (final n in f.keys.toList()..sort()) (name: n, uri: '$uri/$n')];
  }

  @override
  Future<PickedFile?> readUri(String uri) async {
    final i = uri.lastIndexOf('/');
    final bytes = folders[uri.substring(0, i)]?[uri.substring(i + 1)];
    if (bytes == null) throw const FileReadException('Cannot read the file.');
    return PickedFile(uri.substring(i + 1), bytes);
  }
}

Uint8List twoSecondSong() => smf(
  format: 0,
  division: 480,
  tracks: [
    (TrackBuilder()
          ..noteOn(0, 0, 57, 100)
          ..noteOff(480 * 4, 0, 57))
        .build(),
  ],
);

Future<T> inline<T>(T Function() f) async => f();

/// Eight bars with many note starts (for seeking).
Uint8List melodyBass() =>
    builtInTunes.firstWhere((t) => t.id == 'melody_bass').bytes;

void main() {
  late FakeOutput out;
  late ArmController arm;
  late PlayerController player;
  late FakeFiles files;
  var now = DateTime(2026, 10, 14, 12);

  setUp(() {
    now = DateTime(2026, 10, 14, 12);
    out = FakeOutput();
    files = FakeFiles();
    arm = ArmController(out, clock: () => now);
    player = PlayerController(
      output: out,
      files: files,
      arm: arm,
      compute: inline,
    );
  });

  tearDown(() => player.dispose());

  test('disarmed on start; play does nothing until armed', () async {
    expect(arm.armed, isFalse);
    await player.load('song.mid', twoSecondSong());
    expect(player.state, PlayerState.ready);
    expect(player.canPlay, isFalse);
    await player.play();
    expect(out.running, isFalse);
    expect(out.writtenFrames, 0);

    await arm.arm();
    expect(out.nativeArmed, isTrue);
    await player.play();
    await pumpEventQueue();
    expect(player.state, PlayerState.playing);
    expect(out.writtenFrames, greaterThan(0));
  });

  test('Disarm while playing: silence and Paused, not stuck "playing" '
      '(device 2026-10-18)', () async {
    await player.load('song.mid', twoSecondSong());
    await arm.arm();
    await player.play();
    await pumpEventQueue();
    expect(player.state, PlayerState.playing);
    await arm.disarm('Disarmed by you.');
    await pumpEventQueue();
    expect(player.state, PlayerState.paused);
    expect(out.running, isFalse);
    expect(player.message, 'Disarmed by you.');
    // Arm again and Play continues.
    await arm.arm();
    await player.play();
    await pumpEventQueue();
    expect(player.state, PlayerState.playing);
  });

  test(
    'lead-in setting: 2 s of exact zero; the display waits for sound',
    () async {
      out.aheadLimit = 4800;
      player.leadIn = 2.0;
      await player.load('song.mid', twoSecondSong());
      await arm.arm();
      await player.play();
      for (var i = 0; i < 30; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 2));
        out.playedFrames += 4800;
      }
      expect(out.firstNonZeroFrame.last, greaterThanOrEqualTo(2 * 48000));
      out.playedFrames = 48000; // 1 s: still silent
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(player.soundStarted, isFalse);
      out.playedFrames = 2 * 48000 + 4800; // past the lead-in
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(player.soundStarted, isTrue);
    },
  );

  test(
    'drag to seek: silence while dragging, snap to a note, resume',
    () async {
      out.aheadLimit = 4800;
      await player.load('song.mid', melodyBass());
      await arm.arm();
      await player.play();
      await pumpEventQueue();
      await player.beginScrub();
      expect(out.running, isFalse); // exact zero while dragging
      expect(player.scrubbing, isTrue);
      player.scrubTo(1.37);
      expect(player.position, 1.37);
      await player.endScrub();
      // Snapped to the start of a voiced note, and playing again.
      expect(player.segments.map((s) => s.start), contains(player.position));
      expect((player.position - 1.37).abs(), lessThan(1.0));
      expect(player.state, PlayerState.playing);
      expect(out.running, isTrue);
    },
  );

  test('snapToNote: nearest note start within 1 s, else unchanged', () {
    const segs = [
      VoiceSegment(60, 0, 0.5, 1.0, 261.6),
      VoiceSegment(62, 0, 2.0, 2.5, 293.7),
    ];
    expect(snapToNote(segs, 0.7), 0.5);
    expect(snapToNote(segs, 1.6), 2.0);
    expect(snapToNote(segs, 9.0), 9.0);
  });

  test('Stop: output stops at once, position resets, disarms (Q-S6)', () async {
    await player.load('song.mid', twoSecondSong());
    await arm.arm();
    out.gate = Completer(); // hold a write in flight
    await player.play();
    await pumpEventQueue();
    await player.stop();
    expect(out.running, isFalse);
    expect(arm.armed, isFalse);
    expect(out.nativeArmed, isFalse);
    expect(player.position, 0);
    expect(player.state, PlayerState.ready);
    expect(arm.disarmReason, 'Stopped.');
    final before = out.writtenFrames;
    out.gate!.complete(); // the in-flight write is refused after Stop
    out.gate = null;
    await pumpEventQueue();
    expect(out.writtenFrames, before);
    // Play needs a new Arm.
    expect(player.canPlay, isFalse);
    await arm.arm();
    await player.play();
    await pumpEventQueue();
    expect(player.state, PlayerState.playing);
    expect(out.writtenFrames, greaterThan(before));
  });

  for (final e in [
    OutputEvent.focusLoss,
    OutputEvent.deviceChange,
    OutputEvent.noisy,
  ]) {
    test(
      '$e stops output and disarms (Q-S6); nothing is written after',
      () async {
        await player.load('song.mid', twoSecondSong());
        await arm.arm();
        out.gate = Completer(); // hold the next write in flight
        await player.play();
        await pumpEventQueue();
        out.events$.add(e);
        await pumpEventQueue();
        expect(out.running, isFalse);
        expect(arm.armed, isFalse);
        expect(arm.disarmReason, isNotNull);
        expect(player.message, startsWith('Stopped'));
        final before = out.writtenFrames;
        out.gate!.complete(); // the in-flight write is refused
        out.gate = null;
        await pumpEventQueue();
        expect(out.writtenFrames, before);
        expect(player.canPlay, isFalse);
      },
    );
  }

  test('no audio focus: playback does not start', () async {
    await player.load('song.mid', twoSecondSong());
    await arm.arm();
    out.focusAvailable = false;
    await player.play();
    expect(player.state, PlayerState.ready);
    expect(player.message, contains('audio focus'));
    expect(out.writtenFrames, 0);
  });

  test('idle: disarm after 20 s without output by default', () async {
    await arm.arm();
    now = now.add(const Duration(seconds: 19));
    await arm.checkIdle();
    expect(arm.armed, isTrue);
    now = now.add(const Duration(seconds: 1));
    await arm.checkIdle();
    expect(arm.armed, isFalse);
    expect(arm.disarmReason, 'No output for 20 s.');
  });

  test('idle time is clamped to 10 s – 10 min (no "never")', () {
    arm.idleTimeout = const Duration(seconds: 1);
    expect(arm.idleTimeout, const Duration(seconds: 10));
    arm.idleTimeout = const Duration(hours: 5);
    expect(arm.idleTimeout, const Duration(minutes: 10));
  });

  test('idle: disarm after 10 minutes without output', () async {
    arm.idleTimeout = const Duration(minutes: 10);
    await arm.arm();
    now = now.add(const Duration(minutes: 9, seconds: 59));
    await arm.checkIdle();
    expect(arm.armed, isTrue);
    now = now.add(const Duration(seconds: 1));
    await arm.checkIdle();
    expect(arm.armed, isFalse);
    expect(out.nativeArmed, isFalse);
  });

  test('idle timer does not fire while output is running', () async {
    arm.idleTimeout = const Duration(minutes: 10);
    await arm.arm();
    arm.outputActive = true;
    now = now.add(const Duration(minutes: 30));
    await arm.checkIdle();
    expect(arm.armed, isTrue);
    arm.outputActive = false;
    now = now.add(const Duration(minutes: 9));
    await arm.checkIdle();
    expect(arm.armed, isTrue);
  });

  test('pause then resume restarts output with a new plan', () async {
    await player.load('song.mid', twoSecondSong());
    await arm.arm();
    await player.play();
    await pumpEventQueue();
    await player.pause();
    expect(player.state, PlayerState.paused);
    expect(out.running, isFalse);
    expect(arm.armed, isTrue);
    await player.play();
    await pumpEventQueue();
    expect(player.state, PlayerState.playing);
    expect(out.running, isTrue);
  });

  test(
    'audio dropouts are counted across pause/resume, reset by Stop',
    () async {
      await player.load('song.mid', twoSecondSong());
      await arm.arm();
      await player.play();
      out.underrunCount = 2; // the native track reports per start
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(player.dropouts, 2);
      await player.pause();
      out.underrunCount = 0;
      await player.play();
      out.underrunCount = 1;
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(player.dropouts, 3);
      await player.stop();
      expect(player.dropouts, 0);
    },
  );

  group('transport (screens.md §1)', () {
    Future<void> poll() =>
        Future<void>.delayed(const Duration(milliseconds: 150));

    test('skip and rewind move the position; paused stays paused', () async {
      await player.load('song.mid', twoSecondSong());
      await player.skip(10);
      expect(player.position, player.duration); // clamped
      await player.skip(-0.5);
      expect(player.position, closeTo(player.duration - 0.5, 1e-9));
      await player.rewind();
      expect(player.position, 0);
      expect(player.state, PlayerState.ready);
    });

    test('a jump while playing restarts after 0.5 s of exact zero', () async {
      await player.load('song.mid', twoSecondSong());
      await arm.arm();
      await player.play();
      await pumpEventQueue();
      await player.skip(1);
      await pumpEventQueue();
      expect(out.starts, 2);
      expect(player.state, PlayerState.playing);
      expect(out.firstNonZeroFrame.last, greaterThanOrEqualTo(24000));
    });

    test('Repeat song: the end restarts from the top, silence first', () async {
      await player.load('song.mid', twoSecondSong());
      await arm.arm();
      await player.setRepeat(RepeatMode.song);
      await player.play();
      await pumpEventQueue();
      out.playedFrames = 48000 * 10; // everything played
      await poll();
      await pumpEventQueue();
      expect(player.state, PlayerState.playing);
      expect(out.starts, 2);
      expect(out.firstNonZeroFrame.last, greaterThanOrEqualTo(24000));
      expect(player.message, isNull);
    });

    test('Repeat off: the end stops with "Finished."', () async {
      await player.load('song.mid', twoSecondSong());
      await arm.arm();
      await player.play();
      await pumpEventQueue();
      out.playedFrames = 48000 * 10;
      await poll();
      expect(player.state, PlayerState.ready);
      expect(player.message, 'Finished.');
    });

    group('playlist (⏮ / ⏭, Repeat All)', () {
      Playlist list() => Playlist('Folder', [
        for (final n in ['a.mid', 'b.mid', 'c.mid'])
          PlaylistEntry(n, () async => twoSecondSong()),
      ]);

      test('next / previous wrap around the list', () async {
        await player.openFrom(list(), 0);
        expect(player.songName, 'a.mid');
        await player.next();
        expect(player.songName, 'b.mid');
        await player.next();
        await player.next();
        expect(player.songName, 'a.mid'); // wrapped
        await player.previous();
        expect(player.songName, 'c.mid'); // wrapped back
        expect(player.playlist?.label, 'Folder');
      });

      test('previous more than 3 s in goes back to the start', () async {
        await player.openFrom(
          Playlist('Folder', [
            PlaylistEntry('a.mid', () async => twoSecondSong()),
            PlaylistEntry('b.mid', () async => melodyBass()),
          ]),
          1,
        );
        await player.seek(3.5);
        await player.previous();
        expect(player.songName, 'b.mid');
        expect(player.position, 0);
      });

      test('next while playing keeps playing (lead-in first)', () async {
        await player.openFrom(list(), 0);
        await arm.arm();
        await player.play();
        await pumpEventQueue();
        await player.next();
        await pumpEventQueue();
        expect(player.songName, 'b.mid');
        expect(player.state, PlayerState.playing);
        expect(out.firstNonZeroFrame.last, greaterThanOrEqualTo(24000));
      });

      test('Repeat All: the end plays the next song', () async {
        await player.openFrom(list(), 0);
        await player.setRepeatAll(true);
        await arm.arm();
        await player.play();
        await pumpEventQueue();
        out.playedFrames = 48000 * 10;
        await poll();
        await pumpEventQueue();
        expect(player.songName, 'b.mid');
        expect(player.state, PlayerState.playing);
      });

      test('a single file falls back to a snapshot of Recent', () async {
        final dir = Directory.systemTemp.createTempSync('pl');
        addTearDown(() => dir.deleteSync(recursive: true));
        final recent = RecentFiles(dir);
        final p2 = PlayerController(
          output: out,
          files: files,
          arm: arm,
          recent: recent,
          compute: inline,
        );
        await p2.load('x.mid', twoSecondSong());
        await p2.load('y.mid', melodyBass());
        expect(p2.playlist, isNull);
        await p2.next(); // Recent is [y, x]; from y → x
        expect(p2.songName, 'x.mid');
        p2.dispose();
      });

      test('an unreadable entry shows a message, no crash', () async {
        await player.openFrom(
          Playlist('Folder', [
            PlaylistEntry('a.mid', () async => twoSecondSong()),
            PlaylistEntry(
              'gone.mid',
              () async => throw const FileReadException('Cannot read.'),
            ),
          ]),
          0,
        );
        await player.next();
        expect(player.message, contains('gone.mid'));
      });
    });

    test('A–B: past B playback jumps back to A', () async {
      await player.load('song.mid', twoSecondSong());
      await arm.arm();
      await player.seek(0.5);
      await player.setLoopPoint(a: true);
      await player.seek(1.0);
      await player.setLoopPoint(a: false);
      await player.setRepeat(RepeatMode.ab);
      expect(player.activeLoop, (a: 0.5, b: 1.0));
      await player.seek(0.5);
      await player.play();
      await pumpEventQueue();
      // 0.5 s silence + 0.6 s of song: play head at 1.1 s, past B.
      out.playedFrames = (1.1 * 48000).round();
      await poll();
      await pumpEventQueue();
      expect(out.starts, 2);
      expect(player.position, closeTo(0.5, 1e-9));
      expect(player.state, PlayerState.playing);
    });

    test('loop points stay ordered and survive a tempo change', () async {
      await player.load('song.mid', twoSecondSong());
      await player.seek(1.0);
      await player.setLoopPoint(a: false); // B = 1.0
      await player.seek(1.5);
      await player.setLoopPoint(a: true); // A after B: B is cleared
      expect(player.songSettings.loopA, closeTo(1.5, 1e-9));
      expect(player.songSettings.loopB, isNull);
      await player.seek(0.5);
      await player.setLoopPoint(a: true);
      await player.seek(1.0);
      await player.setLoopPoint(a: false);
      await player.setRepeat(RepeatMode.ab);
      await player.setSongSettings(player.songSettings.copyWith(tempo: 2));
      expect(player.activeLoop, (a: 0.25, b: 0.5)); // playback seconds
      await player.clearLoop();
      expect(player.activeLoop, isNull);
      expect(player.songSettings.repeat, RepeatMode.off);
    });

    test('the BPS graph and voice segments come with the song', () async {
      await player.load('song.mid', twoSecondSong());
      expect(player.graph, isNotNull);
      expect(player.graph!.accepted.reduce((a, b) => a + b), greaterThan(0));
      expect(player.segments, isNotEmpty);
    });
  });

  group('tools (M4)', () {
    test('WAV export saves the rendered song', () async {
      await player.load('song.mid', twoSecondSong());
      final msg = await player.exportWav();
      expect(msg, 'Exported song.wav.');
      final b = files.saved['song.wav']!;
      expect(String.fromCharCodes(b.sublist(0, 4)), 'RIFF');
      // 0.5 s silence + 2 s song at 48 kHz, 16-bit mono.
      expect(b.length - 44, closeTo(2.5 * 48000 * 2, 4800));
    });

    test('event log lists decisions up to the play position', () async {
      await player.load('song.mid', twoSecondSong());
      await arm.arm();
      await player.play();
      await pumpEventQueue();
      out.playedFrames = 48000; // 0.5 s silence + 0.5 s of song
      await Future<void>.delayed(const Duration(milliseconds: 150));
      final log = player.eventLog();
      expect(log, isNotEmpty);
      expect(log.last.time, lessThanOrEqualTo(0.5 + 1e-9));
      expect(log.every((e) => e.verdict == Verdict.accepted), isTrue);
    });

    test('forced sample rate applies to the next pass', () async {
      await player.load('song.mid', twoSecondSong());
      await player.setForcedRate(44100);
      expect(player.sampleRate, 44100);
      await player.setForcedRate(null);
      expect(player.sampleRate, 48000);
    });
  });

  test('a malformed file shows a message, no crash', () async {
    await player.load('bad.mid', Uint8List.fromList([1, 2, 3]));
    expect(player.state, PlayerState.empty);
    expect(player.message, contains('not a MIDI file'));
  });

  test('profile list offers every pulse-train profile', () {
    expect(player.profiles.map((p) => p.name), [
      'Bring-up',
      'Small SSTC',
      'Small DRSSTC',
      'Medium DRSSTC',
      'Chords (careful)',
      'KB0032 DRSSTC',
      'KB0032 DRSSTC duet',
      'KB0032 DRSSTC, RP1 at minimum',
      'KB0032 DRSSTC duet, RP1 at minimum',
      'All Voices',
    ]);
  });

  group('output polarity', () {
    Future<double> firstSampleWith(OutputPolarity p) async {
      final o = FakeOutput();
      final a = ArmController(o);
      final pl = PlayerController(
        output: o,
        files: FakeFiles(),
        arm: a,
        compute: inline,
      );
      await pl.load('song.mid', twoSecondSong());
      await pl.setPolarity(p);
      await a.arm();
      await pl.play();
      // Feed past the 0.5 s lead-in (5 chunks of 0.1 s).
      for (var i = 0; i < 20 && o.firstNonZero == null; i++) {
        await pumpEventQueue();
      }
      pl.dispose();
      return o.firstNonZero!;
    }

    test('normal goes up first, inverted goes down first', () async {
      expect(await firstSampleWith(OutputPolarity.normal), greaterThan(0));
      expect(await firstSampleWith(OutputPolarity.inverted), lessThan(0));
    });

    test('saved and restored; default normal', () async {
      final store = FakeSettings();
      final o = FakeOutput();
      final pl = PlayerController(
        output: o,
        files: FakeFiles(),
        arm: ArmController(o),
        settings: store,
        compute: inline,
      );
      await pl.loadSettings();
      expect(pl.polarity, OutputPolarity.normal);
      await pl.setPolarity(OutputPolarity.inverted);
      expect(store.values[PlayerController.polarityKey], 'inverted');

      final o2 = FakeOutput();
      final pl2 = PlayerController(
        output: o2,
        files: FakeFiles(),
        arm: ArmController(o2),
        settings: store,
        compute: inline,
      );
      await pl2.loadSettings();
      expect(pl2.polarity, OutputPolarity.inverted);
      pl.dispose();
      pl2.dispose();
    });

    test('changes while playing apply at once, without a restart', () async {
      out.aheadLimit = 12000;
      await player.load('song.mid', twoSecondSong());
      await arm.arm();
      await player.play();
      out.playedFrames = 36000; // 0.75 s played: pulses are sounding
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final switchFrom = out.samples.length;
      await player.setPolarity(OutputPolarity.inverted);
      expect(player.polarity, OutputPolarity.inverted);
      out.playedFrames = 96000;
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(out.starts, 1); // no restart
      // Before the switch pulses go up first; after it, down first.
      final before = out.samples
          .sublist(0, switchFrom)
          .lastWhere((v) => v != 0);
      expect(before, isNot(0));
      final firstUp = out.samples.firstWhere((v) => v != 0);
      expect(firstUp, greaterThan(0));
      final after = out.samples
          .skip(switchFrom + PlayerController.chunkFrames + 1200)
          .firstWhere((v) => v != 0);
      expect(after, lessThan(0));
    });
  });
}

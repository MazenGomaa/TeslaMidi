import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import '../../core/midi/channel_info.dart';
import '../../core/midi/midi_song.dart';
import '../../core/midi/smf_parser.dart';
import '../../core/profile/builtin_profiles.dart';
import '../../core/profile/profile.dart';
import '../../core/render/pulse_renderer.dart';
import '../../core/render/waveform_renderer.dart';
import '../../core/safety/safety_engine.dart' show Verdict;
import '../../core/tools/test_signals.dart';
import '../../core/tools/wav.dart';
import '../../core/safety/safety_settings.dart';
import '../../core/song_render.dart';
import '../../core/song_settings.dart';
import '../../core/synth/music_settings.dart';
import '../../core/synth/burst_generator.dart';
import '../../core/synth/range_fit.dart';
import '../output/arm_controller.dart';
import '../output/audio_output.dart';
import '../storage/profile_store.dart';
import '../storage/recent_files.dart';
import '../storage/song_settings_store.dart';

enum PlayerState { empty, loading, ready, playing, paused }

/// File player: event pass on load, a RenderPlan per play/resume, PCM chunks
/// fed to the output a little ahead of the play head.
class PlayerController extends ChangeNotifier {
  /// Frames per write (≈ 0.1 s at 48 kHz).
  static const int chunkFrames = 4800;
  static const Duration pollInterval = Duration(milliseconds: 100);

  final AudioOutput output;
  final FileSource files;
  final ArmController arm;
  final SettingsStore? settings;

  /// User + built-in profiles. Null: built-ins only (tests).
  final ProfileStore? profileStore;

  /// Per-song settings. Null: nothing is remembered (tests).
  final SongSettingsStore? songStore;

  /// Recent files for the Library. Null: none kept (tests).
  final RecentFiles? recent;
  final Future<T> Function<T>(T Function() work) _compute;

  PlayerController({
    required this.output,
    required this.files,
    required this.arm,
    this.settings,
    this.profileStore,
    this.songStore,
    this.recent,
    Future<T> Function<T>(T Function() work)? compute,
  }) : _compute = compute ?? _isolateRun {
    _eventSub = output.events.listen(_onOutputEvent);
  }

  /// Output polarity for the connected receiver (signal-design.md §3a).
  /// Saved on the device; changeable only while not playing.
  OutputPolarity polarity = OutputPolarity.normal;

  Future<void> loadSettings() async {
    final saved = await settings?.getString(polarityKey);
    polarity = saved == OutputPolarity.inverted.name
        ? OutputPolarity.inverted
        : OutputPolarity.normal;
    // The last profile used, so the app starts where it was left.
    final last = await settings?.getString(lastProfileKey);
    final entry = last == null
        ? null
        : profileEntries.where((e) => e.id == last).firstOrNull;
    if (entry != null) {
      profile = entry.profile;
      profileId = entry.id;
    }
    notifyListeners();
  }

  static const String polarityKey = 'outputPolarity';
  static const String lastProfileKey = 'lastProfile';

  /// Changes polarity; while playing it applies at once (live switch).
  Future<void> setPolarity(OutputPolarity p) async {
    if (state == PlayerState.loading) return;
    polarity = p;
    notifyListeners();
    await settings?.setString(polarityKey, p.name);
    if (state == PlayerState.playing) await _liveSwitch();
  }

  static Future<T> _isolateRun<T>(T Function() work) => Isolate.run(work);

  late final StreamSubscription<OutputEvent> _eventSub;
  Timer? _poll;
  int _session = 0;

  PlayerState state = PlayerState.empty;
  String? songName;
  String? message;
  MidiSong? _song;
  EventPass? _pass;
  int? _sampleRate;

  /// Output rate in use (null until the first song loads).
  int? get sampleRate => _sampleRate;

  List<StoredProfile> get profileEntries =>
      profileStore?.all ??
      [
        for (final p in builtInProfiles.where((p) => p.supportedNow))
          StoredProfile('builtin:${p.name}', p),
      ];
  List<Profile> get profiles => [for (final e in profileEntries) e.profile];
  late Profile profile = profiles.first;
  late String profileId = profileEntries.first.id;

  /// This song's settings (transpose, tempo, mutes/solos, repeat, loop).
  SongSettings songSettings = const SongSettings();
  String? _songKey;

  /// The profile with this song's settings applied: what is rendered.
  /// Test waveforms (developer options) are one voice only.
  Profile get effectiveProfile {
    final p = _withShift(_baseProfile, autoShift);
    return waveform == TestWaveform.none
        ? p
        : p.copyWith(music: p.music.copyWith(polyphony: 1), builtIn: p.builtIn);
  }

  // ---- developer options (music-and-profiles.md §4) ----

  /// Test waveform instead of the pulse train (signal-design.md §5).
  TestWaveform waveform = TestWaveform.none;

  /// Forced output rate, or null for the device's native rate.
  int? forcedRate;

  Future<void> setWaveform(TestWaveform w) async {
    if (waveform == w) return;
    waveform = w;
    await _settingsChanged();
  }

  /// Applies when nothing is playing (the track is opened at one rate).
  Future<void> setForcedRate(int? rate) async {
    if (forcedRate == rate) return;
    forcedRate = rate;
    if (state == PlayerState.playing) {
      message = 'The new sample rate applies after Stop.';
      notifyListeners();
      return;
    }
    _sampleRate = rate ?? await output.nativeSampleRate();
    if (_song != null) {
      await _settingsChanged();
    } else {
      notifyListeners();
    }
  }

  PulseRenderer _rendererFor(RenderPlan plan, Profile p, int rate) =>
      waveform == TestWaveform.none
      ? PulseRenderer(p.shape, rate, polarity: polarity)
      : WaveformRenderer(
          waveform,
          p.shape,
          rate,
          segments: _pass?.segments ?? const [],
          songZero: plan.songZero,
          songStart: plan.songStart,
          polarity: polarity,
        );

  /// Loads a bench test signal like a song (same safety engine and output).
  Future<void> loadTestSignal(TestSignal s, {double rate = 100}) async {
    if (state == PlayerState.playing || state == PlayerState.loading) return;
    final r = _sampleRate ??= forcedRate ?? await output.nativeSampleRate();
    final w = effectiveProfile.shape.width;
    final pass = switch (s) {
      TestSignal.singlePulse => singlePulsePass(r, w),
      TestSignal.fixedRate => fixedRatePass(r, w, rate),
      TestSignal.sweep => sweepPass(r, w),
    };
    _song = null;
    _channels = null;
    _songKey = null;
    _pass = pass;
    _passTempo = 1;
    autoShift = 0;
    songSettings = const SongSettings();
    songName = switch (s) {
      TestSignal.singlePulse => 'Test: single pulse every second',
      TestSignal.fixedRate => 'Test: ${rate.round()} pulses per second',
      TestSignal.sweep => 'Test: sweep 60 to 1000 Hz',
    };
    graph = BpsGraph.from(RenderPlan.from(pass, safety));
    position = 0;
    _base = PlaybackStats.zero;
    state = PlayerState.ready;
    message = null;
    notifyListeners();
  }

  RenderPlan? _lastPlan;
  double _lastOutTime = 0;

  /// The last [max] safety decisions up to the play position (raw event
  /// log), newest last; times in song seconds.
  List<({double time, Verdict verdict})> eventLog({int max = 200}) {
    final plan = _lastPlan;
    if (plan == null) return const [];
    final all =
        <({double time, Verdict verdict})>[
            for (final t in plan.accepted) (time: t, verdict: Verdict.accepted),
            for (final t in plan.droppedGap)
              (time: t, verdict: Verdict.droppedGap),
            for (final t in plan.droppedLimit)
              (time: t, verdict: Verdict.droppedLimit),
          ].where((e) => e.time <= _lastOutTime).toList()
          ..sort((a, b) => a.time.compareTo(b.time));
    final tail = all.length > max ? all.sublist(all.length - max) : all;
    return [
      for (final e in tail)
        (time: e.time - plan.songZero + plan.songStart, verdict: e.verdict),
    ];
  }

  /// The whole song as pulse audio (current profile, limits, polarity),
  /// saved where the user chooses. Returns a message for the user.
  Future<String> exportWav() async {
    final pass = _pass;
    final rate = _sampleRate;
    if (pass == null || rate == null) return 'Open a song first.';
    final p = effectiveProfile;
    final safetyNow = safety;
    final wave = waveform;
    final pol = polarity;
    final bytes = await _compute(() {
      final plan = RenderPlan.from(pass, safetyNow);
      final renderer = wave == TestWaveform.none
          ? PulseRenderer(p.shape, rate, polarity: pol)
          : WaveformRenderer(
              wave,
              p.shape,
              rate,
              segments: pass.segments,
              songZero: plan.songZero,
              songStart: plan.songStart,
              polarity: pol,
            );
      final tl = PlaybackTimeline(plan, renderer);
      final mono = Float32List(tl.totalFrames);
      for (var f = 0; f < mono.length; f += 48000) {
        final c = tl.chunk(f, 48000);
        for (var i = 0; i < c.length ~/ 2; i++) {
          mono[f + i] = c[2 * i];
        }
      }
      return encodeWav16(mono, rate);
    });
    final base = (songName ?? 'song').replaceAll(
      RegExp(r'\.(mid|midi|rmi)$', caseSensitive: false),
      '',
    );
    final ok = await files.save('$base.wav', 'audio/wav', bytes);
    return ok ? 'Exported $base.wav.' : 'Not saved.';
  }

  /// Octave shift chosen to fit the song into the note range (0 when the
  /// song settings turn it off). Recomputed when the song or profile changes.
  int autoShift = 0;

  /// The profile with this song's settings, before the octave fit.
  Profile get _baseProfile => profile.copyWith(
    music: songSettings.applyTo(profile),
    builtIn: profile.builtIn,
  );

  static Profile _withShift(Profile p, int shift) => p.copyWith(
    music: p.music.copyWith(
      transpose: (p.music.transpose + shift).clamp(
        -MusicSettings.maxTranspose,
        MusicSettings.maxTranspose,
      ),
    ),
    builtIn: p.builtIn,
  );

  /// Event pass, octave fit and the whole-song BPS graph; pure, so it runs
  /// in an isolate.
  static (EventPass, int, BpsGraph) _passFor(
    MidiSong song,
    Profile base,
    SongSettings fit,
    int rate,
  ) {
    final shift = fit.autoOctave
        ? bestShift(song, base.music, keyChange: fit.keyChange)
        : 0;
    final p = _withShift(base, shift);
    final pass = EventPass.run(song, p, rate);
    final graph = BpsGraph.from(
      RenderPlan.from(pass, p.effectiveSafety().settings),
    );
    return (pass, shift, graph);
  }

  /// Accepted / dropped pulses over the whole song (screens.md §1).
  BpsGraph? graph;

  /// The current play session's output: one segment per live change.
  PlaybackTimeline? _timeline;

  /// Next frame to render (frames rendered so far, incl. one in flight).
  int _nextFrame = 0;

  /// Tempo of the current event pass (positions are in its playback time).
  double _passTempo = 1.0;
  bool _allWritten = false;

  /// Position and duration in playback seconds (tempo applied).
  double position = 0;
  double get duration => _pass?.songDuration ?? 0;

  /// The loaded song, if any (for the note view and channel list).
  MidiSong? get song => _song;

  /// Channels that have notes, for the song settings (computed once per
  /// song).
  List<ChannelInfo> get channels =>
      _channels ??= _song == null ? const [] : channelSummaries(_song!);
  List<ChannelInfo>? _channels;

  /// Who held each voice when, in playback seconds (note view).
  List<VoiceSegment> get segments => _pass?.segments ?? const [];

  /// Tempo of the current pass: song seconds = playback seconds × tempo.
  double get passTempo => _passTempo;

  /// Counters from earlier play segments (before a pause) plus the current one.
  PlaybackStats _base = PlaybackStats.zero;

  /// Output buffer underruns (audible gaps) in this play session, and those
  /// from earlier segments.
  int dropouts = 0;
  int _dropoutBase = 0;
  PlaybackStats stats = PlaybackStats.zero;

  SafetySettings get safety => profile.effectiveSafety().settings;
  List<String> get safetyNotes => profile.effectiveSafety().notes;

  // ---- loading ----

  Future<void> openPicked() async {
    try {
      final f = await files.pick();
      if (f != null) await load(f.name, f.bytes);
    } on FileReadException catch (e) {
      _fail(e.message);
    }
  }

  Future<void> openIncoming() async {
    try {
      final f = await files.takeIncoming();
      if (f != null) await load(f.name, f.bytes);
    } on FileReadException catch (e) {
      _fail(e.message);
    }
  }

  Future<void> load(String name, Uint8List bytes) async {
    await stop(byUser: false);
    state = PlayerState.loading;
    songName = name;
    message = null;
    notifyListeners();
    try {
      final rate = _sampleRate ??=
          forcedRate ?? await output.nativeSampleRate();
      final key = songKey(bytes);
      final remembered = songStore?.get(key);
      // A song opened for the first time remembers the current profile.
      songSettings = remembered ?? SongSettings(profileId: profileId);
      final saved = remembered?.profileId;
      final entry = saved == null
          ? null
          : profileEntries.where((e) => e.id == saved).firstOrNull;
      if (entry != null) {
        profile = entry.profile;
        profileId = entry.id;
      }
      final base = _baseProfile;
      final fit = songSettings;
      final result = await _compute(() {
        final song = parseMidi(bytes);
        final (pass, shift, graph) = _passFor(song, base, fit, rate);
        return (song, pass, shift, graph);
      });
      _song = result.$1;
      _channels = null;
      _pass = result.$2;
      autoShift = result.$3;
      graph = result.$4;
      _passTempo = base.music.tempo;
      _songKey = key;
      await _saveSongSettings();
      await _rememberLastSong(name, bytes);
      await recent?.add(key, name, bytes);
      position = 0;
      _base = PlaybackStats.zero;
      dropouts = _dropoutBase = 0;
      stats = PlaybackStats.zero;
      state = PlayerState.ready;
      if (_song!.notes.isEmpty) message = 'This file has no notes.';
    } on MidiParseException catch (e) {
      _song = null;
      _pass = null;
      _fail(e.message);
      return;
    }
    notifyListeners();
  }

  /// Call after profiles were added, edited or deleted: the current one is
  /// re-read (an edit applies at once, also while playing).
  Future<void> profilesChanged() async {
    final entry = profileEntries.where((e) => e.id == profileId).firstOrNull;
    if (entry == null) {
      // Deleted: back to the first profile.
      final first = profileEntries.first;
      await selectProfile(first.profile, id: first.id);
      return;
    }
    if (!identical(entry.profile, profile)) {
      profile = entry.profile;
      await _settingsChanged();
    } else {
      notifyListeners();
    }
  }

  /// Selects a profile (by store id when given). Allowed while playing:
  /// playback restarts at the current position (resume rule).
  Future<void> selectProfile(Profile p, {String? id}) async {
    if (state == PlayerState.loading) return;
    profile = p;
    profileId =
        id ??
        profileEntries
            .firstWhere(
              (e) => identical(e.profile, p),
              orElse: () => StoredProfile('builtin:${p.name}', p),
            )
            .id;
    songSettings = songSettings.copyWith(profileId: profileId);
    await settings?.setString(lastProfileKey, profileId);
    await _saveSongSettings();
    await _settingsChanged();
  }

  /// Changes this song's settings. Allowed while playing: playback restarts
  /// at the same musical position (0.5 s exact zero, full buckets).
  Future<void> setSongSettings(SongSettings s) async {
    if (state == PlayerState.loading) return;
    final oldTempo = songSettings.tempo;
    songSettings = s;
    // Keep the musical position when the tempo changes.
    position = position * oldTempo / s.tempo;
    await _saveSongSettings();
    await _settingsChanged();
  }

  /// Moves the play position (seconds of playback). While playing, output
  /// restarts there after 0.5 s of exact zero with full buckets.
  Future<void> seek(double seconds) async {
    if (_pass == null || state == PlayerState.loading) return;
    final target = seconds.clamp(0.0, duration).toDouble();
    if (state == PlayerState.playing) {
      await _endSegment();
      state = PlayerState.paused;
      position = target;
      await play();
    } else {
      position = target;
      notifyListeners();
    }
  }

  /// Jumps by [delta] seconds (±10 s buttons).
  Future<void> skip(double delta) => seek(position + delta);

  /// Back to the start (same rule as any seek).
  Future<void> rewind() => seek(0);

  /// Repeat: off → song → A–B (A–B only when both points are set).
  Future<void> setRepeat(RepeatMode m) =>
      setSongSettings(songSettings.copyWith(repeat: m));

  /// Sets loop point A or B at the play position (stored in song seconds
  /// at tempo 100 %, so they survive tempo changes).
  Future<void> setLoopPoint({required bool a}) {
    final at = position * _passTempo;
    var s = a
        ? songSettings.copyWith(loopA: at)
        : songSettings.copyWith(loopB: at);
    final la = s.loopA, lb = s.loopB;
    if (la != null && lb != null && lb <= la) {
      // Keep A before B: the new point replaces the other end.
      s = a ? s.copyWith(loopB: null) : s.copyWith(loopA: null);
    }
    return setSongSettings(s);
  }

  Future<void> clearLoop() => setSongSettings(
    songSettings.copyWith(loopA: null, loopB: null, repeat: RepeatMode.off),
  );

  /// A–B loop in playback seconds, when set and active.
  ({double a, double b})? get activeLoop {
    final la = songSettings.loopA, lb = songSettings.loopB;
    if (songSettings.repeat != RepeatMode.ab || la == null || lb == null) {
      return null;
    }
    if (lb <= la) return null;
    return (a: la / _passTempo, b: lb / _passTempo);
  }

  /// Rebuilds the event pass. While playing, the change takes effect at
  /// once without silence: the safety engine's state carries over and the
  /// switch happens between pulses (core `RenderPlan.continued`).
  Future<void> _settingsChanged() async {
    final song = _song;
    if (song == null) {
      notifyListeners();
      return;
    }
    final rate = _sampleRate!;
    final base = _baseProfile;
    final fit = songSettings;
    final (pass, shift, g) = await _compute(
      () => _passFor(song, base, fit, rate),
    );
    autoShift = shift;
    graph = g;
    final p = effectiveProfile;
    if (state == PlayerState.playing) {
      _applyLive(pass, p.music.tempo);
    } else {
      _pass = pass;
      _passTempo = p.music.tempo;
      position = position.clamp(0.0, duration).toDouble();
    }
    notifyListeners();
  }

  /// Live switch with the current pass (e.g. polarity changed).
  Future<void> _liveSwitch() async {
    final pass = _pass;
    if (pass != null) _applyLive(pass, _passTempo);
    notifyListeners();
  }

  void _applyLive(EventPass pass, double tempo) {
    final tl = _timeline;
    final rate = _sampleRate!;
    if (tl == null) return;
    final at = tl.switchPoint(_nextFrame);
    final t = at / rate;
    // Same musical position in the new pass (tempo may have changed).
    final songAt = tl.songTimeAt(t) * _passTempo / tempo;
    final p = effectiveProfile;
    final plan = RenderPlan.continued(
      tl.current,
      pass,
      p.effectiveSafety().settings,
      at: t,
      songAt: songAt,
    );
    tl.add(at, plan, _rendererFor(plan, p, rate));
    _lastPlan = plan;
    _pass = pass;
    _passTempo = tempo;
    if (_allWritten && _nextFrame < tl.totalFrames) {
      // The song got longer (slower tempo) after everything was written.
      _allWritten = false;
      unawaited(_feed(_session));
    }
  }

  static const String lastSongNameKey = 'lastSongName';

  File? get _lastSongFile {
    final dir = songStore?.file.parent;
    return dir == null ? null : File('${dir.path}/last_song.mid');
  }

  /// Keeps a copy of the last opened song so the app reopens with it.
  Future<void> _rememberLastSong(String name, Uint8List bytes) async {
    final f = _lastSongFile;
    if (f == null) return;
    try {
      await f.parent.create(recursive: true);
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsBytes(bytes, flush: true);
      await tmp.rename(f.path);
      await settings?.setString(lastSongNameKey, name);
    } on FileSystemException {
      // Not remembering the last song is not worth an error message.
    }
  }

  /// Reopens the last song at app start (output stays disarmed).
  Future<void> restoreLastSong() async {
    final f = _lastSongFile;
    if (_song != null || f == null || !f.existsSync()) return;
    final name = await settings?.getString(lastSongNameKey) ?? 'Last song';
    await load(name, await f.readAsBytes());
  }

  Future<void> _saveSongSettings() async {
    final key = _songKey;
    if (key == null) return;
    await songStore?.put(key, songName ?? '', songSettings);
  }

  // ---- transport ----

  bool get canPlay =>
      arm.armed &&
      (state == PlayerState.ready || state == PlayerState.paused) &&
      (_pass?.events.isNotEmpty ?? false);

  /// Called before the player starts output (live mode stops first: only
  /// one source outputs at a time).
  Future<void> Function()? beforePlay;

  Future<void> play() async {
    if (!canPlay) return;
    await beforePlay?.call();
    final pass = _pass!;
    final rate = _sampleRate!;
    final plan = RenderPlan.from(pass, safety, songStart: position);
    final timeline = PlaybackTimeline(
      plan,
      _rendererFor(plan, effectiveProfile, rate),
    );
    _lastPlan = plan;
    final started = await output.start(rate);
    if (started != StartResult.ok) {
      message = started == StartResult.noFocus
          ? 'Another app has the audio focus. Close it and try again.'
          : 'Not armed.';
      notifyListeners();
      return;
    }
    final session = ++_session;
    _timeline = timeline;
    _nextFrame = 0;
    _allWritten = false;
    state = PlayerState.playing;
    message = null;
    arm.outputActive = true;
    notifyListeners();
    _poll = Timer.periodic(pollInterval, (_) => _tick(session));
    unawaited(_feed(session));
  }

  Future<void> _feed(int session) async {
    final timeline = _timeline!;
    while (session == _session && _nextFrame < timeline.totalFrames) {
      if (!arm.armed) return;
      final data = timeline.chunk(_nextFrame, chunkFrames);
      _nextFrame += data.length ~/ 2;
      final ok = await output.write(data);
      if (!ok || session != _session) return;
    }
    if (session == _session) _allWritten = true;
  }

  Future<void> _tick(int session) async {
    if (session != _session) return;
    final frames = await output.playbackFrames();
    if (session != _session) return;
    final timeline = _timeline!;
    final outTime = frames / _sampleRate!;
    _lastOutTime = outTime;
    final s = timeline.statsAt(outTime);
    stats = _sum(_base, s);
    final under = await output.underruns();
    if (session != _session) return;
    dropouts = _dropoutBase + under;
    position = timeline.songTimeAt(outTime).clamp(0, duration).toDouble();
    arm.markOutput();
    final loop = activeLoop;
    if (loop != null && position >= loop.b) {
      // A–B: back to A by the resume rule (0.5 s zero, full buckets).
      await seek(loop.a);
      return;
    }
    if (_allWritten && frames >= timeline.totalFrames) {
      await _endSegment();
      position = 0;
      if (songSettings.repeat == RepeatMode.song && arm.armed) {
        state = PlayerState.paused;
        notifyListeners();
        await play();
        return;
      }
      state = PlayerState.ready;
      message = 'Finished.';
    }
    notifyListeners();
  }

  /// Pause: stop output at once and remember the song position. Resume
  /// starts with 0.5 s of silence and full buckets (RenderPlan).
  Future<void> pause() async {
    if (state != PlayerState.playing) return;
    await _endSegment();
    state = PlayerState.paused;
    notifyListeners();
  }

  /// Stop: exact zero at once, back to the start, and disarm (user decision
  /// Q-S6, 2026-10-14). Pause (the Play button) keeps the app armed.
  Future<void> stop({bool byUser = true}) async {
    await _endSegment();
    if (state == PlayerState.paused || state == PlayerState.playing) {
      state = PlayerState.ready;
    }
    position = 0;
    _base = PlaybackStats.zero;
    dropouts = _dropoutBase = 0;
    if (byUser) {
      message = null; // the Arm card shows "Stopped." as the disarm reason
      await arm.disarm('Stopped.');
    }
    notifyListeners();
  }

  Future<void> _endSegment() async {
    _session++;
    _poll?.cancel();
    _poll = null;
    arm.outputActive = false;
    await output.stop();
    if (_timeline != null) {
      _base = stats;
      _dropoutBase = dropouts;
      _timeline = null;
    }
  }

  Future<void> _onOutputEvent(OutputEvent e) async {
    switch (e) {
      case OutputEvent.focusLoss:
        await _halt('Stopped: another app took the audio focus.');
      case OutputEvent.deviceChange:
        await _halt('Stopped: the audio output device changed.');
      case OutputEvent.noisy:
        // Stop, and like every Stop, disarm (Q-S6).
        await _halt('Stopped: audio output disconnected.');
      case OutputEvent.notificationStop:
        await _halt('Stopped from the notification.');
      case OutputEvent.fileOpened:
        if (state != PlayerState.playing) await openIncoming();
    }
  }

  Future<void> _halt(String reason, {bool disarm = true}) async {
    await _endSegment();
    if (state == PlayerState.playing) state = PlayerState.paused;
    message = reason;
    if (disarm) await arm.disarm(reason);
    notifyListeners();
  }

  void _fail(String text) {
    state = _song == null ? PlayerState.empty : PlayerState.ready;
    message = text;
    notifyListeners();
  }

  static PlaybackStats _sum(PlaybackStats a, PlaybackStats b) => PlaybackStats(
    sent: a.sent + b.sent,
    droppedGap: a.droppedGap + b.droppedGap,
    droppedLimit: a.droppedLimit + b.droppedLimit,
    bps: b.bps,
  );

  @override
  void dispose() {
    _session++;
    _poll?.cancel();
    unawaited(_eventSub.cancel());
    super.dispose();
  }
}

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
import '../../core/safety/safety_engine.dart' show Verdict;
import '../../core/tools/wav.dart';
import '../../core/safety/safety_settings.dart';
import '../../core/song_render.dart';
import '../../core/song_settings.dart';
import '../../core/synth/music_settings.dart';
import '../../core/synth/burst_generator.dart';
import '../../core/synth/range_fit.dart';
import '../output/arm_controller.dart';
import '../output/audio_output.dart';
import '../output/output_session.dart';
import '../storage/profile_store.dart';
import '../storage/recent_files.dart';
import '../storage/song_settings_store.dart';

enum PlayerState { empty, loading, ready, playing, paused }

/// One song of a [Playlist]: its name and how to read it.
class PlaylistEntry {
  final String name;
  final Future<Uint8List?> Function() read;
  const PlaylistEntry(this.name, this.read);
}

/// The list a song was opened from (a folder, Classics, built-in tunes, a
/// Recent snapshot): ⏮ / ⏭ and Repeat All move through it, wrapping round
/// (user 2026-10-18).
class Playlist {
  final String label;
  final List<PlaylistEntry> entries;
  const Playlist(this.label, this.entries);
}

/// File player: event pass on load, a RenderPlan per play/resume, PCM chunks
/// fed to the output a little ahead of the play head.
class PlayerController extends ChangeNotifier implements OutputClient {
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
    arm.addListener(_followArm);
  }

  /// Disarm while playing (the rail switch, idle, Stop elsewhere): exact
  /// zero and Paused at the position, so nothing stays "playing" without
  /// output (device test 2026-10-18: the Library stayed blocked).
  void _followArm() {
    if (!arm.armed && (state == PlayerState.playing || _starting)) {
      unawaited(_halt(arm.disarmReason ?? 'Disarmed.'));
    }
  }

  /// Output polarity for the connected receiver (signal-design.md §3a).
  /// Saved on the device; changeable only while not playing.
  OutputPolarity polarity = OutputPolarity.normal;

  Future<void> loadSettings() async {
    repeatAll = await settings?.getString(repeatAllKey) == 'true';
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

  /// Output token while this player holds the output ([OutputSession]).
  int? _out;

  /// True from Play until the track has started (a second tap is ignored;
  /// Pause, Stop and Disarm cancel the start).
  bool _starting = false;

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
  Profile get effectiveProfile => _withShift(_baseProfile, autoShift);

  /// Forced output rate (Settings → Output), or null for the device's
  /// native rate.
  int? forcedRate;

  /// Exact zero before output starts (Output → Silence before playing);
  /// live mode and the generator use it too.
  double leadIn = startSilence;

  /// True once a play's sound has started (after the lead-in): the note
  /// display only runs ahead between updates from then on (2026-10-18: it
  /// crept forward during the silence and snapped back).
  bool get soundStarted {
    final tl = _timeline;
    if (state != PlayerState.playing || tl == null) return false;
    return _lastOutTime >= tl.soundStart;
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
      PulseRenderer(p.shape, rate, polarity: polarity);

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
    final pol = polarity;
    final bytes = await _compute(() {
      final plan = RenderPlan.from(pass, safetyNow);
      final renderer = PulseRenderer(p.shape, rate, polarity: pol);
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

  /// Tracks that have notes (computed once per song).
  List<TrackInfo> get tracks =>
      _tracks ??= _song == null ? const [] : trackSummaries(_song!);
  List<TrackInfo>? _tracks;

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

  /// Incremented by every [load]: an older load that finishes later is
  /// dropped (two quick taps never mix name and song).
  int _loadGen = 0;

  Future<void> load(String name, Uint8List bytes) async {
    final gen = ++_loadGen;
    await stop(byUser: false);
    if (gen != _loadGen) return;
    // A file opened on its own has no list; [openFrom] sets it back.
    playlist = null;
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
      if (gen != _loadGen) return;
      _song = result.$1;
      _channels = null;
      _tracks = null;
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
      if (gen != _loadGen) return;
      _song = null;
      _pass = null;
      _fail(e.message);
      return;
    } catch (e) {
      // Storage, platform or isolate errors: never stuck in "loading"
      // with every control dead (review M4).
      if (gen != _loadGen) return;
      _song = null;
      _pass = null;
      _fail('Cannot open $name: $e');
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

  // ---- drag the note display to seek (user 2026-10-18) ----

  bool _scrubResume = false;

  /// True while the user drags the note display.
  bool scrubbing = false;

  /// Starts a drag: output stops at once (exact zero); playback resumes on
  /// release if it was playing.
  Future<void> beginScrub() async {
    if (_pass == null || state == PlayerState.loading) return;
    _scrubResume = state == PlayerState.playing;
    if (_scrubResume) {
      await _endSegment();
      state = PlayerState.paused;
    }
    scrubbing = true;
    notifyListeners();
  }

  /// Moves the play position while dragging (no output).
  void scrubTo(double seconds) {
    if (!scrubbing) return;
    position = seconds.clamp(0.0, duration).toDouble();
    notifyListeners();
  }

  /// Release: snaps to the nearest voiced note start ([snapToNote]) and
  /// resumes if it was playing (lead-in silence, full buckets).
  Future<void> endScrub() async {
    if (!scrubbing) return;
    scrubbing = false;
    position = snapToNote(segments, position);
    if (_scrubResume && arm.armed) {
      _scrubResume = false;
      await play();
    } else {
      _scrubResume = false;
      notifyListeners();
    }
  }

  /// Jumps by [delta] seconds (±10 s buttons).
  Future<void> skip(double delta) => seek(position + delta);

  /// Back to the start (same rule as any seek).
  Future<void> rewind() => seek(0);

  /// Repeat: off → song → A–B (A–B only when both points are set).
  Future<void> setRepeat(RepeatMode m) async {
    if (repeatAll) await setRepeatAll(false);
    await setSongSettings(songSettings.copyWith(repeat: m));
  }

  // ---- playlist: ⏮ / ⏭, Repeat All (user 2026-10-18) ----

  static const String repeatAllKey = 'repeatAll';

  /// Repeat All: at the end of a song, the next song of [playlist] plays.
  /// A player setting (not per song), saved on the device.
  bool repeatAll = false;

  Future<void> setRepeatAll(bool on) async {
    repeatAll = on;
    if (on && songSettings.repeat != RepeatMode.off) {
      await setSongSettings(songSettings.copyWith(repeat: RepeatMode.off));
    }
    notifyListeners();
    await settings?.setString(repeatAllKey, '$on');
  }

  /// The list the current song was opened from; null: a single file (⏭
  /// then goes through a snapshot of Recent).
  Playlist? playlist;
  int playlistIndex = 0;

  /// Opens entry [index] of [list] and makes it the current playlist.
  Future<void> openFrom(Playlist list, int index) async {
    playlist = list;
    playlistIndex = index;
    await _openEntry(autoplay: false);
  }

  bool get hasPlaylist =>
      (playlist?.entries.length ?? recent?.items.length ?? 0) > 1;

  /// ⏭: the next song of the playlist (wraps); keeps playing if it was.
  Future<void> next() => _step(1, autoplay: state == PlayerState.playing);

  /// ⏮: back to the start if more than 3 s in, else the previous song.
  Future<void> previous() async {
    if (position > 3) {
      await seek(0);
      return;
    }
    await _step(-1, autoplay: state == PlayerState.playing);
  }

  Future<void> _step(int delta, {required bool autoplay}) async {
    if (playlist == null) {
      // A single picked file: a snapshot of Recent, from this song.
      final items = recent?.items ?? const [];
      if (items.isEmpty) return;
      playlist = Playlist('Recent', [
        for (final r in items) PlaylistEntry(r.name, () => recent!.read(r)),
      ]);
      final i = items.indexWhere((r) => r.key == _songKey);
      playlistIndex = i < 0 ? 0 : i;
    }
    final n = playlist!.entries.length;
    if (n == 0) return;
    playlistIndex = (playlistIndex + delta) % n;
    if (playlistIndex < 0) playlistIndex += n;
    await _openEntry(autoplay: autoplay);
  }

  Future<void> _openEntry({required bool autoplay}) async {
    final e = playlist!.entries[playlistIndex];
    final Uint8List? bytes;
    try {
      bytes = await e.read();
    } on FileReadException catch (x) {
      _fail('${e.name}: ${x.message}');
      return;
    }
    if (bytes == null) {
      _fail('${e.name}: cannot read the file.');
      return;
    }
    final keep = playlist;
    final keepIndex = playlistIndex;
    await load(e.name, bytes);
    playlist = keep; // load() resets it for single files
    playlistIndex = keepIndex;
    if (autoplay && arm.armed && canPlay) await play();
  }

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
  ///
  /// Changes that come while a pass runs (a slider drag) are coalesced:
  /// one more pass with the newest settings runs after it, so an older
  /// pass is never applied last (review H4).
  Future<void> _settingsChanged() {
    if (_passLoop != null) {
      _passAgain = true;
      notifyListeners();
      return _passLoop!;
    }
    return _passLoop = () async {
      try {
        do {
          _passAgain = false;
          await _runPass();
        } while (_passAgain);
      } finally {
        _passLoop = null;
      }
    }();
  }

  Future<void>? _passLoop;
  bool _passAgain = false;

  Future<void> _runPass() async {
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
    // A newer song, or newer settings that will get their own pass.
    if (!identical(_song, song) || _passAgain) return;
    if (state == PlayerState.loading) return;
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
    final Uint8List bytes;
    try {
      bytes = await f.readAsBytes();
    } on FileSystemException {
      return; // the startup chain goes on ("open with" still runs)
    }
    await load(name, bytes);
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

  Future<void> play() async {
    if (!canPlay || _starting) return;
    // Takes the output before any await: live mode or the generator stop
    // at once (only one source outputs at a time).
    final token = arm.session.claim(this);
    _out = token;
    _starting = true;
    final rate = _sampleRate!;
    // The whole-song safety pass runs off the UI isolate (≈ 20 ms even for a
    // short song: a visible stall on Play). Settings changed meanwhile:
    // build again with the new pass.
    RenderPlan plan;
    EventPass pass;
    do {
      pass = _pass!;
      plan = await _compute(_planJob(pass, safety, position, leadIn));
      if (_out != token) return; // overtaken while building
    } while (!identical(pass, _pass));
    final timeline = PlaybackTimeline(
      plan,
      _rendererFor(plan, effectiveProfile, rate),
    );
    final started = await arm.session.start(token, rate);
    // Overtaken while starting (Pause, Stop, Disarm, another source).
    if (_out != token || started == null) return;
    _starting = false;
    if (started != StartResult.ok) {
      _out = null;
      message = OutputSession.startMessage(started);
      notifyListeners();
      return;
    }
    _lastPlan = plan;
    final session = ++_session;
    _timeline = timeline;
    _lastOutTime = 0;
    _nextFrame = 0;
    _allWritten = false;
    state = PlayerState.playing;
    message = null;
    notifyListeners();
    _poll?.cancel();
    _poll = Timer.periodic(pollInterval, (_) => _tick(session));
    unawaited(_feed(session));
  }

  /// The plan job for [_compute], built in a static function so the
  /// closure holds only what it needs (an isolate cannot take the
  /// controller with its stream subscriptions).
  static RenderPlan Function() _planJob(
    EventPass pass,
    SafetySettings safety,
    double from,
    double leadIn,
  ) =>
      () => RenderPlan.from(pass, safety, songStart: from, leadIn: leadIn);

  Future<void> _feed(int session) async {
    final timeline = _timeline!;
    final token = _out;
    if (token == null) return;
    while (session == _session && _nextFrame < timeline.totalFrames) {
      if (!arm.armed) return;
      final data = timeline.chunk(_nextFrame, chunkFrames);
      _nextFrame += data.length ~/ 2;
      final ok = await arm.session.write(token, data);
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
    timeline.prune(frames);
    final s = timeline.statsAt(outTime);
    stats = _sum(_base, s);
    final under = await output.underruns();
    if (session != _session) return;
    dropouts = _dropoutBase + under;
    position = timeline.songTimeAt(outTime).clamp(0, duration).toDouble();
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
      if (repeatAll && arm.armed && songSettings.repeat == RepeatMode.off) {
        notifyListeners();
        await _step(1, autoplay: true);
        return;
      }
    }
    notifyListeners();
  }

  /// Pause: stop output at once and remember the song position. Resume
  /// starts with 0.5 s of silence and full buckets (RenderPlan).
  Future<void> pause() async {
    if (_starting) {
      // Pressed again before the track started: cancel the start.
      await _endSegment();
      notifyListeners();
      return;
    }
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

  /// Ends this play segment. Releases the output only if this player still
  /// holds it, so it never stops live mode or the generator (M6).
  Future<void> _endSegment() async {
    final token = _out;
    _dropSegment();
    if (token != null) await arm.session.release(token);
  }

  void _dropSegment() {
    _session++;
    _poll?.cancel();
    _poll = null;
    _out = null;
    _starting = false;
    if (_timeline != null) {
      _base = stats;
      _dropoutBase = dropouts;
      _timeline = null;
    }
  }

  /// Another source started, an Android stop event (the session disarms),
  /// or Stop everywhere: silence is already on its way; Paused here.
  @override
  void outputLost(String? reason) {
    _dropSegment();
    if (state == PlayerState.playing) state = PlayerState.paused;
    if (reason != null) message = reason;
    notifyListeners();
  }

  Future<void> _onOutputEvent(OutputEvent e) async {
    if (e == OutputEvent.fileOpened && state != PlayerState.playing) {
      await openIncoming();
    }
  }

  Future<void> _halt(String reason) async {
    await _endSegment();
    if (state == PlayerState.playing) state = PlayerState.paused;
    message = reason;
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
    _dropSegment();
    arm.removeListener(_followArm);
    unawaited(_eventSub.cancel());
    super.dispose();
  }
}

/// The start of the voiced note nearest to [t] (within [maxDistance]
/// seconds), else [t]. Snapping to a segment start means playing starts on
/// a note that actually sounds.
double snapToNote(
  List<VoiceSegment> segments,
  double t, {
  double maxDistance = 1.0,
}) {
  var best = t;
  var bestD = maxDistance;
  for (final s in segments) {
    final d = (s.start - t).abs();
    if (d < bestD) {
      bestD = d;
      best = s.start;
    }
  }
  return best;
}

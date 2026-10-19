import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import 'app/generator/generator_controller.dart';
import 'app/live/live_controller.dart';
import 'app/live/midi_source.dart';
import 'app/output/arm_controller.dart';
import 'app/output/audio_output.dart';
import 'app/output/output_options.dart';
import 'app/output/volume_guard.dart';
import 'app/player/player_controller.dart';
import 'app/storage/library_folder.dart';
import 'app/storage/profile_store.dart';
import 'app/storage/recent_files.dart';
import 'app/storage/song_settings_store.dart';
import 'app/ui/app_shell.dart';
import 'app/ui/generator/generator_page.dart';
import 'app/ui/library/library_page.dart';
import 'app/ui/live/live_page.dart';
import 'app/ui/player/player_page.dart';
import 'app/ui/profiles/profiles_page.dart';
import 'app/ui/settings/settings_page.dart';
import 'app/ui/theme.dart';
import 'core/render/pulse_shape.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final settings = PlatformSettingsStore();
  final dir = Directory(await settings.filesDir());
  final profiles = ProfileStore(dir);
  final songs = SongSettingsStore(dir);
  final recent = RecentFiles(dir);
  await Future.wait([profiles.load(), songs.load(), recent.load()]);
  runApp(
    TeslaMidiApp(
      output: PlatformAudioOutput(),
      files: PlatformFileSource(),
      settings: settings,
      profileStore: profiles,
      songStore: songs,
      recent: recent,
      midi: PlatformMidiSource(),
    ),
  );
}

class TeslaMidiApp extends StatefulWidget {
  final AudioOutput output;
  final FileSource files;
  final SettingsStore? settings;
  final ProfileStore? profileStore;
  final SongSettingsStore? songStore;
  final RecentFiles? recent;
  final MidiSource? midi;

  const TeslaMidiApp({
    super.key,
    required this.output,
    required this.files,
    this.settings,
    this.profileStore,
    this.songStore,
    this.recent,
    this.midi,
  });

  @override
  State<TeslaMidiApp> createState() => _TeslaMidiAppState();
}

class _TeslaMidiAppState extends State<TeslaMidiApp>
    with WidgetsBindingObserver {
  late final ArmController arm = ArmController(widget.output);
  late final PlayerController player = PlayerController(
    output: widget.output,
    files: widget.files,
    arm: arm,
    settings: widget.settings,
    profileStore: widget.profileStore,
    songStore: widget.songStore,
    recent: widget.recent,
  );
  late final OutputOptions options = OutputOptions(settings: widget.settings);
  late final LiveController live = LiveController(
    output: widget.output,
    arm: arm,
    player: player,
    midi: widget.midi,
  );
  late final GeneratorController gen = GeneratorController(
    output: widget.output,
    arm: arm,
    player: player,
    store: widget.settings,
  );
  late final LibraryFolder folder = LibraryFolder(
    widget.files,
    settings: widget.settings,
  );
  final ValueNotifier<int> _tab = ValueNotifier(0);
  late final ProfileStore _profiles =
      widget.profileStore ?? ProfileStore(Directory.systemTemp);
  late final VolumeGuard volume = VolumeGuard(
    widget.output,
    settings: widget.settings,
  );
  late final Timer _idle;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Disarmed on start, on both sides (CLAUDE.md rule 7).
    unawaited(arm.disarm('Nothing is output until you arm.'));
    // Every second: the auto-disarm time can be as short as 10 s.
    _idle = Timer.periodic(const Duration(seconds: 1), (_) => arm.checkIdle());
    unawaited(volume.load().then((_) => volume.start()));
    options.addListener(_applyOptions);
    unawaited(gen.load());
    unawaited(folder.load());
    // Player, live mode and the generator never output together: each
    // claims the one output (arm.session), which stops the others first.
    // Output options first (the first pass needs the right sample rate),
    // then the last profile, the last song, and an "open with" file (wins).
    unawaited(() async {
      await options.load();
      _applyOptions();
      await player.loadSettings();
      await player.restoreLastSong();
      await player.openIncoming();
    }());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The volume warning polls only while the app is visible.
    if (state == AppLifecycleState.resumed) volume.start();
    if (state == AppLifecycleState.paused) volume.stop();
    // With the screen off the foreground service keeps output running. When
    // the app is closed (engine detached), stop and disarm.
    if (state == AppLifecycleState.detached) {
      unawaited(
        arm.session
            .stopAll()
            .then((_) => player.stop(byUser: false))
            .then((_) => arm.disarm('App closed.')),
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _idle.cancel();
    live.dispose();
    gen.dispose();
    folder.dispose();
    player.dispose();
    volume.dispose();
    options.dispose();
    _tab.dispose();
    arm.dispose();
    super.dispose();
  }

  /// Output options → player (sample rate; live and the generator follow
  /// the player's rate).
  void _applyOptions() {
    unawaited(player.setForcedRate(options.forcedRate));
    player.leadIn = options.leadIn;
    arm.idleTimeout = Duration(seconds: options.idleSeconds);
  }

  /// The warning strip: settings that change how music is output.
  String? _warning() {
    final rate = options.forcedRate;
    final shape = player.profile.shape;
    final custom =
        shape.width != PulseShape.defaultWidth ||
        shape.lobeRatio != PulseShape.defaultLobeRatio ||
        shape.requestedRamp != PulseShape.defaultRamp;
    if (rate == null && !custom) return null;
    return [
      if (rate != null) 'Sample rate forced to $rate Hz.',
      if (custom) 'This profile has a custom pulse shape.',
    ].join(' ');
  }

  /// Stop on every screen: all output to zero at once, then disarm.
  Future<void> _stopAll() async {
    await arm.session.stopAll();
    await player.stop();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Tesla MIDI',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      builder: (context, child) => AppFrame(
        arm: arm,
        onStop: _stopAll,
        warningSource: Listenable.merge([options, player]),
        warning: _warning,
        child: child!,
      ),
      home: AppShell(
        tab: _tab,
        tabs: [
          ShellTab(
            'Player',
            Icons.graphic_eq,
            PlayerPage(player: player, volume: volume),
          ),
          ShellTab(
            'Library',
            Icons.library_music,
            LibraryPage(
              player: player,
              recent: widget.recent,
              folder: folder,
              onOpened: () => _tab.value = 0,
            ),
          ),
          ShellTab('Live', Icons.piano, LivePage(live: live, player: player)),
          ShellTab(
            'Generator',
            Icons.waves,
            GeneratorPage(gen: gen, player: player),
          ),
          ShellTab(
            'Settings',
            Icons.settings,
            SettingsPage(
              player: player,
              volume: volume,
              options: options,
              exportWav: player.exportWav,
              profilesPage: (_) => ProfilesPage(
                store: _profiles,
                player: player,
                files: widget.files,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

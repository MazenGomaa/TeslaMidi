import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import 'app/output/arm_controller.dart';
import 'app/output/audio_output.dart';
import 'app/output/volume_guard.dart';
import 'app/dev/dev_options.dart';
import 'app/live/live_controller.dart';
import 'app/live/midi_source.dart';
import 'app/player/player_controller.dart';
import 'app/storage/profile_store.dart';
import 'app/storage/recent_files.dart';
import 'app/storage/song_settings_store.dart';
import 'app/ui/app_shell.dart';
import 'app/ui/library/library_page.dart';
import 'app/ui/live/live_page.dart';
import 'app/ui/more/dev_page.dart';
import 'app/ui/more/more_page.dart';
import 'app/ui/player/player_page.dart';
import 'app/ui/profiles/profiles_page.dart';
import 'app/ui/theme.dart';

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
  late final DevOptions dev = DevOptions(settings: widget.settings);
  late final LiveController live = LiveController(
    output: widget.output,
    arm: arm,
    player: player,
    midi: widget.midi,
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
    _idle = Timer.periodic(const Duration(seconds: 15), (_) => arm.checkIdle());
    unawaited(volume.load().then((_) => volume.start()));
    unawaited(dev.load().then((_) => _applyDev()));
    dev.addListener(_applyDev);
    player.beforePlay = live.stop;
    // Last profile, then the last song, then an "open with" file (wins).
    unawaited(() async {
      await player.loadSettings();
      await player.restoreLastSong();
      await player.openIncoming();
    }());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // With the screen off the foreground service keeps output running. When
    // the app is closed (engine detached), stop and disarm.
    if (state == AppLifecycleState.detached) {
      unawaited(
        live
            .stop()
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
    player.dispose();
    volume.dispose();
    dev.dispose();
    _tab.dispose();
    arm.dispose();
    super.dispose();
  }

  /// Developer options → player (waveform, sample rate).
  void _applyDev() {
    unawaited(player.setWaveform(dev.waveform));
    unawaited(player.setForcedRate(dev.forcedRate));
  }

  /// Stop on every screen: all output to zero at once, then disarm.
  Future<void> _stopAll() async {
    await live.stop();
    await player.stop();
    await arm.disarm('Stopped.');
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
        warningSource: dev,
        warning: () => dev.changed
            ? 'Developer options are changed from their defaults.'
            : null,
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
              onOpened: () => _tab.value = 0,
            ),
          ),
          ShellTab('Live', Icons.piano, LivePage(live: live, player: player)),
          ShellTab(
            'Profiles',
            Icons.tune,
            ProfilesPage(
              store: _profiles,
              player: player,
              files: widget.files,
              dev: dev,
            ),
          ),
          ShellTab(
            'More',
            Icons.more_horiz,
            MorePage(
              player: player,
              volume: volume,
              dev: dev,
              exportWav: player.exportWav,
              devPage: (_) => DevPage(
                dev: dev,
                player: player,
                live: live,
                onLoaded: () => _tab.value = 0,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

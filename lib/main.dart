import 'dart:async';

import 'package:flutter/material.dart';

import 'app/output/arm_controller.dart';
import 'app/output/audio_output.dart';
import 'app/player/player_controller.dart';
import 'app/player/player_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    TeslaMidiApp(
      output: PlatformAudioOutput(),
      files: PlatformFileSource(),
      settings: PlatformSettingsStore(),
    ),
  );
}

class TeslaMidiApp extends StatefulWidget {
  final AudioOutput output;
  final FileSource files;
  final SettingsStore? settings;

  const TeslaMidiApp({
    super.key,
    required this.output,
    required this.files,
    this.settings,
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
  );
  late final Timer _idle;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Disarmed on start, on both sides (CLAUDE.md rule 7).
    unawaited(arm.disarm('Nothing is output until you arm.'));
    _idle = Timer.periodic(const Duration(seconds: 15), (_) => arm.checkIdle());
    unawaited(player.loadSettings());
    unawaited(player.openIncoming());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Background playback needs the foreground service (M3). Until then, stop
    // and disarm when the app is detached.
    if (state == AppLifecycleState.detached) {
      unawaited(
        player.stop(byUser: false).then((_) => arm.disarm('App closed.')),
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _idle.cancel();
    player.dispose();
    arm.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Tesla MIDI',
      theme: ThemeData(colorSchemeSeed: Colors.indigo, useMaterial3: true),
      darkTheme: ThemeData(
        colorSchemeSeed: Colors.indigo,
        brightness: Brightness.dark,
        useMaterial3: true,
      ),
      home: PlayerScreen(player: player, arm: arm),
    );
  }
}

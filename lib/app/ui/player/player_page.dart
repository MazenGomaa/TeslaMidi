/// Player (docs/design.md §4): song title and settings, profile and
/// polarity, the scope display, seek, transport, meter and counters.
library;

import 'package:flutter/material.dart' hide RepeatMode;

import '../../../core/profile/profile.dart';
import '../../../core/render/pulse_renderer.dart';
import '../../../core/song_settings.dart';
import '../../output/volume_guard.dart';
import '../../player/player_controller.dart';
import '../theme.dart';
import 'scope_display.dart';
import 'song_settings_page.dart';

class PlayerPage extends StatelessWidget {
  final PlayerController player;
  final VolumeGuard? volume;

  const PlayerPage({super.key, required this.player, this.volume});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([player, player.arm, ?volume]),
      builder: (context, _) {
        final busy = player.state == PlayerState.loading;
        final hasSong = player.song != null;
        return Scaffold(
          appBar: AppBar(
            title: Text(
              player.songName ?? 'Player',
              key: const Key('songName'),
              overflow: TextOverflow.ellipsis,
            ),
            actions: [
              IconButton(
                key: const Key('open'),
                tooltip: 'Open a MIDI file',
                onPressed: busy || player.state == PlayerState.playing
                    ? null
                    : player.openPicked,
                icon: const Icon(Icons.folder_open),
              ),
              IconButton(
                key: const Key('songSettings'),
                tooltip: 'Song settings',
                onPressed: hasSong && !busy
                    ? () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => SongSettingsPage(player: player),
                        ),
                      )
                    : null,
                icon: const Icon(Icons.tune),
              ),
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            children: [
              if (volume != null && volume!.warning)
                _Banner(
                  key: const Key('volumeWarning'),
                  text:
                      'Phone volume is ${volume!.current} of ${volume!.max}, at '
                      'or above your warning level '
                      '(${(volume!.level * 100).round()} %). Lower it: high '
                      'volume can fire extra bursts the limits do not count.',
                ),
              if (player.message != null)
                _Banner(key: const Key('message'), text: player.message!),
              if (busy) const LinearProgressIndicator(),
              const SizedBox(height: 8),
              _Selectors(player: player, busy: busy),
              const SizedBox(height: 12),
              SizedBox(
                height: 260,
                child: ScopeDisplay(
                  song: player.song,
                  tempo: player.passTempo,
                  segments: player.segments,
                  graph: player.graph,
                  position: player.position,
                  playing: player.state == PlayerState.playing,
                  audible: player.effectiveProfile.music.audible,
                ),
              ),
              const SizedBox(height: 4),
              _FitLine(player: player),
              _Seek(player: player),
              _Transport(player: player),
              if (!player.arm.armed && hasSong)
                const Padding(
                  padding: EdgeInsets.only(top: 4),
                  child: Text(
                    'Arm to play.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Tokens.legendDim),
                  ),
                ),
              const SizedBox(height: 12),
              _Meter(player: player),
            ],
          ),
        );
      },
    );
  }
}

class _Banner extends StatelessWidget {
  final String text;
  const _Banner({super.key, required this.text});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Container(
        decoration: BoxDecoration(
          color: Tokens.control,
          borderRadius: BorderRadius.circular(Tokens.radius),
          border: Border.all(color: Tokens.divider),
        ),
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.warning_amber_rounded, color: Tokens.hazard),
            const SizedBox(width: 8),
            Expanded(child: Text(text)),
          ],
        ),
      ),
    );
  }
}

class _Selectors extends StatelessWidget {
  final PlayerController player;
  final bool busy;
  const _Selectors({required this.player, required this.busy});

  @override
  Widget build(BuildContext context) {
    final p = player.profile;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              flex: 3,
              child: DropdownButtonFormField<Profile>(
                key: const Key('profile'),
                initialValue: p,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Profile'),
                items: [
                  for (final x in player.profiles)
                    DropdownMenuItem(
                      value: x,
                      child: Text(x.name, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: busy
                    ? null
                    : (x) => x == null ? null : player.selectProfile(x),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 2,
              child: DropdownButtonFormField<OutputPolarity>(
                key: const Key('polarity'),
                initialValue: player.polarity,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Polarity'),
                items: const [
                  DropdownMenuItem(
                    value: OutputPolarity.normal,
                    child: Text('Normal'),
                  ),
                  DropdownMenuItem(
                    value: OutputPolarity.inverted,
                    child: Text('Inverted'),
                  ),
                ],
                onChanged: busy
                    ? null
                    : (v) => v == null ? null : player.setPolarity(v),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          '${_voices(p.music.polyphony)}, max ${p.safety.maxBps.round()} BPS, '
          '${p.music.minFrequency.round()}–${p.music.maxFrequency.round()} Hz'
          '${p.note.isEmpty ? '' : '. ${p.note}'}',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        for (final n in player.safetyNotes)
          Text(n, style: Theme.of(context).textTheme.bodySmall),
      ],
    );
  }
}

String _voices(int n) => n == 1 ? '1 voice' : '$n voices';

class _FitLine extends StatelessWidget {
  final PlayerController player;
  const _FitLine({required this.player});

  @override
  Widget build(BuildContext context) {
    if (player.song == null) return const SizedBox.shrink();
    final s = player.songSettings;
    return Text(
      s.autoOctave ? fitText(player.autoShift) : 'Fit to range: off',
      key: const Key('fitLine'),
      style: Theme.of(context).textTheme.bodySmall,
    );
  }
}

/// "Shifted down 1 octave", "Shifted up 5 semitones (new key)", …
String fitText(int shift) {
  if (shift == 0) return 'Fits the note range: no shift.';
  final dir = shift > 0 ? 'up' : 'down';
  final n = shift.abs();
  if (n % 12 == 0) {
    final o = n ~/ 12;
    return 'Shifted $dir $o octave${o == 1 ? '' : 's'}.';
  }
  return 'Shifted $dir $n semitones (new key).';
}

class _Seek extends StatefulWidget {
  final PlayerController player;
  const _Seek({required this.player});

  @override
  State<_Seek> createState() => _SeekState();
}

class _SeekState extends State<_Seek> {
  double? _drag;

  @override
  Widget build(BuildContext context) {
    final p = widget.player;
    final dur = p.duration;
    final shown = _drag ?? p.position;
    final loop = p.songSettings;
    final style = Theme.of(context).textTheme.bodyMedium!
        .copyWith(fontFeatures: tabular);
    return Column(
      children: [
        Row(
          children: [
            Text(formatTime(shown), key: const Key('time'), style: style),
            Expanded(
              child: Slider(
                key: const Key('seek'),
                value: dur <= 0 ? 0 : shown.clamp(0, dur).toDouble(),
                max: dur <= 0 ? 1 : dur,
                onChanged: dur <= 0 || p.state == PlayerState.loading
                    ? null
                    : (v) => setState(() => _drag = v),
                onChangeEnd: (v) async {
                  setState(() => _drag = null);
                  await p.seek(v);
                },
              ),
            ),
            Text(formatTime(dur), style: style),
          ],
        ),
        if (loop.loopA != null || loop.loopB != null)
          Text(
            'Loop A ${loop.loopA == null ? '–' : formatTime(loop.loopA! / p.passTempo)}'
            '  B ${loop.loopB == null ? '–' : formatTime(loop.loopB! / p.passTempo)}'
            '${p.activeLoop == null ? '' : ' (on)'}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
      ],
    );
  }
}

String formatTime(double seconds) {
  final s = seconds.isFinite ? seconds.floor() : 0;
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

class _Transport extends StatelessWidget {
  final PlayerController player;
  const _Transport({required this.player});

  @override
  Widget build(BuildContext context) {
    final p = player;
    final playing = p.state == PlayerState.playing;
    final hasSong = p.song != null && p.state != PlayerState.loading;
    final repeat = p.songSettings.repeat;
    final abReady =
        p.songSettings.loopA != null && p.songSettings.loopB != null;
    final nextRepeat = switch (repeat) {
      RepeatMode.off => RepeatMode.song,
      RepeatMode.song => abReady ? RepeatMode.ab : RepeatMode.off,
      RepeatMode.ab => RepeatMode.off,
    };
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        IconButton(
          key: const Key('rewind'),
          tooltip: 'Back to the start',
          onPressed: hasSong ? p.rewind : null,
          icon: const Icon(Icons.skip_previous),
        ),
        TextButton(
          key: const Key('back10'),
          onPressed: hasSong ? () => p.skip(-10) : null,
          child: const Text('−10'),
        ),
        SizedBox(
          width: 72,
          height: 64,
          child: FilledButton(
            key: const Key('playPause'),
            style: FilledButton.styleFrom(
              backgroundColor: Tokens.legend,
              foregroundColor: Tokens.panel,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(Tokens.bigRadius),
              ),
              padding: EdgeInsets.zero,
            ),
            onPressed: playing ? p.pause : (p.canPlay ? p.play : null),
            child: Icon(
              playing ? Icons.pause : Icons.play_arrow,
              size: 36,
              semanticLabel: playing ? 'Pause' : 'Play',
            ),
          ),
        ),
        TextButton(
          key: const Key('fwd10'),
          onPressed: hasSong ? () => p.skip(10) : null,
          child: const Text('+10'),
        ),
        IconButton(
          key: const Key('repeat'),
          tooltip: switch (repeat) {
            RepeatMode.off => 'Repeat: off',
            RepeatMode.song => 'Repeat: song',
            RepeatMode.ab => 'Repeat: A–B loop',
          },
          onPressed: hasSong ? () => p.setRepeat(nextRepeat) : null,
          icon: Icon(switch (repeat) {
            RepeatMode.off => Icons.repeat,
            RepeatMode.song => Icons.repeat_on,
            RepeatMode.ab => Icons.repeat_one_on,
          }),
        ),
      ],
    );
  }
}

class _Meter extends StatelessWidget {
  final PlayerController player;
  const _Meter({required this.player});

  @override
  Widget build(BuildContext context) {
    final s = player.stats;
    final limit = player.safety.effectiveMaxBps;
    final theme = Theme.of(context);
    Widget counter(String label, int value, Key key, {Color? color}) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: theme.textTheme.labelMedium),
        Text(
          '$value',
          key: key,
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w600,
            fontFeatures: tabular,
            color: color,
          ),
        ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              '${s.bps}',
              key: const Key('bps'),
              style: theme.textTheme.displaySmall,
            ),
            const SizedBox(width: 8),
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                'BPS of ${limit.round()}'
                '${player.safety.onTime == null ? '' : '   duty ${(s.bps * player.safety.onTime! * 100).toStringAsFixed(1)} %'}',
                key: const Key('bpsLabel'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        LinearProgressIndicator(
          value: limit <= 0 ? 0 : (s.bps / limit).clamp(0, 1).toDouble(),
          minHeight: 6,
          color: Tokens.traceYellow,
          backgroundColor: Tokens.divider,
        ),
        const SizedBox(height: 12),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            counter('Sent', s.sent, const Key('sent')),
            counter('Gap', s.droppedGap, const Key('droppedGap')),
            counter(
              'Limit',
              s.droppedLimit,
              const Key('droppedLimit'),
              color: s.droppedLimit > 0 ? Tokens.stopRed : null,
            ),
            counter('Dropouts', player.dropouts, const Key('dropouts')),
          ],
        ),
      ],
    );
  }
}

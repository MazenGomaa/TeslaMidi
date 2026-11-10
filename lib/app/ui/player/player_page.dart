/// Player (docs/design.md §4), one screen without scrolling (user
/// 2026-10-15): title row, profile chip and fit line, the scope display
/// (takes the free height), seek, transport, meter. Everything per song is
/// in Song settings; output setup (polarity, volume) is under Settings.
library;

import 'package:flutter/material.dart' hide RepeatMode;

import '../../../core/midi/channel_info.dart' show noteName, partKey;
import '../../../core/midi/midi_song.dart';
import '../../../core/profile/song_settings.dart';
import '../../output/volume_guard.dart';
import '../../player/player_controller.dart';
import '../format.dart';
import '../theme.dart';
import '../widgets/tab_listenable_builder.dart';
import 'note_colors.dart';
import 'profile_chip.dart';
import 'scope_display.dart';
import 'song_settings_page.dart';

class PlayerPage extends StatelessWidget {
  final PlayerController player;
  final VolumeGuard? volume;

  const PlayerPage({super.key, required this.player, this.volume});

  @override
  Widget build(BuildContext context) {
    return TabListenableBuilder(
      listenable: Listenable.merge([player, player.arm, ?volume]),
      builder: (context) {
        final busy = player.state == PlayerState.loading;
        final hasSong = player.song != null;
        final t = Theme.of(context).textTheme;
        return Scaffold(
          body: Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        player.songName ?? 'No song',
                        key: const Key('songName'),
                        style: t.titleLarge,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(
                      key: const Key('open'),
                      tooltip: 'Open a MIDI file',
                      // Like the Library: a new song may replace a playing
                      // one (only blocked while loading).
                      onPressed: busy ? null : player.openPicked,
                      icon: const Icon(Icons.folder_open),
                    ),
                    IconButton(
                      key: const Key('songSettings'),
                      tooltip: 'Song settings',
                      onPressed: !busy
                          ? () => Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) =>
                                    SongSettingsPage(player: player),
                              ),
                            )
                          : null,
                      icon: const Icon(Icons.tune),
                    ),
                  ],
                ),
                Row(
                  children: [
                    ProfileChip(player: player, enabled: !busy),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        hasSong
                            ? [
                                fitText(
                                  player.songSettings.fit,
                                  player.autoShift,
                                ),
                                editsText(player.songSettings, player.parts),
                              ].where((x) => x.isNotEmpty).join(' · ')
                            : '',
                        key: const Key('fitLine'),
                        style: t.bodySmall?.copyWith(
                          fontSize: 12,
                          height: 1.15,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                if (volume != null && volume!.warning)
                  _Banner(
                    key: const Key('volumeWarning'),
                    text:
                        'Volume ${volume!.current} of ${volume!.max} is at or '
                        'above your warning level: lower it.',
                  ),
                if (player.message != null)
                  _Banner(key: const Key('message'), text: player.message!),
                if (busy) const LinearProgressIndicator(minHeight: 2),
                const SizedBox(height: 6),
                Expanded(
                  child: ScopeDisplay(
                    song: player.song,
                    tempo: player.passTempo,
                    segments: player.segments,
                    graph: player.graph,
                    position: player.position,
                    playing: player.soundStarted,
                    scrubbing: player.scrubbing,
                    onScrubStart: busy ? null : player.beginScrub,
                    onScrub: busy ? null : player.scrubTo,
                    onScrubEnd: busy ? null : player.endScrub,
                    music: player.effectiveProfile.music,
                    colors: NoteColors(player.parts),
                    onNoteLongPress: busy
                        ? null
                        : (n) => _noteSheet(context, player, n),
                  ),
                ),
                _Seek(player: player),
                _Transport(player: player),
                const SizedBox(height: 4),
                _Meter(player: player),
              ],
            ),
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
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        children: [
          const Icon(
            Icons.warning_amber_rounded,
            color: Tokens.hazard,
            size: 18,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }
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
    final loop = p.activeLoop;
    const style = TextStyle(fontSize: 13, fontFeatures: tabular);
    return SizedBox(
      height: 36,
      child: Row(
        children: [
          Text(formatTime(shown), key: const Key('time'), style: style),
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
              ),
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
          ),
          Text(
            loop == null
                ? formatTime(dur)
                : 'A–B ${formatTime(loop.a)}–${formatTime(loop.b)}',
            style: style,
          ),
        ],
      ),
    );
  }
}

/// ±10 s buttons: compact, so six controls fit 360 dp.
final ButtonStyle _compact = TextButton.styleFrom(
  minimumSize: const Size(44, 40),
  padding: const EdgeInsets.symmetric(horizontal: 6),
  visualDensity: VisualDensity.compact,
);

class _Transport extends StatelessWidget {
  final PlayerController player;
  const _Transport({required this.player});

  @override
  Widget build(BuildContext context) {
    final p = player;
    final playing = p.state == PlayerState.playing;
    final hasSong = p.duration > 0 && p.state != PlayerState.loading;
    final repeat = p.songSettings.repeat;
    final abReady =
        p.songSettings.loopA != null && p.songSettings.loopB != null;
    // Off → Song → All (next songs of the list) → A–B → Off.
    final all = p.repeatAll;
    Future<void> cycleRepeat() async {
      if (all) {
        await p.setRepeatAll(false);
        if (abReady) await p.setRepeat(RepeatMode.ab);
        return;
      }
      switch (repeat) {
        case RepeatMode.off:
          await p.setRepeat(RepeatMode.song);
        case RepeatMode.song:
          await p.setRepeatAll(true);
        case RepeatMode.ab:
          await p.setRepeat(RepeatMode.off);
      }
    }

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        IconButton(
          key: const Key('previous'),
          visualDensity: VisualDensity.compact,
          tooltip: 'Back to the start, or the previous song',
          onPressed: hasSong ? p.previous : null,
          icon: const Icon(Icons.skip_previous),
        ),
        TextButton(
          key: const Key('back10'),
          style: _compact,
          onPressed: hasSong ? () => p.skip(-10) : null,
          child: const Text('−10'),
        ),
        SizedBox(
          width: 64,
          height: 52,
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
              size: 32,
              semanticLabel: playing ? 'Pause' : 'Play',
            ),
          ),
        ),
        TextButton(
          key: const Key('fwd10'),
          style: _compact,
          onPressed: hasSong ? () => p.skip(10) : null,
          child: const Text('+10'),
        ),
        IconButton(
          key: const Key('next'),
          visualDensity: VisualDensity.compact,
          tooltip: p.playlist == null
              ? 'Next song'
              : 'Next song (${p.playlist!.label})',
          onPressed: hasSong && p.hasPlaylist ? p.next : null,
          icon: const Icon(Icons.skip_next),
        ),
        IconButton(
          key: const Key('repeat'),
          visualDensity: VisualDensity.compact,
          tooltip: all
              ? 'Repeat: all (next song)'
              : switch (repeat) {
                  RepeatMode.off => 'Repeat: off',
                  RepeatMode.song => 'Repeat: song',
                  RepeatMode.ab => 'Repeat: A–B loop',
                },
          onPressed: hasSong ? cycleRepeat : null,
          icon: Icon(
            all
                ? Icons.playlist_play
                : switch (repeat) {
                    RepeatMode.off => Icons.repeat,
                    RepeatMode.song => Icons.repeat_one_on,
                    RepeatMode.ab => Icons.repeat_on,
                  },
            color: all || repeat != RepeatMode.off ? Tokens.traceCyan : null,
          ),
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
    final onTime = player.safety.onTime;
    final theme = Theme.of(context);
    Widget counter(String label, int value, Key key, {Color? color}) => Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(label, style: theme.textTheme.labelSmall),
        Text(
          '$value',
          key: key,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            fontFeatures: tabular,
            color: color,
          ),
        ),
      ],
    );
    return Column(
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              '${s.bps}',
              key: const Key('bps'),
              style: theme.textTheme.displaySmall,
            ),
            const SizedBox(width: 6),
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                'BPS of ${limit.round()}'
                '${onTime == null ? '' : '\nduty ${(s.bps * onTime * 100).toStringAsFixed(1)} %'}',
                key: const Key('bpsLabel'),
                style: const TextStyle(fontSize: 12, height: 1.1),
              ),
            ),
            Expanded(
              // Shrinks rather than overflows on narrow screens / big fonts.
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Row(
                  children: [
                    counter('Sent', s.sent, const Key('sent')),
                    const SizedBox(width: 12),
                    counter('Gap', s.droppedGap, const Key('droppedGap')),
                    const SizedBox(width: 12),
                    counter(
                      'Limit',
                      s.droppedLimit,
                      const Key('droppedLimit'),
                      color: s.droppedLimit > 0 ? Tokens.stopRed : null,
                    ),
                    const SizedBox(width: 12),
                    counter('Dropouts', player.dropouts, const Key('dropouts')),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        LinearProgressIndicator(
          value: limit <= 0 ? 0 : (s.bps / limit).clamp(0, 1).toDouble(),
          minHeight: 4,
          color: Tokens.traceYellow,
          backgroundColor: Tokens.divider,
        ),
      ],
    );
  }
}

/// Long-press on a note (user 2026-10-19): which part (track and channel)
/// it is from, with Mute / Solo for that part (M16; drag still seeks).
Future<void> _noteSheet(
  BuildContext context,
  PlayerController player,
  NoteSpan n,
) => showModalBottomSheet<void>(
  context: context,
  builder: (c) => ListenableBuilder(
    listenable: player,
    builder: (c, _) {
      final s = player.songSettings;
      final key = partKey(n.track, n.channel);
      final info = player.parts.where((p) => p.key == key).firstOrNull;
      final name = info?.label ?? 'Channel ${n.channel + 1}';
      final muted = s.partMuted(key);
      final solo = s.partSolo(key);
      Widget button(String label, bool on, Key key, SongSettings next) =>
          Expanded(
            child: OutlinedButton(
              key: key,
              style: OutlinedButton.styleFrom(
                backgroundColor: on ? Tokens.legend : null,
                foregroundColor: on ? Tokens.panel : Tokens.legend,
              ),
              onPressed: () => player.setSongSettings(next),
              child: Text(label),
            ),
          );
      return SafeArea(
        child: Padding(
          key: const Key('noteSheet'),
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Swatch(
                    color: NoteColors(player.parts).note(n.channel, n.track),
                    size: 12,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '$name · Track ${n.track + 1} · ch ${n.channel + 1}',
                      key: const Key('noteSheetTitle'),
                      style: Theme.of(c).textTheme.titleMedium,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                '${noteName(n.note)} as written, ${formatTime(n.start / player.passTempo)}',
                style: Theme.of(c).textTheme.bodySmall,
              ),
              if (!muted && !s.partPlays(n.track, n.channel))
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    'Silent: another part is in Solo.',
                    key: const Key('noteSheetSilent'),
                    style: Theme.of(c).textTheme.bodySmall,
                  ),
                ),
              const SizedBox(height: 12),
              Row(
                children: [
                  button(
                    'Mute part',
                    muted,
                    const Key('noteMutePart'),
                    s.withPartsMuted([key], !muted),
                  ),
                  const SizedBox(width: 8),
                  button(
                    'Solo part',
                    solo,
                    const Key('noteSoloPart'),
                    s.withPartsSolo([key], !solo),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    },
  ),
);

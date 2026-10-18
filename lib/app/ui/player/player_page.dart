/// Player (docs/design.md §4), one screen without scrolling (user
/// 2026-10-15): title row, profile chip and fit line, the scope display
/// (takes the free height), seek, transport, meter. Everything per song is
/// in Song settings; output setup (polarity, volume) is under Settings.
library;

import 'package:flutter/material.dart' hide RepeatMode;

import '../../../core/song_settings.dart';
import '../../output/volume_guard.dart';
import '../../player/player_controller.dart';
import '../theme.dart';
import 'profile_chip.dart';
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
                      onPressed: busy || player.state == PlayerState.playing
                          ? null
                          : player.openPicked,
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
                                editsText(player.songSettings),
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
                    audible: player.effectiveProfile.music.noteAudible,
                    shownNote: _shownNote(player),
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

/// Written note → where it plays before any folding: transpose + fit
/// shift (both in the effective transpose) + channel octave.
int Function(int, int) _shownNote(PlayerController player) {
  final m = player.effectiveProfile.music;
  return (ch, note) => note + m.transpose + 12 * m.octaveOf(ch);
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

/// Short fit state for the line next to the profile chip (user
/// 2026-10-18: the longer texts were cut off): "Shift −1 oct", "As written".
String fitText(FitMode fit, int shift) {
  switch (fit) {
    case FitMode.asWritten:
      return 'As written';
    case FitMode.octaves:
    case FitMode.anyKey:
      break;
  }
  if (shift == 0) return 'Fits, no shift';
  final sign = shift > 0 ? '+' : '−';
  final n = shift.abs();
  if (n % 12 == 0) return 'Shift $sign${n ~/ 12} oct';
  return 'Shift $sign$n st (new key)';
}

/// The other edits of this song, short: "Transpose +2 · Tempo 90 % · 2 ch
/// edited · Loop A–B". Empty when nothing was changed.
String editsText(SongSettings s) {
  // Against the defaults (the drum channel is muted by default).
  const d = SongSettings();
  final channels = <int>{
    ...s.muted.difference(d.muted),
    ...d.muted.difference(s.muted),
    ...s.solo,
    for (final e in s.octave.entries)
      if (e.value != 0) e.key,
    for (final e in s.level.entries)
      if (e.value != 100) e.key,
    ?s.lead,
  };
  return [
    if (s.transpose != 0)
      'Transpose ${s.transpose > 0 ? '+' : '−'}${s.transpose.abs()}',
    if ((s.tempo - 1).abs() > 1e-9) 'Tempo ${(s.tempo * 100).round()} %',
    if (channels.isNotEmpty) '${channels.length} ch edited',
    if (s.mutedTracks.isNotEmpty || s.soloTracks.isNotEmpty)
      '${{...s.mutedTracks, ...s.soloTracks}.length} tracks edited',
    if (s.loopA != null && s.loopB != null) 'Loop A–B',
  ].join(' · ');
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

String formatTime(double seconds) {
  final s = seconds.isFinite ? seconds.floor() : 0;
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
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

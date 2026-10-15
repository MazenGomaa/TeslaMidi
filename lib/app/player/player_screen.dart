import 'package:flutter/material.dart';

import '../../core/profile/profile.dart';
import '../../core/render/pulse_renderer.dart';
import '../../core/tunes/builtin_tunes.dart';
import '../output/arm_controller.dart';
import '../output/volume_guard.dart';
import 'player_controller.dart';

/// Minimal M1 player: open, Arm, Play/Pause, a big always-visible Stop,
/// BPS meter and counters (screens.md §1, safety-engine.md §5).
class PlayerScreen extends StatelessWidget {
  final PlayerController player;
  final ArmController arm;
  final VolumeGuard? volume;

  const PlayerScreen({
    super.key,
    required this.player,
    required this.arm,
    this.volume,
  });

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([player, arm, ?volume]),
      builder: (context, _) => Scaffold(
        appBar: AppBar(title: const Text('Tesla MIDI')),
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    if (volume != null && volume!.warning) ...[
                      _VolumeWarning(volume: volume!),
                      const SizedBox(height: 12),
                    ],
                    _ArmCard(arm: arm),
                    const SizedBox(height: 12),
                    _SongCard(player: player),
                    if (volume != null) ...[
                      const SizedBox(height: 12),
                      _VolumeLevel(volume: volume!),
                    ],
                    const SizedBox(height: 12),
                    _MeterCard(player: player),
                    if (player.message != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        player.message!,
                        key: const Key('message'),
                        style: Theme.of(context).textTheme.bodyLarge,
                      ),
                    ],
                    const SizedBox(height: 16),
                    Text(
                      'These limits cover only this app\'s audio. They are not '
                      'a substitute for hardware protection in the coil. Other '
                      'apps\' sounds also reach the coil and bypass them.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              _StopBar(player: player),
            ],
          ),
        ),
      ),
    );
  }
}

/// Interim control for the warning level (moves to More → Output in M2b).
class _VolumeLevel extends StatelessWidget {
  final VolumeGuard volume;
  const _VolumeLevel({required this.volume});

  @override
  Widget build(BuildContext context) {
    final step = volume.warnStep;
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: Row(
          children: [
            Expanded(
              child: Text(
                'Warn from volume $step of ${volume.max} '
                '(${(step / volume.max * 100).round()} %, now ${volume.current})',
                key: const Key('volumeLevel'),
              ),
            ),
            IconButton(
              tooltip: 'Warn earlier',
              onPressed: step > 1 ? () => volume.setWarnStep(step - 1) : null,
              icon: const Icon(Icons.remove),
            ),
            IconButton(
              tooltip: 'Warn later',
              onPressed: step < volume.max
                  ? () => volume.setWarnStep(step + 1)
                  : null,
              icon: const Icon(Icons.add),
            ),
          ],
        ),
      ),
    );
  }
}

/// Interim M1-style banner; the redesigned one follows docs/design.md.
class _VolumeWarning extends StatelessWidget {
  final VolumeGuard volume;
  const _VolumeWarning({required this.volume});

  @override
  Widget build(BuildContext context) {
    return Card(
      key: const Key('volumeWarning'),
      color: Theme.of(context).colorScheme.tertiaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Text(
          'Phone volume is ${volume.current} of ${volume.max}, at or above '
          'your warning level (${volume.warnStep}). Lower it: high volume '
          'can fire extra bursts the limits do not count.',
        ),
      ),
    );
  }
}

class _ArmCard extends StatelessWidget {
  final ArmController arm;
  const _ArmCard({required this.arm});

  @override
  Widget build(BuildContext context) {
    final armed = arm.armed;
    final scheme = Theme.of(context).colorScheme;
    return Card(
      color: armed ? scheme.errorContainer : scheme.surfaceContainerHighest,
      child: SwitchListTile(
        key: const Key('arm'),
        title: Text(
          armed ? 'ARMED' : 'Disarmed',
          style: Theme.of(context).textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.bold,
            color: armed ? scheme.onErrorContainer : null,
          ),
        ),
        subtitle: Text(
          armed
              ? 'Output can reach the coil.'
              : (arm.disarmReason ?? 'Nothing is output until you arm.'),
        ),
        value: armed,
        onChanged: (v) => v ? arm.arm() : arm.disarm('Disarmed by you.'),
      ),
    );
  }
}

class _SongCard extends StatelessWidget {
  final PlayerController player;
  const _SongCard({required this.player});

  @override
  Widget build(BuildContext context) {
    final playing = player.state == PlayerState.playing;
    final busy = player.state == PlayerState.loading;
    final p = player.profile;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    player.songName ?? 'No file',
                    key: const Key('songName'),
                    style: Theme.of(context).textTheme.titleMedium,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                FilledButton.tonalIcon(
                  key: const Key('open'),
                  onPressed: playing || busy ? null : player.openPicked,
                  icon: const Icon(Icons.folder_open),
                  label: const Text('Open'),
                ),
                // Interim until the Library screen (M2b).
                PopupMenuButton<BuiltInTune>(
                  key: const Key('tunes'),
                  tooltip: 'Built-in tunes',
                  enabled: !playing && !busy,
                  icon: const Icon(Icons.library_music),
                  onSelected: (t) => player.load(t.fileName, t.bytes),
                  itemBuilder: (_) => [
                    for (final t in builtInTunes)
                      PopupMenuItem(value: t, child: Text(t.title)),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (busy) const LinearProgressIndicator(),
            Text(
              '${_time(player.position)} / ${_time(player.duration)}',
              key: const Key('time'),
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<Profile>(
              key: const Key('profile'),
              initialValue: p,
              isExpanded: true, // long names shorten instead of overflowing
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
            const SizedBox(height: 4),
            Text(
              'Max ${p.safety.maxBps.round()} BPS · '
              '${p.music.minFrequency.round()}–${p.music.maxFrequency.round()} Hz'
              '${p.note.isEmpty ? '' : ' · ${p.note}'}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (p.thinningNote != null)
              Text(
                p.thinningNote!,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            for (final n in player.safetyNotes)
              Text(n, style: Theme.of(context).textTheme.bodySmall),
            SwitchListTile(
              key: const Key('autoOctave'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Fit song to the note range'),
              subtitle: Text(
                player.songSettings.autoOctave
                    ? _shiftText(player.autoShift)
                    : 'Off: notes outside the range are folded one by one.',
              ),
              value: player.songSettings.autoOctave,
              onChanged: busy
                  ? null
                  : (v) => player.setSongSettings(
                      player.songSettings.copyWith(autoOctave: v),
                    ),
            ),
            SwitchListTile(
              key: const Key('melodyFocus'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Melody only'),
              subtitle: Text(
                p.music.polyphony == 1
                    ? 'Skips short low notes that fill rests between melody '
                          'notes, so the rests stay rests.'
                    : 'For 1-voice profiles only.',
              ),
              value: player.songSettings.melodyFocus,
              onChanged: busy || p.music.polyphony != 1
                  ? null
                  : (v) => player.setSongSettings(
                      player.songSettings.copyWith(melodyFocus: v),
                    ),
            ),
            SwitchListTile(
              key: const Key('keyChange'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Change key if it fits better'),
              subtitle: const Text(
                'Moves the whole song by semitones, so fewer notes jump an '
                'octave. Off: whole octaves only (the key stays).',
              ),
              value: player.songSettings.keyChange,
              onChanged: busy || !player.songSettings.autoOctave
                  ? null
                  : (v) => player.setSongSettings(
                      player.songSettings.copyWith(keyChange: v),
                    ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                const Expanded(child: Text('Output polarity')),
                SegmentedButton<OutputPolarity>(
                  key: const Key('polarity'),
                  segments: const [
                    ButtonSegment(
                      value: OutputPolarity.normal,
                      label: Text('Normal'),
                    ),
                    ButtonSegment(
                      value: OutputPolarity.inverted,
                      label: Text('Inverted'),
                    ),
                  ],
                  selected: {player.polarity},
                  onSelectionChanged: busy
                      ? null
                      : (v) => player.setPolarity(v.single),
                ),
              ],
            ),
            Text(
              'Choose so the pulse at the interrupter input goes UP first '
              '(check with a scope). Use Inverted if your receiver flips it.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                FilledButton.icon(
                  key: const Key('playPause'),
                  onPressed: playing
                      ? player.pause
                      : (player.canPlay ? player.play : null),
                  icon: Icon(playing ? Icons.pause : Icons.play_arrow),
                  label: Text(playing ? 'Pause' : 'Play'),
                ),
              ],
            ),
            if (!player.arm.armed && player.state != PlayerState.empty)
              const Padding(
                padding: EdgeInsets.only(top: 4),
                child: Text('Arm to play.', textAlign: TextAlign.center),
              ),
          ],
        ),
      ),
    );
  }
}

class _MeterCard extends StatelessWidget {
  final PlayerController player;
  const _MeterCard({required this.player});

  @override
  Widget build(BuildContext context) {
    final s = player.stats;
    final limit = player.safety.maxBps;
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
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
                Text('BPS (limit ${limit.round()})'),
              ],
            ),
            const SizedBox(height: 6),
            LinearProgressIndicator(
              value: (s.bps / limit).clamp(0, 1).toDouble(),
              minHeight: 8,
            ),
            const SizedBox(height: 12),
            _counter('Pulses sent', s.sent, const Key('sent')),
            _counter('Dropped by gap', s.droppedGap, const Key('droppedGap')),
            _counter(
              'Dropped by limit',
              s.droppedLimit,
              const Key('droppedLimit'),
            ),
            // Diagnostic (2026-10-15): gaps where the phone ran out of audio.
            _counter('Audio dropouts', player.dropouts, const Key('dropouts')),
          ],
        ),
      ),
    );
  }

  Widget _counter(String label, int value, Key key) => Row(
    children: [
      Expanded(child: Text(label)),
      Text('$value', key: key),
    ],
  );
}

class _StopBar extends StatelessWidget {
  final PlayerController player;
  const _StopBar({required this.player});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: SizedBox(
        width: double.infinity,
        height: 72,
        child: FilledButton.icon(
          key: const Key('stop'),
          style: FilledButton.styleFrom(
            backgroundColor: scheme.error,
            foregroundColor: scheme.onError,
            textStyle: const TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.bold,
            ),
          ),
          // Always enabled: Stop must work in every state.
          onPressed: player.stop,
          icon: const Icon(Icons.stop, size: 36),
          label: const Text('STOP'),
        ),
      ),
    );
  }
}

String _shiftText(int shift) {
  if (shift == 0) return 'Already fits: no shift.';
  final dir = shift > 0 ? 'up' : 'down';
  final n = shift.abs();
  if (n % 12 == 0) {
    final o = n ~/ 12;
    return 'Shifted $dir $o octave${o == 1 ? '' : 's'}.';
  }
  return 'Shifted $dir $n semitones (new key).';
}

String _time(double seconds) {
  final s = seconds.floor();
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

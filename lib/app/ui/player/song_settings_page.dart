/// Song settings (docs/design.md §4, screens.md §2): per-channel controls
/// like MIDI Clef's channel list, then the song options. Everything applies
/// at once, also while playing, and is remembered for this file.
library;

import 'package:flutter/material.dart' hide RepeatMode;

import '../../../core/midi/channel_info.dart';
import '../../../core/song_settings.dart';
import '../../../core/synth/music_settings.dart';
import '../../player/player_controller.dart';
import '../theme.dart';
import 'player_page.dart' show fitText, formatTime;

class SongSettingsPage extends StatelessWidget {
  final PlayerController player;
  const SongSettingsPage({super.key, required this.player});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: player,
      builder: (context, _) {
        final s = player.songSettings;
        final oneVoice = player.profile.music.polyphony == 1;
        void set(SongSettings n) => player.setSongSettings(n);
        final textTheme = Theme.of(context).textTheme;
        return Scaffold(
          appBar: AppBar(title: const Text('Song settings')),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            children: [
              Text(
                player.songName ?? '',
                style: textTheme.bodySmall,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 12),
              Text('Channels', style: textTheme.titleMedium),
              const SizedBox(height: 4),
              Text(
                'Lead: that channel\'s highest note always gets voice 1. '
                'Level thins a channel\'s pulses (a coil pulse has one size, '
                'so lower levels sound thinner, not quieter).',
                style: textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              for (final c in player.channels) ...[
                _ChannelCard(info: c, settings: s, onChanged: set),
                const SizedBox(height: 8),
              ],
              const SizedBox(height: 8),
              Text('Pitch', style: textTheme.titleMedium),
              _Stepper(
                key: const Key('transpose'),
                label: 'Transpose',
                value: s.transpose,
                unit: 'semitones',
                min: -MusicSettings.maxTranspose,
                max: MusicSettings.maxTranspose,
                onChanged: (v) => set(s.copyWith(transpose: v)),
              ),
              SwitchListTile(
                key: const Key('autoOctave'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Fit song to the note range'),
                subtitle: Text(
                  s.autoOctave
                      ? fitText(player.autoShift)
                      : 'Off: notes outside the range are folded one by one.',
                ),
                value: s.autoOctave,
                onChanged: (v) => set(s.copyWith(autoOctave: v)),
              ),
              SwitchListTile(
                key: const Key('keyChange'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Change key if it fits better'),
                subtitle: const Text(
                  'Moves the whole song by semitones, so fewer notes jump an '
                  'octave. Off: whole octaves only.',
                ),
                value: s.keyChange,
                onChanged: s.autoOctave
                    ? (v) => set(s.copyWith(keyChange: v))
                    : null,
              ),
              SwitchListTile(
                key: const Key('melodyFocus'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Melody only'),
                subtitle: Text(
                  oneVoice
                      ? 'Skips short low notes that fill rests between melody '
                            'notes. Can make the rhythm sound gappy.'
                      : 'For 1-voice profiles only.',
                ),
                value: s.melodyFocus,
                onChanged: oneVoice
                    ? (v) => set(s.copyWith(melodyFocus: v))
                    : null,
              ),
              SwitchListTile(
                key: const Key('pitchBend'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Pitch bend'),
                value: s.pitchBend,
                onChanged: (v) => set(s.copyWith(pitchBend: v)),
              ),
              const SizedBox(height: 8),
              Text('Velocity', style: textTheme.labelLarge),
              const SizedBox(height: 4),
              SegmentedButton<VelocityMode>(
                key: const Key('velocity'),
                segments: const [
                  ButtonSegment(
                    value: VelocityMode.ignore,
                    label: Text('Ignore'),
                  ),
                  ButtonSegment(
                    value: VelocityMode.density,
                    label: Text('Density'),
                  ),
                ],
                selected: {s.velocity},
                onSelectionChanged: (v) => set(s.copyWith(velocity: v.single)),
              ),
              Text(
                'Density: quiet notes send fewer pulses (rougher tone).',
                style: textTheme.bodySmall,
              ),
              const SizedBox(height: 16),
              Text('Tempo', style: textTheme.titleMedium),
              Row(
                children: [
                  Expanded(
                    child: Slider(
                      key: const Key('tempo'),
                      value: s.tempo,
                      min: MusicSettings.minTempo,
                      max: MusicSettings.maxTempo,
                      divisions: 30,
                      onChanged: (v) =>
                          set(s.copyWith(tempo: (v * 20).round() / 20)),
                    ),
                  ),
                  SizedBox(
                    width: 56,
                    child: Text(
                      '${(s.tempo * 100).round()} %',
                      textAlign: TextAlign.right,
                      style: const TextStyle(fontFeatures: tabular),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text('Loop A–B', style: textTheme.titleMedium),
              Text(
                'Set A and B at the play head; then pick the A–B repeat on '
                'the player. Now: ${formatTime(player.position)}.',
                style: textTheme.bodySmall,
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    key: const Key('setA'),
                    onPressed: () => player.setLoopPoint(a: true),
                    child: Text(
                      s.loopA == null
                          ? 'Set A'
                          : 'A ${formatTime(s.loopA! / player.passTempo)}',
                    ),
                  ),
                  OutlinedButton(
                    key: const Key('setB'),
                    onPressed: () => player.setLoopPoint(a: false),
                    child: Text(
                      s.loopB == null
                          ? 'Set B'
                          : 'B ${formatTime(s.loopB! / player.passTempo)}',
                    ),
                  ),
                  OutlinedButton(
                    key: const Key('clearLoop'),
                    onPressed: s.loopA == null && s.loopB == null
                        ? null
                        : player.clearLoop,
                    child: const Text('Clear loop'),
                  ),
                ],
              ),
              const SizedBox(height: 24),
              OutlinedButton(
                key: const Key('resetSong'),
                onPressed: () => set(SongSettings(profileId: s.profileId)),
                child: const Text('Reset this song\'s settings'),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ChannelCard extends StatelessWidget {
  final ChannelInfo info;
  final SongSettings settings;
  final ValueChanged<SongSettings> onChanged;

  const _ChannelCard({
    required this.info,
    required this.settings,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final ch = info.channel;
    final s = settings;
    final muted = s.muted.contains(ch);
    final solo = s.solo.contains(ch);
    final lead = s.lead == ch;
    final octave = s.octave[ch] ?? 0;
    final level = s.level[ch] ?? 100;
    Set<int> toggled(Set<int> set, bool on) =>
        on ? {...set, ch} : ({...set}..remove(ch));
    return Card(
      key: Key('channel$ch'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 12,
                  height: 12,
                  decoration: BoxDecoration(
                    color: Tokens.channel(ch),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    info.label,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            Text(
              'Channel ${info.number}, ${info.noteCount} notes, '
              '${noteName(info.lowestNote)}–${noteName(info.highestNote)}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              children: [
                FilterChip(
                  key: Key('mute$ch'),
                  label: const Text('Mute'),
                  selected: muted,
                  onSelected: (v) =>
                      onChanged(s.copyWith(muted: toggled(s.muted, v))),
                ),
                FilterChip(
                  key: Key('solo$ch'),
                  label: const Text('Solo'),
                  selected: solo,
                  onSelected: (v) =>
                      onChanged(s.copyWith(solo: toggled(s.solo, v))),
                ),
                FilterChip(
                  key: Key('lead$ch'),
                  label: const Text('Lead'),
                  selected: lead,
                  onSelected: (v) => onChanged(s.copyWith(lead: v ? ch : null)),
                ),
              ],
            ),
            _Stepper(
              key: Key('octave$ch'),
              label: 'Octave',
              value: octave,
              min: -MusicSettings.maxChannelOctave,
              max: MusicSettings.maxChannelOctave,
              onChanged: (v) => onChanged(
                s.copyWith(
                  octave: {...s.octave, ch: v}..removeWhere((_, x) => x == 0),
                ),
              ),
            ),
            Row(
              children: [
                const SizedBox(width: 64, child: Text('Level')),
                Expanded(
                  child: Slider(
                    key: Key('level$ch'),
                    value: level.toDouble(),
                    max: 100,
                    divisions: 10,
                    onChanged: (v) => onChanged(
                      s.copyWith(
                        level: {...s.level, ch: v.round()}
                          ..removeWhere((_, x) => x == 100),
                      ),
                    ),
                  ),
                ),
                SizedBox(
                  width: 48,
                  child: Text(
                    '$level %',
                    textAlign: TextAlign.right,
                    style: const TextStyle(fontFeatures: tabular),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Stepper extends StatelessWidget {
  final String label;
  final int value;
  final int min;
  final int max;
  final String? unit;
  final ValueChanged<int> onChanged;

  const _Stepper({
    super.key,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.unit,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(width: 96, child: Text(label)),
        IconButton(
          tooltip: '$label down',
          onPressed: value > min ? () => onChanged(value - 1) : null,
          icon: const Icon(Icons.remove),
        ),
        SizedBox(
          width: 40,
          child: Text(
            value > 0 ? '+$value' : '$value',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w600,
              fontFeatures: tabular,
            ),
          ),
        ),
        IconButton(
          tooltip: '$label up',
          onPressed: value < max ? () => onChanged(value + 1) : null,
          icon: const Icon(Icons.add),
        ),
        if (unit != null)
          Text(unit!, style: Theme.of(context).textTheme.bodySmall),
      ],
    );
  }
}

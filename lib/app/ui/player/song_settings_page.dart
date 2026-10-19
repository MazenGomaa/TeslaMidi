/// Song settings: everything that belongs to this song in one place (user
/// 2026-10-15: settings were scattered). Profile, fit, transpose, tempo, the
/// channel list (like MIDI Clef), sound options and the A–B loop. All apply
/// at once, also while playing, and are remembered for this file. Output
/// setup (polarity, volume warning) is under Settings.
library;

import 'package:flutter/material.dart' hide RepeatMode;

import '../../../core/midi/channel_info.dart';
import '../../../core/profile/profile.dart';
import '../../../core/profile/song_settings.dart';
import '../../../core/synth/music_settings.dart';
import '../../player/player_controller.dart';
import '../format.dart';
import '../theme.dart';

const _fitLabels = {
  FitMode.asWritten: 'As written',
  FitMode.octaves: 'Shift song: octaves',
  FitMode.anyKey: 'Shift song: any key',
};

const _fitHelp = {
  FitMode.asWritten:
      'Every note at its written pitch. Notes above the profile\'s range are '
      'thinned by the safety limit; very low ones click.',
  FitMode.octaves:
      'The whole song moves by octaves so most of it fits; the key stays. No '
      'single note is moved: notes still outside play as written.',
  FitMode.anyKey:
      'The whole song moves by semitones when that fits clearly better (new '
      'key, same tune). No single note is moved.',
};

class SongSettingsPage extends StatelessWidget {
  final PlayerController player;
  const SongSettingsPage({super.key, required this.player});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: player,
      builder: (context, _) {
        final s = player.songSettings;
        void set(SongSettings n) => player.setSongSettings(n);
        final t = Theme.of(context).textTheme;
        Widget section(String title) => Padding(
          padding: const EdgeInsets.only(top: 14, bottom: 4),
          child: Text(title, style: t.titleMedium),
        );
        return Scaffold(
          appBar: AppBar(
            title: Text(
              player.songName ?? 'Song settings',
              overflow: TextOverflow.ellipsis,
            ),
          ),
          body: ListView(
            key: const Key('songSettingsList'),
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
            children: [
              DropdownButtonFormField<Profile>(
                key: const Key('songProfile'),
                initialValue: player.profile,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Profile'),
                items: [
                  for (final x in player.profiles)
                    DropdownMenuItem(
                      value: x,
                      child: Text(x.name, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (x) => x == null ? null : player.selectProfile(x),
              ),
              section('Fit to the coil\'s note range'),
              DropdownButtonFormField<FitMode>(
                key: const Key('fitMode'),
                initialValue: s.fit,
                isExpanded: true,
                items: [
                  for (final m in FitMode.values)
                    DropdownMenuItem(value: m, child: Text(_fitLabels[m]!)),
                ],
                onChanged: (m) => m == null ? null : set(s.copyWith(fit: m)),
              ),
              const SizedBox(height: 4),
              Text(_fitHelp[s.fit]!, style: t.bodySmall),
              Text(
                'Now: ${fitText(s.fit, player.autoShift)}. Range '
                '${player.profile.music.minFrequency.round()}–'
                '${player.profile.music.maxFrequency.round()} Hz.',
                key: const Key('fitNow'),
                style: t.bodySmall,
              ),
              const SizedBox(height: 8),
              _Stepper(
                key: const Key('transpose'),
                label: 'Transpose',
                value: s.transpose,
                unit: 'semitones',
                min: -MusicSettings.maxTranspose,
                max: MusicSettings.maxTranspose,
                onChanged: (v) => set(s.copyWith(transpose: v)),
              ),
              Row(
                children: [
                  const SizedBox(width: 88, child: Text('Tempo')),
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
                    width: 52,
                    child: Text(
                      '${(s.tempo * 100).round()} %',
                      textAlign: TextAlign.right,
                      style: const TextStyle(fontFeatures: tabular),
                    ),
                  ),
                ],
              ),
              section('Channels'),
              Text(
                'Lead: that channel\'s top note always gets voice 1. Level '
                'sends fewer of a channel\'s pulses (thinner, not quieter).',
                style: t.bodySmall,
              ),
              const SizedBox(height: 6),
              if (player.channels.isEmpty)
                Text('No channels with notes.', style: t.bodySmall),
              for (final c in player.channels) ...[
                _ChannelCard(info: c, settings: s, onChanged: set),
                const SizedBox(height: 6),
              ],
              if (player.tracks.length >= 2) ...[
                section('Tracks'),
                Text(
                  'Mute or solo one part of the file. A note plays only if '
                  'its channel and its track both play. Long-press a note on '
                  'the player\'s display to see its track.',
                  style: t.bodySmall,
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    const Expanded(child: Text('Colour notes by')),
                    SegmentedButton<bool>(
                      key: const Key('colorBy'),
                      showSelectedIcon: false,
                      style: const ButtonStyle(
                        visualDensity: VisualDensity.compact,
                      ),
                      segments: const [
                        ButtonSegment(value: false, label: Text('Channel')),
                        ButtonSegment(value: true, label: Text('Track')),
                      ],
                      selected: {s.colorByTrack},
                      onSelectionChanged: (v) =>
                          set(s.copyWith(colorByTrack: v.single)),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                for (final tr in player.tracks) ...[
                  _TrackCard(info: tr, settings: s, onChanged: set),
                  const SizedBox(height: 6),
                ],
              ],
              section('Sound'),
              SwitchListTile(
                key: const Key('pitchBend'),
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: const Text('Pitch bend'),
                value: s.pitchBend,
                onChanged: (v) => set(s.copyWith(pitchBend: v)),
              ),
              Row(
                children: [
                  const Expanded(child: Text('Velocity')),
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
                    onSelectionChanged: (v) =>
                        set(s.copyWith(velocity: v.single)),
                  ),
                ],
              ),
              section('Loop A–B'),
              Text(
                'Set A and B at the play head (now '
                '${formatTime(player.position)}), then pick the A–B repeat '
                'on the player.',
                style: t.bodySmall,
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 8,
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
                    child: const Text('Clear'),
                  ),
                ],
              ),
              const SizedBox(height: 20),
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
    Widget toggle(String label, bool on, Key key, VoidCallback tap) => SizedBox(
      height: 32,
      child: OutlinedButton(
        key: key,
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(44, 32),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          backgroundColor: on ? Tokens.legend : null,
          foregroundColor: on ? Tokens.panel : Tokens.legend,
        ),
        onPressed: tap,
        child: Text(label),
      ),
    );
    return Card(
      key: Key('channel$ch'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 8, 6, 2),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    color: Tokens.channel(ch),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '${info.number}. ${info.label}',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Text(
                  '${info.noteCount} notes, '
                  '${noteName(info.lowestNote)}–${noteName(info.highestNote)}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                toggle(
                  'Mute',
                  muted,
                  Key('mute$ch'),
                  () => onChanged(s.copyWith(muted: toggled(s.muted, !muted))),
                ),
                const SizedBox(width: 4),
                toggle(
                  'Solo',
                  solo,
                  Key('solo$ch'),
                  () => onChanged(s.copyWith(solo: toggled(s.solo, !solo))),
                ),
                const SizedBox(width: 4),
                toggle(
                  'Lead',
                  lead,
                  Key('lead$ch'),
                  () => onChanged(s.copyWith(lead: lead ? null : ch)),
                ),
                const Spacer(),
                const Text('Oct'),
                IconButton(
                  key: Key('octDown$ch'),
                  tooltip: 'Octave down',
                  visualDensity: VisualDensity.compact,
                  onPressed: octave > -MusicSettings.maxChannelOctave
                      ? () => onChanged(
                          s.copyWith(
                            octave: {...s.octave, ch: octave - 1}
                              ..removeWhere((_, x) => x == 0),
                          ),
                        )
                      : null,
                  icon: const Icon(Icons.remove, size: 18),
                ),
                SizedBox(
                  width: 22,
                  child: Text(
                    octave > 0 ? '+$octave' : '$octave',
                    key: Key('octave$ch'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontFeatures: tabular),
                  ),
                ),
                IconButton(
                  key: Key('octUp$ch'),
                  tooltip: 'Octave up',
                  visualDensity: VisualDensity.compact,
                  onPressed: octave < MusicSettings.maxChannelOctave
                      ? () => onChanged(
                          s.copyWith(
                            octave: {...s.octave, ch: octave + 1}
                              ..removeWhere((_, x) => x == 0),
                          ),
                        )
                      : null,
                  icon: const Icon(Icons.add, size: 18),
                ),
              ],
            ),
            Row(
              children: [
                const SizedBox(width: 40, child: Text('Level')),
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
                  width: 44,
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

class _TrackCard extends StatelessWidget {
  final TrackInfo info;
  final SongSettings settings;
  final ValueChanged<SongSettings> onChanged;

  const _TrackCard({
    required this.info,
    required this.settings,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final tr = info.track;
    final s = settings;
    final muted = s.mutedTracks.contains(tr);
    final solo = s.soloTracks.contains(tr);
    Set<int> toggled(Set<int> set, bool on) =>
        on ? {...set, tr} : ({...set}..remove(tr));
    Widget toggle(String label, bool on, Key key, VoidCallback tap) => SizedBox(
      height: 32,
      child: OutlinedButton(
        key: key,
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(44, 32),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          backgroundColor: on ? Tokens.legend : null,
          foregroundColor: on ? Tokens.panel : Tokens.legend,
        ),
        onPressed: tap,
        child: Text(label),
      ),
    );
    final small = Theme.of(context).textTheme.bodySmall;
    return Card(
      key: Key('track$tr'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
        child: Row(
          children: [
            Container(
              width: 10,
              height: 10,
              margin: const EdgeInsets.only(right: 6),
              decoration: BoxDecoration(
                color: Tokens.track(tr),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    info.label,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    '${info.noteCount} notes, '
                    '${noteName(info.lowestNote)}–'
                    '${noteName(info.highestNote)}, ch '
                    '${info.channels.map((c) => c + 1).join(', ')}',
                    style: small,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            toggle(
              'Mute',
              muted,
              Key('trackMute$tr'),
              () => onChanged(
                s.copyWith(mutedTracks: toggled(s.mutedTracks, !muted)),
              ),
            ),
            const SizedBox(width: 4),
            toggle(
              'Solo',
              solo,
              Key('trackSolo$tr'),
              () => onChanged(
                s.copyWith(soloTracks: toggled(s.soloTracks, !solo)),
              ),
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
        SizedBox(width: 88, child: Text(label)),
        IconButton(
          tooltip: '$label down',
          onPressed: value > min ? () => onChanged(value - 1) : null,
          icon: const Icon(Icons.remove),
        ),
        SizedBox(
          width: 36,
          child: Text(
            value > 0 ? '+$value' : '$value',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 16,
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

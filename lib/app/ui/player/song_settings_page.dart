/// Song settings: everything that belongs to this song in one place (user
/// 2026-10-15: settings were scattered). Profile, fit, transpose, tempo, the
/// parts list (M16: one card per track × channel), sound options and the
/// A–B loop. All apply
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
import 'note_colors.dart';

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
        final parts = player.parts;
        final colors = NoteColors(parts);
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
            // Top padding: room for the Profile box's floating label, which
            // was cut off under the app bar with 0 (user, 2026-10-21).
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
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
              section('Parts'),
              Text(
                'Each part is one track of the file on one channel. Mute and '
                'Solo act on the part. Lead (that channel\'s top note always '
                'gets voice 1), Octave and Level (fewer pulses: thinner, not '
                'quieter) belong to the channel. Long-press a note on the '
                'player\'s display to find its part.',
                style: t.bodySmall,
              ),
              const SizedBox(height: 6),
              if (parts.isEmpty)
                Text('No parts with notes.', style: t.bodySmall),
              for (final g in _byTrack(parts)) ...[
                // One-track files (format 0) look like a channel list: no
                // "mute the whole file" header.
                // (Parts are sorted by track: several tracks iff the first
                // and last differ.)
                if (g.length >= 2 && parts.first.track != parts.last.track)
                  _TrackHeader(parts: g, settings: s, onChanged: set),
                for (final p in g) ...[
                  _PartCard(
                    info: p,
                    settings: s,
                    color: colors.note(p.channel, p.track),
                    shared: [
                      for (final o in parts)
                        if (o.channel == p.channel && o.key != p.key) o,
                    ],
                    onChanged: set,
                  ),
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

/// Parts grouped by track, in order ([partSummaries] sorts by track).
List<List<PartInfo>> _byTrack(List<PartInfo> parts) {
  final out = <List<PartInfo>>[];
  for (final p in parts) {
    if (out.isEmpty || out.last.first.track != p.track) out.add([]);
    out.last.add(p);
  }
  return out;
}

/// A Mute / Solo / Lead toggle: filled when on.
Widget _toggle(String label, bool on, Key key, VoidCallback tap) => SizedBox(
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

/// One part (M16): Mute / Solo for the part; Lead, Octave and Level for its
/// channel, shared with the [shared] parts on the same channel.
class _PartCard extends StatelessWidget {
  final PartInfo info;
  final SongSettings settings;
  final Color color;
  final List<PartInfo> shared;
  final ValueChanged<SongSettings> onChanged;

  const _PartCard({
    required this.info,
    required this.settings,
    required this.color,
    required this.shared,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final k = info.key;
    final ch = info.channel;
    final s = settings;
    final muted = s.partMuted(k);
    final solo = s.partSolo(k);
    final lead = s.lead == ch;
    final octave = s.octave[ch] ?? 0;
    final level = s.level[ch] ?? 100;
    // Not muted itself, but another part is in Solo.
    final silent = !muted && !s.partPlays(info.track, ch);
    final small = Theme.of(context).textTheme.bodySmall;
    final instrument = info.instrument;
    final several = info.partsInTrack > 1;
    final trackName = info.trackName?.trim() ?? '';
    return Card(
      key: Key('part$k'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 8, 6, 2),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Swatch(key: Key('partSwatch$k'), color: color),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    info.label,
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: muted || silent ? Tokens.legendDim : null,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Text(
                  '${info.noteCount} notes, '
                  '${noteName(info.lowestNote)}–${noteName(info.highestNote)}',
                  style: small,
                ),
              ],
            ),
            // Several channels in one track: the title is the instrument, so
            // the track name goes here.
            Text(
              'Track ${info.track + 1}'
              '${several && trackName.isNotEmpty ? ' · $trackName' : ''}'
              ' · ch ${ch + 1}'
              '${!several && instrument != null && instrument != info.label ? ' · $instrument' : ''}',
              style: small,
              overflow: TextOverflow.ellipsis,
            ),
            if (silent)
              Text(
                'Silent: another part is in Solo.',
                key: Key('partSilent$k'),
                style: small,
              ),
            if (shared.isNotEmpty)
              Text(
                'ch ${ch + 1} shared with '
                '${shared.map((o) => o.label).join(', ')}: Lead, Octave and '
                'Level apply to ${shared.length == 1 ? 'both' : 'all'}.',
                key: Key('partShared$k'),
                style: small,
              ),
            const SizedBox(height: 4),
            Row(
              children: [
                _toggle(
                  'Mute',
                  muted,
                  Key('partMute$k'),
                  () => onChanged(s.withPartsMuted([k], !muted)),
                ),
                const SizedBox(width: 4),
                _toggle(
                  'Solo',
                  solo,
                  Key('partSolo$k'),
                  () => onChanged(s.withPartsSolo([k], !solo)),
                ),
                const SizedBox(width: 4),
                _toggle(
                  'Lead',
                  lead,
                  Key('partLead$k'),
                  () => onChanged(s.copyWith(lead: lead ? null : ch)),
                ),
                const Spacer(),
                const Text('Oct'),
                IconButton(
                  key: Key('partOctDown$k'),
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
                    key: Key('partOctave$k'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontFeatures: tabular),
                  ),
                ),
                IconButton(
                  key: Key('partOctUp$k'),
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
                    key: Key('partLevel$k'),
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

/// Above the parts of a track that uses several channels: Mute / Solo for
/// all of them at once.
class _TrackHeader extends StatelessWidget {
  final List<PartInfo> parts;
  final SongSettings settings;
  final ValueChanged<SongSettings> onChanged;

  const _TrackHeader({
    required this.parts,
    required this.settings,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final s = settings;
    final track = parts.first.track;
    final name = parts.first.trackName?.trim();
    final keys = [for (final p in parts) p.key];
    final allMuted = keys.every(s.partMuted);
    final allSolo = keys.every(s.partSolo);
    return Padding(
      key: Key('trackHeader$track'),
      padding: const EdgeInsets.fromLTRB(2, 4, 0, 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              'Track ${track + 1}'
              '${name != null && name.isNotEmpty ? ' · $name' : ''}'
              ' · ${parts.length} channels',
              style: const TextStyle(fontWeight: FontWeight.w600),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          _toggle(
            'Mute track',
            allMuted,
            Key('trackMute$track'),
            () => onChanged(s.withPartsMuted(keys, !allMuted)),
          ),
          const SizedBox(width: 4),
          _toggle(
            'Solo track',
            allSolo,
            Key('trackSolo$track'),
            () => onChanged(s.withPartsSolo(keys, !allSolo)),
          ),
        ],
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

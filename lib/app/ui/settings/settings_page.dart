/// Settings: everything that is not per song, in one place (user
/// 2026-10-15: settings were scattered). Output (polarity, volume warning,
/// sample rate, silence before playing, auto-disarm), Profiles, Tools
/// (export, help), About. Bench tools are in the Generator tab.
library;

import 'package:flutter/material.dart';

import '../../../core/render/pulse_renderer.dart';
import '../../output/output_options.dart';
import '../../output/volume_guard.dart';
import '../../player/player_controller.dart';
import '../widgets/tab_listenable_builder.dart';
import 'credits_page.dart';
import 'help_page.dart';

/// Shown in About; keep in step with pubspec.yaml.
const appVersion = '1.0.0';

class SettingsPage extends StatelessWidget {
  final PlayerController player;
  final VolumeGuard? volume;
  final OutputOptions? options;

  /// Exports the current song as WAV; null hides the entry.
  final Future<String> Function()? exportWav;

  /// Opens profile management.
  final WidgetBuilder? profilesPage;

  const SettingsPage({
    super.key,
    required this.player,
    this.volume,
    this.options,
    this.exportWav,
    this.profilesPage,
  });

  @override
  Widget build(BuildContext context) {
    return TabListenableBuilder(
      listenable: Listenable.merge([player, ?volume, ?options]),
      builder: (context) {
        final t = Theme.of(context).textTheme;
        final v = volume;
        return Scaffold(
          appBar: AppBar(title: const Text('Settings')),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            children: [
              Text('Output', style: t.titleMedium),
              const SizedBox(height: 8),
              Text(
                'Choose the setting where the coil fires once per pulse at '
                'the lowest volume. Most Bluetooth receivers need Inverted.',
                style: t.bodySmall,
              ),
              const SizedBox(height: 8),
              // An outlined button, not a text link: on the phone the plain
              // "How to choose" read as text (user, 2026-10-21).
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  key: const Key('polarityHelp'),
                  onPressed: () => _polarityHelp(context),
                  icon: const Icon(Icons.help_outline),
                  label: const Text('How to choose the polarity'),
                ),
              ),
              const SizedBox(height: 8),
              SegmentedButton<OutputPolarity>(
                key: const Key('outputPolarity'),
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
                onSelectionChanged: (s) => player.setPolarity(s.single),
              ),
              if (v != null) ...[
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Warn from volume ${v.warnStep} of ${v.max} '
                        '(${(v.warnStep / v.max * 100).round()} %, now '
                        '${v.current})',
                        key: const Key('volumeLevel'),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Warn earlier',
                      onPressed: v.warnStep > 1
                          ? () => v.setWarnStep(v.warnStep - 1)
                          : null,
                      icon: const Icon(Icons.remove),
                    ),
                    IconButton(
                      tooltip: 'Warn later',
                      onPressed: v.warnStep < v.max
                          ? () => v.setWarnStep(v.warnStep + 1)
                          : null,
                      icon: const Icon(Icons.add),
                    ),
                  ],
                ),
                Text(
                  'Set it to the highest volume that still gives one clean '
                  'burst per pulse on your bench.',
                  style: t.bodySmall,
                ),
              ],
              const SizedBox(height: 16),
              Text('Auto-disarm', style: t.bodyMedium),
              const SizedBox(height: 6),
              if (options != null)
                SegmentedButton<int>(
                  key: const Key('idleDisarm'),
                  showSelectedIcon: false,
                  segments: [
                    for (final c in OutputOptions.idleChoices)
                      ButtonSegment(
                        value: c,
                        label: Text(c < 60 ? '${c}s' : '${c ~/ 60}m'),
                      ),
                  ],
                  selected: {options!.idleSeconds},
                  onSelectionChanged: (c) => options!.setIdleSeconds(c.single),
                ),
              const SizedBox(height: 4),
              Text(
                'Disarms after this long with nothing playing (a paused or '
                'finished song counts as nothing). Live and the generator '
                'count as playing while they run. While armed, the screen '
                'stays on.',
                style: t.bodySmall,
              ),
              const SizedBox(height: 16),
              Text('Silence before playing', style: t.bodyMedium),
              const SizedBox(height: 6),
              if (options != null)
                SegmentedButton<double>(
                  key: const Key('leadIn'),
                  segments: [
                    for (final c in OutputOptions.leadInChoices)
                      ButtonSegment(
                        value: c,
                        label: Text(
                          '${c == c.roundToDouble() ? c.round() : c} s',
                        ),
                      ),
                  ],
                  selected: {options!.leadIn},
                  onSelectionChanged: (c) => options!.setLeadIn(c.single),
                ),
              const SizedBox(height: 4),
              Text(
                'Exact silence before every start, resume and seek. If the '
                'first notes are missing over Bluetooth, the receiver is '
                'still waking up: try 1 s or 2 s.',
                style: t.bodySmall,
              ),
              const SizedBox(height: 16),
              Text('Sample rate', style: t.bodyMedium),
              const SizedBox(height: 6),
              if (options != null)
                SegmentedButton<SampleRateChoice>(
                  key: const Key('sampleRate'),
                  segments: const [
                    ButtonSegment(
                      value: SampleRateChoice.native,
                      label: Text('Device'),
                    ),
                    ButtonSegment(
                      value: SampleRateChoice.rate44100,
                      label: Text('44.1 kHz'),
                    ),
                    ButtonSegment(
                      value: SampleRateChoice.rate48000,
                      label: Text('48 kHz'),
                    ),
                  ],
                  selected: {options!.sampleRate},
                  onSelectionChanged: (c) => options!.setSampleRate(c.single),
                ),
              const SizedBox(height: 4),
              Text(
                'Now: ${player.sampleRate == null ? 'device default' : '${player.sampleRate} Hz'}. '
                'Keep "Device" unless a test needs a fixed rate; a forced rate '
                'may be resampled by the phone. Applies after Stop.',
                style: t.bodySmall,
              ),
              const Divider(height: 28),
              Text('Profiles', style: t.titleMedium),
              ListTile(
                key: const Key('openProfiles'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.tune),
                title: const Text('Manage profiles'),
                subtitle: Text(
                  'Now: ${player.profile.name}. Add, edit, duplicate, import, '
                  'export.',
                ),
                onTap: profilesPage == null
                    ? null
                    : () => Navigator.of(
                        context,
                      ).push(MaterialPageRoute<void>(builder: profilesPage!)),
              ),
              const Divider(height: 28),
              Text('Tools and help', style: t.titleMedium),
              ListTile(
                key: const Key('openHelp'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.help_outline),
                title: const Text('Help'),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const HelpPage()),
                ),
              ),
              if (exportWav != null)
                ListTile(
                  key: const Key('exportWav'),
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.save_alt),
                  title: const Text('Export WAV'),
                  subtitle: const Text(
                    'The current song as pulse audio, with this profile and '
                    'its limits.',
                  ),
                  enabled: player.song != null,
                  onTap: () async {
                    final text = await exportWav!();
                    if (context.mounted) {
                      ScaffoldMessenger.of(context)
                          .showSnackBar(SnackBar(content: Text(text)));
                    }
                  },
                ),
              const Divider(height: 32),
              Text('About', style: t.titleMedium),
              const SizedBox(height: 4),
              const Text('Tesla MIDI $appVersion', key: Key('version')),
              ListTile(
                key: const Key('openCredits'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.copyright),
                title: const Text('Credits'),
                subtitle: const Text('Bundled music and typeface licenses'),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const CreditsPage()),
                ),
              ),
              Text(
                'PCB\'n Chill. No ads, no tracking, no network. '
                'Typeface: Barlow (SIL Open Font License).',
                style: t.bodySmall,
              ),
            ],
          ),
        );
      },
    );
  }
}

/// The polarity guide as a sheet (the same text as in Help).
Future<void> _polarityHelp(BuildContext context) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  builder: (c) => SafeArea(
    child: ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(c).size.height * 0.75,
      ),
      child: ListView(
        key: const Key('polarityGuide'),
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        children: [
          Text(
            'Choosing the polarity',
            style: Theme.of(c).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          for (final s in polarityGuide)
            Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(s)),
        ],
      ),
    ),
  ),
);

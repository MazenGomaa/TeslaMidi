/// Settings: everything that is not per song, in one place (user
/// 2026-10-15: settings were scattered). Output (polarity, volume warning,
/// sample rate), Profiles, Tools (export, developer options), Help, About (7
/// taps on the version unlock developer options).
library;

import 'package:flutter/material.dart';

import '../../../core/render/pulse_renderer.dart';
import '../../dev/dev_options.dart';
import '../../output/volume_guard.dart';
import '../../player/player_controller.dart';
import '../theme.dart';
import 'help_page.dart';

/// Shown in About; keep in step with pubspec.yaml.
const appVersion = '1.0.0';

class SettingsPage extends StatelessWidget {
  final PlayerController player;
  final VolumeGuard? volume;
  final DevOptions? dev;

  /// Opens the developer options (M4), when unlocked.
  final WidgetBuilder? devPage;

  /// Exports the current song as WAV; null hides the entry.
  final Future<String> Function()? exportWav;

  /// Opens profile management.
  final WidgetBuilder? profilesPage;

  const SettingsPage({
    super.key,
    required this.player,
    this.volume,
    this.dev,
    this.devPage,
    this.exportWav,
    this.profilesPage,
  });

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([player, ?volume, ?dev]),
      builder: (context, _) {
        final t = Theme.of(context).textTheme;
        final v = volume;
        return Scaffold(
          appBar: AppBar(title: const Text('Settings')),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            children: [
              if (dev?.changed ?? false)
                const Padding(
                  padding: EdgeInsets.only(bottom: 12),
                  child: Text(
                    'Developer options are changed from their defaults.',
                    key: Key('devBanner'),
                    style: TextStyle(color: Tokens.hazard),
                  ),
                ),
              Text('Output', style: t.titleMedium),
              const SizedBox(height: 8),
              Text(
                'The pulse must reach the interrupter going up first. Use '
                'Inverted if your receiver flips it (check with a scope).',
                style: t.bodySmall,
              ),
              const SizedBox(height: 8),
              SegmentedButton<OutputPolarity>(
                key: const Key('morePolarity'),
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
              Text(
                'Sample rate: ${player.sampleRate == null ? 'device default' : '${player.sampleRate} Hz'}'
                '${dev?.forcedRate == null ? '' : ' (forced by developer options)'}',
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
              if (dev?.unlocked ?? false)
                ListTile(
                  key: const Key('openDev'),
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.developer_mode),
                  title: const Text('Developer options'),
                  onTap: devPage == null
                      ? null
                      : () => Navigator.of(context)
                            .push(MaterialPageRoute<void>(builder: devPage!)),
                ),
              const Divider(height: 32),
              Text('About', style: t.titleMedium),
              const SizedBox(height: 4),
              GestureDetector(
                key: const Key('version'),
                onTap: () {
                  final left = dev?.tap();
                  if (left == null) return;
                  final text = left == 0
                      ? 'Developer options are on.'
                      : (left <= 3
                            ? '$left more taps for developer options.'
                            : null);
                  if (text != null) {
                    ScaffoldMessenger.of(context)
                      ..hideCurrentSnackBar()
                      ..showSnackBar(SnackBar(content: Text(text)));
                  }
                },
                child: const Text('Tesla MIDI $appVersion'),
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

/// Developer options (music-and-profiles.md §4). Everything here still goes
/// through the safety engine. On-time, Max duty and the pulse shape are in
/// the profile editor while these options are on.
library;

import 'package:flutter/material.dart';

import '../../../core/render/waveform_renderer.dart';
import '../../../core/safety/safety_engine.dart' show Verdict;
import '../../../core/tools/test_signals.dart';
import '../../dev/dev_options.dart';
import '../../live/live_controller.dart';
import '../../player/player_controller.dart';
import '../theme.dart';

class DevPage extends StatefulWidget {
  final DevOptions dev;
  final PlayerController player;
  final LiveController? live;

  /// Switches to the Player after loading a test signal.
  final VoidCallback onLoaded;

  const DevPage({
    super.key,
    required this.dev,
    required this.player,
    required this.onLoaded,
    this.live,
  });

  @override
  State<DevPage> createState() => _DevPageState();
}

class _DevPageState extends State<DevPage> {
  double _rate = 100;

  @override
  Widget build(BuildContext context) {
    final dev = widget.dev;
    final player = widget.player;
    final t = Theme.of(context).textTheme;
    return ListenableBuilder(
      listenable: Listenable.merge([dev, player]),
      builder: (context, _) {
        final idle =
            player.state != PlayerState.playing &&
            player.state != PlayerState.loading;
        final liveLog = widget.live?.running ?? false;
        return Scaffold(
          appBar: AppBar(title: const Text('Developer options')),
          body: ListView(
            key: const Key('devList'),
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            children: [
              const Text(
                'For troubleshooting. Every signal here still goes through '
                'the safety engine. While an option differs from its default, '
                'every screen shows a warning.',
                style: TextStyle(color: Tokens.hazard),
              ),
              const SizedBox(height: 16),
              Text('Sample rate', style: t.titleMedium),
              SegmentedButton<SampleRateChoice>(
                key: const Key('devRate'),
                segments: const [
                  ButtonSegment(
                    value: SampleRateChoice.native,
                    label: Text('Native'),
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
                selected: {dev.sampleRate},
                onSelectionChanged: idle
                    ? (s) => dev.setSampleRate(s.single)
                    : null,
              ),
              Text(
                'Now ${player.sampleRate ?? '–'} Hz. Applies when stopped.',
                style: t.bodySmall,
              ),
              const SizedBox(height: 16),
              Text('Test waveform', style: t.titleMedium),
              Text(
                'Instead of the pulse train: one voice, one safety event per '
                'cycle. Square and saw work; triangle and sine cross slowly '
                'and can double-fire after a codec. All sound the same pitch '
                'on a fixed-burst coil.',
                style: t.bodySmall,
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 8,
                children: [
                  for (final w in TestWaveform.values)
                    ChoiceChip(
                      key: Key('wave_${w.name}'),
                      label: Text(
                        w == TestWaveform.none
                            ? 'Off (pulse train)'
                            : '${w.name[0].toUpperCase()}${w.name.substring(1)}',
                      ),
                      selected: dev.waveform == w,
                      onSelected: (_) => dev.setWaveform(w),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Text('Test signals', style: t.titleMedium),
              Text(
                'Loaded into the player like a song, with the current '
                'profile\'s limits.',
                style: t.bodySmall,
              ),
              ListTile(
                key: const Key('sigSingle'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Single pulse every second'),
                enabled: idle,
                onTap: () => _load(TestSignal.singlePulse),
              ),
              ListTile(
                key: const Key('sigRate'),
                contentPadding: EdgeInsets.zero,
                title: Text('Fixed rate: ${_rate.round()} pulses per second'),
                enabled: idle,
                onTap: () => _load(TestSignal.fixedRate),
              ),
              Slider(
                key: const Key('sigRateSlider'),
                value: _rate,
                min: 1,
                max: 2000,
                divisions: 1999,
                onChanged: (v) => setState(() => _rate = v),
              ),
              ListTile(
                key: const Key('sigSweep'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Tone sweep 60 to 1000 Hz'),
                enabled: idle,
                onTap: () => _load(TestSignal.sweep),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      liveLog ? 'Event log (live)' : 'Event log (player)',
                      style: t.titleMedium,
                    ),
                  ),
                  IconButton(
                    key: const Key('refreshLog'),
                    tooltip: 'Refresh',
                    onPressed: () => setState(() {}),
                    icon: const Icon(Icons.refresh),
                  ),
                ],
              ),
              Text(
                'Last 200 pulses with time and decision.',
                style: t.bodySmall,
              ),
              const SizedBox(height: 4),
              _Log(
                entries: liveLog ? widget.live!.eventLog() : player.eventLog(),
              ),
              const SizedBox(height: 24),
              OutlinedButton(
                key: const Key('devOff'),
                onPressed: () async {
                  await dev.lock();
                  if (context.mounted) Navigator.of(context).pop();
                },
                child: const Text('Turn developer options off'),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _load(TestSignal s) async {
    await widget.player.loadTestSignal(s, rate: _rate);
    if (!mounted) return;
    Navigator.of(context).pop();
    widget.onLoaded();
  }
}

class _Log extends StatelessWidget {
  final List<({double time, Verdict verdict})> entries;
  const _Log({required this.entries});

  @override
  Widget build(BuildContext context) {
    if (entries.isEmpty) {
      return Text(
        'Nothing yet: play something.',
        style: Theme.of(context).textTheme.bodySmall,
      );
    }
    final shown = entries.reversed.take(200).toList();
    return Container(
      key: const Key('eventLog'),
      height: 240,
      decoration: BoxDecoration(
        color: Tokens.display,
        borderRadius: BorderRadius.circular(Tokens.displayRadius),
        border: Border.all(color: Tokens.displayFrame),
      ),
      child: ListView.builder(
        itemCount: shown.length,
        itemBuilder: (context, i) {
          final e = shown[i];
          final (label, color) = switch (e.verdict) {
            Verdict.accepted => ('sent', Tokens.traceYellow),
            Verdict.droppedGap => ('dropped: gap', Tokens.traceCyan),
            Verdict.droppedLimit => ('dropped: limit', Tokens.stopRed),
          };
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
            child: Text(
              '${e.time.toStringAsFixed(5)} s  $label',
              style: TextStyle(
                color: color,
                fontSize: 13,
                fontFeatures: tabular,
              ),
            ),
          );
        },
      ),
    );
  }
}

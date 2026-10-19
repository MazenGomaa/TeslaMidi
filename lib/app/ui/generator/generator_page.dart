/// Generator tab (M6, screens.md §8): a function generator for the bench.
/// The top part (scope, frequency, Start/Stop, Shot) never scrolls; the
/// settings sit in tabs below it. Everything goes through the safety engine.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../core/generator/generator_settings.dart';
import '../../../core/generator/waveform.dart';
import '../../../core/render/pulse_renderer.dart';
import '../../../core/render/pulse_shape.dart';
import '../../../core/safety/safety_settings.dart';
import '../../generator/generator_controller.dart';
import '../../player/player_controller.dart';
import '../format.dart';
import '../theme.dart';
import '../widgets/event_log.dart';
import '../widgets/tab_listenable_builder.dart';

part 'generator_tabs.dart';

class GeneratorPage extends StatelessWidget {
  final GeneratorController gen;
  final PlayerController player;
  const GeneratorPage({super.key, required this.gen, required this.player});

  @override
  Widget build(BuildContext context) {
    return TabListenableBuilder(
      listenable: Listenable.merge([gen, gen.arm]),
      builder: (context) {
        final s = gen.settings;
        final notes = [...s.blockers, ...s.warnings];
        return Scaffold(
          body: Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Header(gen: gen),
                const SizedBox(height: 4),
                SizedBox(
                  height: 104,
                  child: RepaintBoundary(
                    child: ListenableBuilder(
                      listenable: gen.display,
                      builder: (_, _) => _Scope(gen: gen),
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                ListenableBuilder(
                  listenable: gen.display,
                  builder: (_, _) => _Readout(gen: gen),
                ),
                _FrequencyBar(gen: gen),
                const SizedBox(height: 4),
                _Transport(gen: gen),
                if (gen.message != null)
                  Text(
                    gen.message!,
                    key: const Key('genMessage'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Tokens.hazard, fontSize: 13),
                  ),
                for (final n in notes.take(2))
                  Text(
                    n,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Tokens.hazard, fontSize: 12),
                  ),
                Expanded(
                  child: _Sections(gen: gen, player: player),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

// ---------------------------------------------------------------- header

class _Header extends StatelessWidget {
  final GeneratorController gen;
  const _Header({required this.gen});

  @override
  Widget build(BuildContext context) {
    final s = gen.settings;
    return Row(
      children: [
        Text('Generator', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(width: 8),
        Expanded(
          child: SegmentedButton<GenMode>(
            key: const Key('genMode'),
            showSelectedIcon: false,
            style: const ButtonStyle(visualDensity: VisualDensity.compact),
            segments: const [
              ButtonSegment(value: GenMode.pulses, label: Text('Pulses')),
              ButtonSegment(value: GenMode.waveform, label: Text('Waveform')),
            ],
            selected: {s.mode},
            onSelectionChanged: (m) => gen.update(s.copyWith(mode: m.single)),
          ),
        ),
        IconButton(
          key: const Key('genPresets'),
          tooltip: 'Presets',
          icon: const Icon(Icons.bookmarks_outlined),
          onPressed: () => _presets(context),
        ),
      ],
    );
  }

  Future<void> _presets(BuildContext context) => showModalBottomSheet<void>(
    context: context,
    backgroundColor: Tokens.panel,
    isScrollControlled: true,
    builder: (_) => ListenableBuilder(
      listenable: gen,
      builder: (context, _) => _PresetSheet(gen: gen),
    ),
  );
}

class _PresetSheet extends StatelessWidget {
  final GeneratorController gen;
  const _PresetSheet({required this.gen});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.7,
        ),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          children: [
            Row(
              children: [
                Expanded(child: Text('Presets', style: t.titleMedium)),
                TextButton.icon(
                  key: const Key('savePreset'),
                  icon: const Icon(Icons.save_outlined),
                  label: const Text('Save current'),
                  onPressed: () => _save(context),
                ),
              ],
            ),
            for (final p in gen.presets)
              ListTile(
                key: Key('preset_${p.name}'),
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(p.name),
                subtitle: p.builtIn ? const Text('Built-in') : null,
                onTap: () {
                  gen.loadPreset(p);
                  Navigator.of(context).pop();
                },
                trailing: p.builtIn
                    ? null
                    : IconButton(
                        tooltip: 'Delete',
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () => gen.deletePreset(p),
                      ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _save(BuildContext context) async {
    final c = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Save preset'),
        content: TextField(
          key: const Key('presetName'),
          controller: c,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Name'),
          onSubmitted: (v) => Navigator.of(context).pop(v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('presetSaveOk'),
            onPressed: () => Navigator.of(context).pop(c.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (name != null) await gen.savePreset(name);
  }
}

// ---------------------------------------------------------------- scope

class _Scope extends StatelessWidget {
  final GeneratorController gen;
  const _Scope({required this.gen});

  static const windows = [0.001, 0.005, 0.02, 0.1];

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: Tokens.displayBox,
      child: Stack(
        children: [
          Positioned.fill(
            child: CustomPaint(
              key: const Key('genScope'),
              painter: _ScopePainter(gen.scope),
            ),
          ),
          Positioned(
            right: 2,
            top: 0,
            child: Row(
              children: [
                for (final w in windows)
                  InkWell(
                    onTap: () => gen.setScopeWindow(w),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 3,
                      ),
                      child: Text(
                        '${(w * 1000).round()} ms',
                        style: TextStyle(
                          fontSize: 11,
                          color: gen.scopeWindow == w
                              ? Tokens.traceCyan
                              : Tokens.legendDim,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (!gen.running)
            const Center(
              child: Text(
                'Scope shows the real output while running',
                style: TextStyle(color: Tokens.legendDim, fontSize: 12),
              ),
            ),
        ],
      ),
    );
  }
}

class _ScopePainter extends CustomPainter {
  final Float32List samples;
  _ScopePainter(this.samples);

  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()
      ..color = Tokens.graticule
      ..strokeWidth = 1;
    final mid = size.height / 2;
    canvas.drawLine(Offset(0, mid), Offset(size.width, mid), grid);
    for (var i = 1; i < 10; i++) {
      final x = size.width * i / 10;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), grid);
    }
    if (samples.isEmpty) return;
    final trace = Paint()
      ..color = Tokens.traceYellow
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;
    final path = Path();
    final n = samples.length;
    final scale = (size.height / 2 - 4);
    for (var i = 0; i < n; i++) {
      final x = size.width * i / math.max(1, n - 1);
      final y = mid - samples[i] * scale;
      i == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
    }
    canvas.drawPath(path, trace);
  }

  @override
  bool shouldRepaint(_ScopePainter old) => !identical(old.samples, samples);
}

// ---------------------------------------------------------------- readout

String _hz(double f) => f >= 100
    ? f.toStringAsFixed(1)
    : (f >= 10 ? f.toStringAsFixed(2) : f.toStringAsFixed(3));

class _Readout extends StatelessWidget {
  final GeneratorController gen;
  const _Readout({required this.gen});

  @override
  Widget build(BuildContext context) {
    final s = gen.settings;
    final safety = gen.effectiveSafety;
    final c = gen.counters;
    final d = gen.delay;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(
          '${_hz(s.frequency)} Hz',
          key: const Key('genFrequency'),
          style: Theme.of(context).textTheme.displaySmall,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Text(
              '${gen.running ? 'asked ${gen.askedRate.round()}/s, out ' : ''}'
              '${gen.bps} BPS of ${safety.effectiveMaxBps.round()}'
              '${safety.onTime == null ? '' : '  duty ${(gen.bps * safety.onTime! * 100).toStringAsFixed(1)} %'}\n'
              'Sent ${c?.sent ?? 0}  Gap ${c?.droppedGap ?? 0}  '
              'Limit ${c?.droppedLimit ?? 0}'
              '${d == null ? '' : '  delay ${(d.buffered * 1000).round()}${d.total == null ? '' : '/${(d.total! * 1000).round()}'} ms'}',
              key: const Key('genCounters'),
              textAlign: TextAlign.right,
              style: const TextStyle(fontSize: 13, fontFeatures: tabular),
            ),
          ),
        ),
      ],
    );
  }
}

class _FrequencyBar extends StatelessWidget {
  final GeneratorController gen;
  const _FrequencyBar({required this.gen});

  static final double _lo = math.log(GeneratorSettings.minFrequency);
  static final double _hi = math.log(GeneratorSettings.maxFrequency);

  /// Horizontal inset of the slider track (= overlay radius).
  static const double _inset = 14;
  static const _ticks = [
    (0.1, '0.1'),
    (1.0, '1'),
    (10.0, '10'),
    (100.0, '100'),
    (1000.0, '1k'),
    (5000.0, '5k Hz'),
  ];

  @override
  Widget build(BuildContext context) {
    final s = gen.settings;
    void set(double f) => gen.update(s.copyWith(frequency: f));
    Widget step(String label, double Function(double) f, String key) =>
        Expanded(
          child: OutlinedButton(
            key: Key(key),
            style: OutlinedButton.styleFrom(
              padding: EdgeInsets.zero,
              minimumSize: const Size(0, 34),
              visualDensity: VisualDensity.compact,
            ),
            onPressed: () => set(f(s.frequency)),
            child: Text(label, style: const TextStyle(fontSize: 14)),
          ),
        );
    return Column(
      children: [
        // Logarithmic on purpose: equal travel per octave, so 0.1 Hz and
        // 5 kHz both fit (user 2026-10-19 chose option A: keep it, label
        // it). The track and the labels share one inset.
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            overlayShape: const RoundSliderOverlayShape(overlayRadius: _inset),
            trackShape: const RectangularSliderTrackShape(),
          ),
          child: SizedBox(
            height: 28,
            child: Slider(
              key: const Key('genSlider'),
              min: _lo,
              max: _hi,
              value: math.log(s.frequency).clamp(_lo, _hi),
              onChanged: (v) {
                final f = math.exp(v);
                // Round to 3 significant digits while dragging.
                final p = math.pow(10, (math.log(f) / math.ln10).floor() - 2);
                set((f / p).roundToDouble() * p);
              },
            ),
          ),
        ),
        SizedBox(
          key: const Key('genSliderTicks'),
          height: 14,
          child: LayoutBuilder(
            builder: (context, c) {
              final w = c.maxWidth - 2 * _inset;
              return Stack(
                clipBehavior: Clip.none,
                children: [
                  for (final (f, label) in _ticks)
                    Positioned(
                      left: _inset + (math.log(f) - _lo) / (_hi - _lo) * w - 20,
                      width: 40,
                      child: Text(
                        label,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 11,
                          color: Tokens.legendDim,
                          fontFeatures: tabular,
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
        Row(
          children: [
            step('÷2', (f) => f / 2, 'fHalf'),
            const SizedBox(width: 4),
            step('−10', (f) => f - 10, 'fMinus10'),
            const SizedBox(width: 4),
            step('−1', (f) => f - 1, 'fMinus1'),
            const SizedBox(width: 4),
            Expanded(
              child: OutlinedButton(
                key: const Key('fEdit'),
                style: OutlinedButton.styleFrom(
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(0, 34),
                ),
                onPressed: () async {
                  final v = await _askNumber(
                    context,
                    'Frequency (Hz)',
                    s.frequency,
                  );
                  if (v != null) set(v);
                },
                child: const Icon(Icons.edit, size: 18),
              ),
            ),
            const SizedBox(width: 4),
            step('+1', (f) => f + 1, 'fPlus1'),
            const SizedBox(width: 4),
            step('+10', (f) => f + 10, 'fPlus10'),
            const SizedBox(width: 4),
            step('×2', (f) => f * 2, 'fDouble'),
          ],
        ),
      ],
    );
  }
}

Future<double?> _askNumber(
  BuildContext context,
  String label,
  double value,
) async {
  final c = TextEditingController(text: _plain(value));
  final r = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(label),
      content: TextField(
        key: const Key('numberInput'),
        controller: c,
        autofocus: true,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        onSubmitted: (v) => Navigator.of(context).pop(v),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('numberOk'),
          onPressed: () => Navigator.of(context).pop(c.text),
          child: const Text('Set'),
        ),
      ],
    ),
  );
  return r == null ? null : double.tryParse(r.replaceAll(',', '.'));
}

String _plain(double v) => plainNumber(v, digits: 4);

class _Transport extends StatelessWidget {
  final GeneratorController gen;
  const _Transport({required this.gen});

  @override
  Widget build(BuildContext context) {
    final armed = gen.arm.armed;
    return SizedBox(
      height: 48,
      child: Row(
        children: [
          Expanded(
            flex: 3,
            child: FilledButton.icon(
              key: const Key('genStart'),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
                backgroundColor: gen.running ? Tokens.control : Tokens.legend,
                foregroundColor: gen.running ? Tokens.legend : Tokens.panel,
              ),
              onPressed: gen.running
                  ? () => gen.stop()
                  : (armed ? () => gen.start() : null),
              icon: Icon(gen.running ? Icons.stop : Icons.play_arrow),
              label: Text(
                gen.running ? 'Stop' : (armed ? 'Start' : 'Arm first'),
                style: const TextStyle(fontSize: 16),
              ),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            flex: 2,
            child: FilterChip(
              key: const Key('genTone'),
              label: const Text('Tone'),
              selected: gen.toneOn,
              onSelected: gen.setToneOn,
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            flex: 2,
            child: OutlinedButton(
              key: const Key('genShot'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
                padding: EdgeInsets.zero,
              ),
              onPressed: armed ? () => gen.fire() : null,
              child: Text('Shot ×${gen.settings.shots}'),
            ),
          ),
        ],
      ),
    );
  }
}

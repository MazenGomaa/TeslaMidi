/// Generator tab (M6, screens.md §8): a function generator for the bench.
/// The top part (scope, frequency, Start/Stop, Shot) never scrolls; the
/// settings sit in tabs below it. Everything goes through the safety engine.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../core/generator/generator_settings.dart';
import '../../../core/render/pulse_renderer.dart';
import '../../../core/render/pulse_shape.dart';
import '../../../core/render/waveform_renderer.dart' show TestWaveform;
import '../../../core/safety/safety_settings.dart';
import '../../generator/generator_controller.dart';
import '../../player/player_controller.dart';
import '../theme.dart';
import '../widgets/event_log.dart';
import '../widgets/tab_listenable_builder.dart';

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
      decoration: BoxDecoration(
        color: Tokens.display,
        borderRadius: BorderRadius.circular(Tokens.displayRadius),
        border: Border.all(color: Tokens.displayFrame),
      ),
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
        SizedBox(
          height: 32,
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

String _plain(double v) {
  final s = v.toStringAsFixed(4);
  return s.contains('.') ? s.replaceFirst(RegExp(r'\.?0+$'), '') : s;
}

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

// ---------------------------------------------------------------- sections

class _Sections extends StatelessWidget {
  final GeneratorController gen;
  final PlayerController player;
  const _Sections({required this.gen, required this.player});

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 6,
      child: Column(
        children: [
          const TabBar(
            key: Key('genTabs'),
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            labelPadding: EdgeInsets.symmetric(horizontal: 12),
            tabs: [
              Tab(height: 36, text: 'Tone'),
              Tab(height: 36, text: 'Gate'),
              Tab(height: 36, text: 'Sweep'),
              Tab(height: 36, text: 'Shape'),
              Tab(height: 36, text: 'Limits'),
              Tab(height: 36, text: 'Log'),
            ],
          ),
          Expanded(
            child: TabBarView(
              children: [
                _ToneTab(gen: gen),
                _GateTab(gen: gen),
                _SweepTab(gen: gen),
                _ShapeTab(gen: gen),
                _LimitsTab(gen: gen, player: player),
                _LogTab(gen: gen),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A value row: label, value with unit, tap to type a new value.
class _NumRow extends StatelessWidget {
  final String label;
  final double value;
  final String unit;

  /// Display = value × [scale] (e.g. 1e3 for seconds shown in ms).
  final double scale;
  final int decimals;
  final ValueChanged<double> onChanged;
  final bool enabled;
  const _NumRow({
    super.key,
    required this.label,
    required this.value,
    required this.unit,
    required this.onChanged,
    this.scale = 1,
    this.decimals = 1,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      dense: true,
      enabled: enabled,
      contentPadding: EdgeInsets.zero,
      visualDensity: VisualDensity.compact,
      title: Text(label),
      trailing: Text(
        '${(value * scale).toStringAsFixed(decimals)} $unit',
        style: const TextStyle(fontSize: 15, fontFeatures: tabular),
      ),
      onTap: () async {
        final v = await _askNumber(context, '$label ($unit)', value * scale);
        if (v != null) onChanged(v / scale);
      },
    );
  }
}

class _Switch extends StatelessWidget {
  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;
  final String? subtitle;
  const _Switch({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.subtitle,
  });

  @override
  Widget build(BuildContext context) => SwitchListTile(
    dense: true,
    contentPadding: EdgeInsets.zero,
    visualDensity: VisualDensity.compact,
    title: Text(label),
    subtitle: subtitle == null ? null : Text(subtitle!),
    value: value,
    onChanged: onChanged,
  );
}

ListView _list(List<Widget> children) =>
    ListView(padding: const EdgeInsets.only(bottom: 12), children: children);

class _ToneTab extends StatelessWidget {
  final GeneratorController gen;
  const _ToneTab({required this.gen});

  @override
  Widget build(BuildContext context) {
    final s = gen.settings;
    final wave = s.mode == GenMode.waveform;
    return _list([
      if (wave) ...[
        Wrap(
          spacing: 6,
          children: [
            for (final w in [
              TestWaveform.sine,
              TestWaveform.square,
              TestWaveform.triangle,
              TestWaveform.saw,
            ])
              ChoiceChip(
                key: Key('wave_${w.name}'),
                label: Text(w.name),
                selected: s.waveform == w,
                onSelected: (_) => gen.update(s.copyWith(waveform: w)),
              ),
          ],
        ),
        if (s.waveform == TestWaveform.square)
          _NumRow(
            label: 'Square high part',
            value: s.squareWidth,
            unit: '%',
            scale: 100,
            decimals: 0,
            onChanged: (v) => gen.update(s.copyWith(squareWidth: v)),
          ),
        const Text(
          'Waveform mode is one voice: one cycle per accepted event, a '
          'dropped cycle is silence.',
          style: TextStyle(fontSize: 12, color: Tokens.legendDim),
        ),
      ],
      if (!wave) ...[
        _Switch(
          key: const Key('tone2'),
          label: 'Second tone',
          subtitle: 'Merged into the same pulse stream, never mixed',
          value: s.tone2On,
          onChanged: (v) => gen.update(s.copyWith(tone2On: v)),
        ),
        _NumRow(
          label: 'Second tone frequency',
          value: s.tone2Frequency,
          unit: 'Hz',
          enabled: s.tone2On,
          onChanged: (v) => gen.update(s.copyWith(tone2Frequency: v)),
        ),
      ],
      _NumRow(
        key: const Key('fmDepth'),
        label: 'Vibrato depth (0 = off)',
        value: s.fmDepth,
        unit: 'semitones',
        onChanged: (v) => gen.update(s.copyWith(fmDepth: v)),
      ),
      _NumRow(
        label: 'Vibrato rate',
        value: s.fmRate,
        unit: 'Hz',
        enabled: s.fmDepth > 0,
        onChanged: (v) => gen.update(s.copyWith(fmRate: v)),
      ),
      _NumRow(
        key: const Key('shots'),
        label: 'Pulses per Shot',
        value: s.shots.toDouble(),
        unit: '',
        decimals: 0,
        onChanged: (v) => gen.update(s.copyWith(shots: v.round())),
      ),
    ]);
  }
}

class _GateTab extends StatelessWidget {
  final GeneratorController gen;
  const _GateTab({required this.gen});

  @override
  Widget build(BuildContext context) {
    final s = gen.settings;
    return _list([
      const SizedBox(height: 6),
      SegmentedButton<GateMode>(
        key: const Key('gateMode'),
        showSelectedIcon: false,
        segments: const [
          ButtonSegment(value: GateMode.off, label: Text('Off')),
          ButtonSegment(value: GateMode.time, label: Text('On / off')),
          ButtonSegment(value: GateMode.count, label: Text('N pulses')),
        ],
        selected: {s.gate},
        onSelectionChanged: (g) => gen.update(s.copyWith(gate: g.single)),
      ),
      if (s.gate == GateMode.time)
        _NumRow(
          label: 'On',
          value: s.gateOn,
          unit: 'ms',
          scale: 1e3,
          onChanged: (v) => gen.update(s.copyWith(gateOn: v)),
        ),
      if (s.gate == GateMode.count)
        _NumRow(
          label: 'Pulses per burst',
          value: s.gateCount.toDouble(),
          unit: '',
          decimals: 0,
          onChanged: (v) => gen.update(s.copyWith(gateCount: v.round())),
        ),
      if (s.gate != GateMode.off)
        _NumRow(
          label: s.gate == GateMode.time ? 'Off' : 'Pause after the burst',
          value: s.gateOff,
          unit: 'ms',
          scale: 1e3,
          onChanged: (v) => gen.update(s.copyWith(gateOff: v)),
        ),
      const Padding(
        padding: EdgeInsets.only(top: 6),
        child: Text(
          'Each burst starts with a pulse. Like an interrupter\'s burst mode: '
          'long sparks at a lower average duty.',
          style: TextStyle(fontSize: 12, color: Tokens.legendDim),
        ),
      ),
    ]);
  }
}

class _SweepTab extends StatelessWidget {
  final GeneratorController gen;
  const _SweepTab({required this.gen});

  @override
  Widget build(BuildContext context) {
    final s = gen.settings;
    return _list([
      _Switch(
        key: const Key('sweepOn'),
        label: 'Sweep',
        subtitle: 'From the frequency above to the end frequency',
        value: s.sweepOn,
        onChanged: (v) => gen.update(s.copyWith(sweepOn: v)),
      ),
      _NumRow(
        label: 'End frequency',
        value: s.sweepTo,
        unit: 'Hz',
        enabled: s.sweepOn,
        onChanged: (v) => gen.update(s.copyWith(sweepTo: v)),
      ),
      _NumRow(
        label: 'Sweep time',
        value: s.sweepTime,
        unit: 's',
        enabled: s.sweepOn,
        onChanged: (v) => gen.update(s.copyWith(sweepTime: v)),
      ),
      _Switch(
        label: 'Logarithmic (equal time per octave)',
        value: s.sweepLog,
        onChanged: (v) => gen.update(s.copyWith(sweepLog: v)),
      ),
      _Switch(
        label: 'Repeat',
        value: s.sweepLoop,
        onChanged: (v) => gen.update(s.copyWith(sweepLoop: v)),
      ),
    ]);
  }
}

class _ShapeTab extends StatelessWidget {
  final GeneratorController gen;
  const _ShapeTab({required this.gen});

  @override
  Widget build(BuildContext context) {
    final s = gen.settings;
    final shape = s.shape;
    final pulse = s.mode == GenMode.pulses;
    return _list([
      if (pulse)
        SizedBox(
          height: 70,
          child: Container(
            decoration: BoxDecoration(
              color: Tokens.display,
              borderRadius: BorderRadius.circular(Tokens.displayRadius),
            ),
            child: CustomPaint(
              key: const Key('shapePreview'),
              painter: _ShapePainter(shape),
            ),
          ),
        ),
      if (pulse)
        Text(
          'W ${(shape.width * 1e6).round()} µs · H ${(shape.hold * 1e6).round()} µs'
          ' · R ${(shape.ramp * 1e6).round()} µs · P ${(shape.length * 1e6).round()} µs',
          style: const TextStyle(fontSize: 12, fontFeatures: tabular),
        ),
      _NumRow(
        label: 'Amplitude',
        value: s.amplitude,
        unit: '%',
        scale: 100,
        decimals: 0,
        onChanged: (v) => gen.update(s.copyWith(amplitude: v)),
      ),
      if (!pulse)
        const Padding(
          key: Key('shapeWaveNote'),
          padding: EdgeInsets.only(top: 4),
          child: Text(
            'Waveform mode sends whole cycles, so only the level applies '
            'here. Pulse width, lobe, negative lobe off and pass-through are '
            'pulse settings: switch to Pulses at the top. The square wave\'s '
            'high part is in the Tone tab.',
            style: TextStyle(fontSize: 12, color: Tokens.legendDim),
          ),
        ),
      if (pulse) ...[
        _NumRow(
          label: 'Width W',
          value: s.width,
          unit: 'µs',
          scale: 1e6,
          decimals: 0,
          enabled: !s.passThroughActive,
          onChanged: (v) => gen.update(s.copyWith(width: v)),
        ),
        _NumRow(
          label: 'Lobe ratio k',
          value: s.lobeRatio,
          unit: '',
          decimals: 2,
          enabled: !s.lobeOff,
          onChanged: (v) => gen.update(s.copyWith(lobeRatio: v)),
        ),
        _NumRow(
          label: 'Lobe ramp R',
          value: s.ramp,
          unit: 'µs',
          scale: 1e6,
          decimals: 0,
          enabled: !s.lobeOff,
          onChanged: (v) => gen.update(s.copyWith(ramp: v)),
        ),
        _Switch(
          key: const Key('lobeOff'),
          label: 'Negative lobe off',
          subtitle: 'Not DC-free: the AC-coupled input drifts',
          value: s.lobeOff,
          onChanged: (v) => gen.update(s.copyWith(lobeOff: v)),
        ),
        const Divider(),
        _Switch(
          key: const Key('passThrough'),
          label: 'Pass-through interrupter',
          subtitle: 'Pulse width = coil on-time (needs on-time in Limits)',
          value: s.passThrough,
          onChanged: (v) => gen.update(s.copyWith(passThrough: v)),
        ),
        _NumRow(
          label: 'Width (of the on-time)',
          value: s.passWidth,
          unit: '%',
          scale: 100,
          decimals: 0,
          enabled: s.passThrough,
          onChanged: (v) => gen.update(s.copyWith(passWidth: v)),
        ),
        CheckboxListTile(
          key: const Key('polarityChecked'),
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: const Text('Polarity checked on the scope'),
          subtitle: const Text(
            'The coil input sees positive pulses. With the wrong polarity the '
            'on-time would be the lobe, not W.',
          ),
          value: s.polarityChecked,
          onChanged: (v) => gen.update(s.copyWith(polarityChecked: v ?? false)),
        ),
      ],
    ]);
  }
}

class _ShapePainter extends CustomPainter {
  final PulseShape shape;
  _ShapePainter(this.shape);

  @override
  void paint(Canvas canvas, Size size) {
    // 1 MHz preview of one pulse over its length + 20 %.
    const rate = 1000000;
    final r = PulseRenderer(shape, rate);
    final (_, values) = r.pulseSamples(0);
    final n = (values.length * 1.2).ceil();
    final mid = size.height * 0.55;
    final scale = size.height * 0.45;
    final p = Paint()
      ..color = Tokens.traceYellow
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;
    final path = Path()..moveTo(0, mid);
    for (var i = 0; i < n; i++) {
      final v = i < values.length ? values[i] : 0.0;
      path.lineTo(size.width * i / n, mid - v * scale);
    }
    canvas.drawLine(
      Offset(0, mid),
      Offset(size.width, mid),
      Paint()..color = Tokens.graticule,
    );
    canvas.drawPath(path, p);
  }

  @override
  bool shouldRepaint(_ShapePainter old) => old.shape != shape;
}

class _LimitsTab extends StatelessWidget {
  final GeneratorController gen;
  final PlayerController player;
  const _LimitsTab({required this.gen, required this.player});

  @override
  Widget build(BuildContext context) {
    final s = gen.settings;
    final l = s.safety;
    final e = gen.effectiveSafety;
    SafetySettings with_({
      double? maxBps,
      double? allowance,
      double? minGap,
      double? maxDuty,
    }) => l.copyWith(
      maxBps: maxBps,
      allowance: allowance,
      minGap: minGap,
      maxDuty: maxDuty,
    );
    return _list([
      Row(
        children: [
          const Expanded(
            child: Text(
              'Hard ranges as in the profile editor.',
              style: TextStyle(fontSize: 12, color: Tokens.legendDim),
            ),
          ),
          PopupMenuButton<int>(
            key: const Key('copyProfile'),
            tooltip: 'Copy limits and shape from a profile',
            onSelected: (i) => gen.copyFromProfile(player.profiles[i]),
            itemBuilder: (_) => [
              for (var i = 0; i < player.profiles.length; i++)
                PopupMenuItem(value: i, child: Text(player.profiles[i].name)),
            ],
            child: const Padding(
              padding: EdgeInsets.all(8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'From profile',
                    style: TextStyle(color: Tokens.traceCyan),
                  ),
                  Icon(Icons.arrow_drop_down, color: Tokens.traceCyan),
                ],
              ),
            ),
          ),
        ],
      ),
      _NumRow(
        key: const Key('limMaxBps'),
        label: 'Max BPS',
        value: l.maxBps,
        unit: 'BPS',
        decimals: 0,
        onChanged: (v) => gen.update(s.copyWith(safety: with_(maxBps: v))),
      ),
      _NumRow(
        label: 'Burst allowance',
        value: l.allowance,
        unit: 'ms',
        scale: 1e3,
        onChanged: (v) => gen.update(s.copyWith(safety: with_(allowance: v))),
      ),
      _NumRow(
        label: 'Minimum gap',
        value: l.minGap,
        unit: 'ms',
        scale: 1e3,
        decimals: 2,
        onChanged: (v) => gen.update(s.copyWith(safety: with_(minGap: v))),
      ),
      ListTile(
        key: const Key('limOnTime'),
        dense: true,
        contentPadding: EdgeInsets.zero,
        visualDensity: VisualDensity.compact,
        title: const Text('On-time (0 = not set)'),
        trailing: Text(
          l.onTime == null ? 'not set' : '${(l.onTime! * 1e6).round()} µs',
          style: const TextStyle(fontSize: 15, fontFeatures: tabular),
        ),
        onTap: () async {
          final v = await _askNumber(
            context,
            'On-time (µs), 0 = not set',
            (l.onTime ?? 0) * 1e6,
          );
          if (v == null) return;
          if (v <= 0) {
            gen.update(s.withoutOnTime());
          } else {
            gen.update(s.copyWith(safety: l.copyWith(onTime: v / 1e6)));
          }
        },
      ),
      _NumRow(
        label: 'Max duty',
        value: l.maxDuty,
        unit: '%',
        scale: 100,
        enabled: l.onTime != null,
        onChanged: (v) => gen.update(s.copyWith(safety: with_(maxDuty: v))),
      ),
      Text(
        'In use: ${e.effectiveMaxBps.round()} BPS average, gap '
        '${(e.minGap * 1e3).toStringAsFixed(2)} ms (peak '
        '${e.peakRate.round()}/s), bucket ${e.bucketSize.toStringAsFixed(1)} '
        'pulses.',
        key: const Key('limitsInUse'),
        style: const TextStyle(fontSize: 12, fontFeatures: tabular),
      ),
    ]);
  }
}

class _LogTab extends StatelessWidget {
  final GeneratorController gen;
  const _LogTab({required this.gen});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 6, bottom: 6),
    child: ListenableBuilder(
      listenable: gen.display,
      builder: (_, _) => EventLogView(entries: gen.eventLog(), height: null),
    ),
  );
}

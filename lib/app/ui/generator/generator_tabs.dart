// The Generator's settings tabs: Tone, Gate, Sweep, Shape, Limits, Log.
part of 'generator_page.dart';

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

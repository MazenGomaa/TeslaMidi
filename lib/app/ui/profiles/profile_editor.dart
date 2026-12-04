/// Profile editor (docs/design.md §4): Music, Safety and Advanced (on-time,
/// Max duty, pulse shape).
/// Each safety field shows its hard range; errors sit under their field and
/// block Save.
library;

import 'package:flutter/material.dart';

import '../../../core/profile/profile.dart';
import '../../../core/profile/profile_json.dart';
import '../../../core/render/pulse_shape.dart';
import '../../../core/safety/safety_settings.dart';
import '../../../core/synth/music_settings.dart';
import '../format.dart';
import '../theme.dart';

class ProfileEditor extends StatefulWidget {
  final Profile initial;

  /// Saves; returns an error text to show, or null when saved.
  final Future<String?> Function(Profile edited) onSave;

  const ProfileEditor({super.key, required this.initial, required this.onSave});

  @override
  State<ProfileEditor> createState() => _ProfileEditorState();
}

class _ProfileEditorState extends State<ProfileEditor> {
  late final Profile p = widget.initial;
  late final name = TextEditingController(text: p.name);
  late final note = TextEditingController(text: p.note);
  late int voices = p.music.polyphony;
  late VoicePriority priority = p.music.priority;
  late final minHz = _num(p.music.minFrequency);
  late final maxHz = _num(p.music.maxFrequency);
  late final maxBps = _num(p.safety.maxBps);
  late final allowance = _num(p.safety.allowance * 1e3);
  late final minGap = _num(p.safety.minGap * 1e3);
  late final maxDuty = _num(p.safety.maxDuty * 100);
  late final onTime = TextEditingController(
    text: p.safety.onTime == null ? '' : _fmt(p.safety.onTime! * 1e6),
  );
  late final width = _num(p.shape.width * 1e6);
  late final lobe = _num(p.shape.lobeRatio);
  late final ramp = _num(p.shape.requestedRamp * 1e6);

  List<TextEditingController> get _controllers => [
    name,
    note,
    minHz,
    maxHz,
    maxBps,
    allowance,
    minGap,
    maxDuty,
    onTime,
    width,
    lobe,
    ramp,
  ];

  @override
  void dispose() {
    for (final c in _controllers) {
      c.dispose();
    }
    super.dispose();
  }

  List<ProfileError> errors = const [];
  String? saveError;
  bool saving = false;

  static TextEditingController _num(double v) =>
      TextEditingController(text: _fmt(v));
  static String _fmt(double v) => plainNumber(v);

  double? _d(TextEditingController c) =>
      double.tryParse(c.text.trim().replaceAll(',', '.'));

  /// The profile as typed; null fields keep their old value (the field
  /// shows "Enter a number").
  Profile _build() {
    final ot = onTime.text.trim().isEmpty ? null : _d(onTime);
    return p.copyWith(
      name: name.text.trim(),
      note: note.text.trim(),
      music: p.music.copyWith(
        polyphony: voices,
        priority: priority,
        minFrequency: _d(minHz) ?? p.music.minFrequency,
        maxFrequency: _d(maxHz) ?? p.music.maxFrequency,
      ),
      safety: SafetySettings(
        maxBps: _d(maxBps) ?? p.safety.maxBps,
        allowance: (_d(allowance) ?? p.safety.allowance * 1e3) / 1e3,
        minGap: (_d(minGap) ?? p.safety.minGap * 1e3) / 1e3,
        maxDuty: (_d(maxDuty) ?? p.safety.maxDuty * 100) / 100,
        onTime: ot == null ? null : ot / 1e6,
      ),
      shape: PulseShape(
        amplitude: p.shape.amplitude,
        width: (_d(width) ?? p.shape.width * 1e6) / 1e6,
        lobeRatio: _d(lobe) ?? p.shape.lobeRatio,
        ramp: (_d(ramp) ?? p.shape.requestedRamp * 1e6) / 1e6,
      ),
    );
  }

  List<ProfileError> _validate() {
    final out = [...validateProfile(_build())];
    void needNumber(TextEditingController c, String field) {
      if (_d(c) == null) out.add(ProfileError(field, 'Enter a number.'));
    }

    needNumber(minHz, 'range');
    needNumber(maxHz, 'range');
    needNumber(maxBps, 'maxBps');
    needNumber(allowance, 'allowance');
    needNumber(minGap, 'minGap');
    needNumber(maxDuty, 'maxDuty');
    // The pulse shape is clamped silently by PulseShape: say so here.
    void inRange(
      TextEditingController c,
      String field,
      String label,
      double lo,
      double hi,
      double scale,
      String unit,
    ) {
      final v = _d(c);
      if (v == null) {
        out.add(ProfileError(field, 'Enter a number.'));
      } else if (v < lo * scale - 1e-9 || v > hi * scale + 1e-9) {
        out.add(
          ProfileError(
            field,
            '$label must be ${_fmt(lo * scale)}–${_fmt(hi * scale)}$unit.',
          ),
        );
      }
    }

    inRange(
      width,
      'width',
      'Pulse width',
      PulseShape.minWidth,
      PulseShape.maxWidth,
      1e6,
      ' µs',
    );
    inRange(
      lobe,
      'lobe',
      'Lobe ratio',
      PulseShape.minLobeRatio,
      PulseShape.maxLobeRatio,
      1,
      '',
    );
    inRange(
      ramp,
      'ramp',
      'Ramp',
      PulseShape.minRamp,
      PulseShape.maxRamp,
      1e6,
      ' µs',
    );
    final mn = _d(minHz);
    if (mn != null && mn <= 0) {
      out.add(
        const ProfileError('range', 'The lowest note must be above 0 Hz.'),
      );
    }
    // "Highest above lowest" comes from validateProfile.
    if (onTime.text.trim().isNotEmpty) {
      final ot = _d(onTime);
      // The range itself comes from validateProfile.
      if (ot == null || ot <= 0) {
        out.add(const ProfileError('onTime', 'Enter a number above 0.'));
      }
    }
    return out;
  }

  String? _err(String field) {
    final m = errors.where((e) => e.field == field).map((e) => e.message);
    return m.isEmpty ? null : m.join(' ');
  }

  Future<void> _save() async {
    setState(() {
      errors = _validate();
      saveError = null;
    });
    if (errors.isNotEmpty) return;
    setState(() => saving = true);
    final e = await widget.onSave(_build());
    if (!mounted) return;
    setState(() {
      saving = false;
      saveError = e;
    });
    if (e == null) Navigator.of(context).pop();
  }

  Widget _field(
    TextEditingController c,
    String label, {
    String? range,
    String? unit,
    String? field,
    Key? key,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        key: key,
        controller: c,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(
          labelText: label,
          suffixText: unit,
          helperText: range,
          errorText: field == null ? null : _err(field),
          errorMaxLines: 3,
        ),
        onChanged: (_) => setState(() {}),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final built = _build();
    final thinning = built.thinningNote;
    final bps = _d(maxBps) ?? 0;
    return Scaffold(
      appBar: AppBar(title: const Text('Edit profile')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          TextField(
            key: const Key('profileName'),
            controller: name,
            decoration: InputDecoration(
              labelText: 'Name',
              errorText: _err('name'),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: note,
            decoration: const InputDecoration(labelText: 'Note (optional)'),
          ),
          const SizedBox(height: 20),
          Text('Music', style: textTheme.titleMedium),
          const SizedBox(height: 8),
          // Label above the buttons: beside them it wrapped to "Voice / s"
          // on a 1080 px phone (test phone, device test 2026-12-04).
          const Text('Voices'),
          const SizedBox(height: 6),
          SizedBox(
            width: double.infinity,
            child: SegmentedButton<int>(
              key: const Key('voices'),
              segments: [
                // 1–4 or All; an imported 5–15 shows as its own choice.
                for (final v in {1, 2, 3, 4, voices, MusicSettings.allVoices})
                  ButtonSegment(
                    value: v,
                    label: Text(v == MusicSettings.allVoices ? 'All' : '$v'),
                  ),
              ],
              selected: {voices},
              onSelectionChanged: (v) => setState(() => voices = v.single),
            ),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<VoicePriority>(
            initialValue: priority,
            // A long choice ("Arpeggio (cycle through them)") fits the field
            // instead of overflowing it on a narrow phone or large font.
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'When more notes than voices',
            ),
            items: const [
              DropdownMenuItem(
                value: VoicePriority.highest,
                child: Text('Highest notes'),
              ),
              DropdownMenuItem(
                value: VoicePriority.lowest,
                child: Text('Lowest notes'),
              ),
              DropdownMenuItem(
                value: VoicePriority.newest,
                child: Text('Newest notes'),
              ),
              DropdownMenuItem(
                value: VoicePriority.outer,
                child: Text('Top and bottom'),
              ),
              DropdownMenuItem(
                value: VoicePriority.arpeggio,
                child: Text('Arpeggio (cycle through them)'),
              ),
            ],
            onChanged: (v) => setState(() => priority = v ?? priority),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _field(minHz, 'Lowest note', unit: 'Hz', field: 'range'),
              ),
              const SizedBox(width: 8),
              Expanded(child: _field(maxHz, 'Highest note', unit: 'Hz')),
            ],
          ),
          const SizedBox(height: 20),
          Text('Safety', style: textTheme.titleMedium),
          const SizedBox(height: 8),
          _field(
            maxBps,
            'Max BPS',
            key: const Key('maxBps'),
            unit: 'BPS',
            range: _allowed(
              SafetySettings.minMaxBps,
              SafetySettings.maxMaxBps,
              1,
              '',
            ),
            field: 'maxBps',
          ),
          if (bps > highBpsNotice)
            const Padding(
              padding: EdgeInsets.only(bottom: 12),
              child: Text(
                'Above 800 BPS: duty = BPS × on-time. Make sure your coil '
                'and its on-time setting can take it.',
                style: TextStyle(color: Tokens.hazard),
              ),
            ),
          _field(
            allowance,
            'Burst allowance',
            unit: 'ms',
            range: _allowed(
              SafetySettings.minAllowance,
              SafetySettings.maxAllowance,
              1e3,
              ' ms',
            ),
            field: 'allowance',
          ),
          _field(
            minGap,
            'Minimum gap',
            key: const Key('minGap'),
            unit: 'ms',
            range:
                '${_allowed(SafetySettings.minMinGap, SafetySettings.maxMinGap, 1e3, ' ms')}, and at least '
                '${_fmt((built.shape.length + SafetySettings.settleMargin) * 1e3)} '
                'ms for this pulse',
            field: 'minGap',
          ),
          if (thinning != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(thinning, style: textTheme.bodySmall),
            ),
          // Collapsed unless this profile already uses these settings.
          ExpansionTile(
            key: const Key('advanced'),
            tilePadding: EdgeInsets.zero,
            childrenPadding: EdgeInsets.zero,
            initiallyExpanded:
                p.safety.onTime != null || !_defaultShape(p.shape),
            title: Text('Advanced', style: textTheme.titleMedium),
            subtitle: Text(
              'On-time, Max duty, pulse shape',
              style: textTheme.bodySmall,
            ),
            children: [
              _field(
                onTime,
                'On-time (empty = not set)',
                unit: 'µs',
                range:
                    '${_allowed(SafetySettings.minOnTime, SafetySettings.maxOnTime, 1e6, ' µs')}; turns on the Max duty rule',
                field: 'onTime',
              ),
              _field(
                maxDuty,
                'Max duty',
                unit: '%',
                range: _allowed(
                  SafetySettings.minMaxDuty,
                  SafetySettings.maxMaxDuty,
                  100,
                  ' %',
                ),
                field: 'maxDuty',
              ),
              _field(
                width,
                'Pulse width W',
                unit: 'µs',
                range: _allowed(
                  PulseShape.minWidth,
                  PulseShape.maxWidth,
                  1e6,
                  ' µs',
                ),
                field: 'width',
              ),
              _field(
                lobe,
                'Lobe ratio k',
                range: _allowed(
                  PulseShape.minLobeRatio,
                  PulseShape.maxLobeRatio,
                  1,
                  '',
                ),
                field: 'lobe',
              ),
              _field(
                ramp,
                'Ramp R',
                unit: 'µs',
                range: _allowed(
                  PulseShape.minRamp,
                  PulseShape.maxRamp,
                  1e6,
                  ' µs',
                ),
                field: 'ramp',
              ),
            ],
          ),
          if (saveError != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                saveError!,
                style: const TextStyle(color: Tokens.stopRed),
              ),
            ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Cancel'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton(
                  key: const Key('saveProfile'),
                  style: FilledButton.styleFrom(
                    backgroundColor: Tokens.legend,
                    foregroundColor: Tokens.panel,
                  ),
                  onPressed: saving ? null : _save,
                  child: const Text('Save profile'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// "Allowed 5–100 ms", from the hard-range constants.
String _allowed(double lo, double hi, double scale, String unit) =>
    'Allowed ${plainNumber(lo * scale)}–${plainNumber(hi * scale)}$unit';

bool _defaultShape(PulseShape s) =>
    s.width == PulseShape.defaultWidth &&
    s.lobeRatio == PulseShape.defaultLobeRatio &&
    s.requestedRamp == PulseShape.defaultRamp;

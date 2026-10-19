/// Profile JSON (music-and-profiles.md §3): schema-versioned, validated and
/// clamped on import, with every clamp reported.
///
/// A profile holds the coil-related settings: voices, priority, note range,
/// pitch bend, velocity mode, safety limits and pulse shape. Song-related
/// settings (transpose, tempo, mutes/solos, loop) are per song, not here.
library;

import 'dart:convert';

import '../render/pulse_shape.dart';
import '../safety/safety_settings.dart';
import '../synth/music_settings.dart';
import 'profile.dart';

const int profileSchemaVersion = 1;

/// Sane bounds for the note range (not a safety limit; the BPS limits are).
const double minNoteFrequency = 20;
const double maxNoteFrequency = 5000;

class ProfileImport {
  final Profile profile;

  /// One user-readable line per value that was changed to fit.
  final List<String> notes;
  const ProfileImport(this.profile, this.notes);
}

class ProfileFormatException implements Exception {
  final String message;
  const ProfileFormatException(this.message);
  @override
  String toString() => message;
}

Map<String, Object?> profileToJson(Profile p) => {
  'schema': profileSchemaVersion,
  'name': p.name,
  'note': p.note,
  'music': {
    'voices': p.music.polyphony == MusicSettings.allVoices
        ? 'all'
        : p.music.polyphony,
    'priority': p.music.priority.name,
    'minHz': p.music.minFrequency,
    'maxHz': p.music.maxFrequency,
    'pitchBend': p.music.pitchBend,
    'velocity': p.music.velocity.name,
  },
  'safety': {
    'maxBps': p.safety.maxBps,
    'allowanceMs': p.safety.allowance * 1e3,
    'minGapMs': p.safety.minGap * 1e3,
    'maxDutyPercent': p.safety.maxDuty * 100,
    if (p.safety.onTime != null) 'onTimeUs': p.safety.onTime! * 1e6,
  },
  'pulse': {
    'amplitude': p.shape.amplitude,
    'widthUs': p.shape.width * 1e6,
    'lobeRatio': p.shape.lobeRatio,
    'rampUs': p.shape.requestedRamp * 1e6,
  },
};

String encodeProfile(Profile p) =>
    const JsonEncoder.withIndent('  ').convert(profileToJson(p));

/// Parses, validates and clamps. Throws [ProfileFormatException] when the
/// text is not a profile at all. Imported profiles are never built-in.
ProfileImport decodeProfile(String text) {
  final Object? root;
  try {
    root = jsonDecode(text);
  } on FormatException {
    throw const ProfileFormatException('This file is not valid JSON.');
  }
  if (root is! Map<String, Object?>) {
    throw const ProfileFormatException(
      'This file is not a Tesla MIDI profile.',
    );
  }
  return profileFromJson(root);
}

ProfileImport profileFromJson(Map<String, Object?> j) {
  final schema = j['schema'];
  if (schema is! int) {
    throw const ProfileFormatException(
      'This file is not a Tesla MIDI profile.',
    );
  }
  if (schema > profileSchemaVersion) {
    throw ProfileFormatException(
      'This profile was made by a newer version of Tesla MIDI '
      '(format $schema). Update the app to import it.',
    );
  }
  final notes = <String>[];
  final name = (j['name'] is String && (j['name']! as String).trim().isNotEmpty)
      ? (j['name']! as String).trim()
      : 'Imported profile';
  final music = _map(j['music']);
  final safety = _map(j['safety']);
  final pulse = _map(j['pulse']);

  double num_(Map<String, Object?> m, String key, double fallback) {
    final v = m[key];
    if (v is num && v.isFinite) return v.toDouble();
    if (v != null) notes.add('$key was not a number; used $fallback.');
    return fallback;
  }

  double clamp(String label, double v, double lo, double hi, String unit) {
    final c = v < lo ? lo : (v > hi ? hi : v);
    if (c != v) {
      notes.add('$label $v $unit is outside $lo–$hi $unit; set to $c $unit.');
    }
    return c;
  }

  T enumOf<T extends Enum>(List<T> values, Object? v, T fallback, String key) {
    for (final e in values) {
      if (e.name == v) return e;
    }
    if (v != null) notes.add('$key "$v" is unknown; used ${fallback.name}.');
    return fallback;
  }

  var minHz = clamp(
    'Lowest note',
    num_(music, 'minHz', 60),
    minNoteFrequency,
    maxNoteFrequency,
    'Hz',
  );
  var maxHz = clamp(
    'Highest note',
    num_(music, 'maxHz', 400),
    minNoteFrequency,
    maxNoteFrequency,
    'Hz',
  );
  if (maxHz < minHz) {
    notes.add('Highest note was below the lowest; swapped them.');
    (minHz, maxHz) = (maxHz, minHz);
  }
  final voices = clamp(
    'Voices',
    music['voices'] == 'all'
        ? MusicSettings.allVoices.toDouble()
        : num_(music, 'voices', 1).roundToDouble(),
    MusicSettings.minPolyphony.toDouble(),
    MusicSettings.maxPolyphony.toDouble(),
    '',
  ).toInt();

  final m = MusicSettings(
    polyphony: voices,
    priority: enumOf(
      VoicePriority.values,
      music['priority'],
      VoicePriority.highest,
      'priority',
    ),
    minFrequency: minHz,
    maxFrequency: maxHz,
    // "outOfRange" (fold / drop / keep) in older files is ignored: no
    // single note is moved or dropped any more.
    pitchBend: music['pitchBend'] is bool ? music['pitchBend']! as bool : true,
    velocity: enumOf(
      VelocityMode.values,
      music['velocity'],
      VelocityMode.ignore,
      'velocity',
    ),
  );

  final onTimeUs = safety['onTimeUs'];
  final clamped = SafetySettings.clamped(
    maxBps: num_(safety, 'maxBps', SafetySettings.defaultMaxBps),
    allowance:
        num_(safety, 'allowanceMs', SafetySettings.defaultAllowance * 1e3) /
        1e3,
    minGap: num_(safety, 'minGapMs', SafetySettings.defaultMinGap * 1e3) / 1e3,
    maxDuty:
        num_(safety, 'maxDutyPercent', SafetySettings.defaultMaxDuty * 100) /
        100,
    onTime: onTimeUs is num && onTimeUs > 0 ? onTimeUs / 1e6 : null,
  );
  notes.addAll(clamped.notes);

  final reqW = num_(pulse, 'widthUs', PulseShape.defaultWidth * 1e6) / 1e6;
  final reqA = num_(pulse, 'amplitude', PulseShape.defaultAmplitude);
  final reqK = num_(pulse, 'lobeRatio', PulseShape.defaultLobeRatio);
  final reqR = num_(pulse, 'rampUs', PulseShape.defaultRamp * 1e6) / 1e6;
  final shape = PulseShape(
    amplitude: reqA,
    width: reqW,
    lobeRatio: reqK,
    ramp: reqR,
  );
  if (shape.amplitude != reqA) {
    notes.add(
      'Output level $reqA is outside 0.05–1; set to ${shape.amplitude}.',
    );
  }
  if (shape.width != reqW) {
    notes.add(
      'Pulse width ${reqW * 1e6} µs is outside 100–1000 µs; '
      'set to ${shape.width * 1e6} µs.',
    );
  }
  if (shape.lobeRatio != reqK) {
    notes.add('Lobe ratio $reqK is outside 0.3–1; set to ${shape.lobeRatio}.');
  }

  final p = Profile(
    name: name,
    note: j['note'] is String ? j['note']! as String : '',
    music: m,
    safety: clamped.settings,
    shape: shape,
  );
  // Backstop: the gap must fit the pulse (safety-engine.md §2).
  final gap = p.effectiveSafety();
  final fixed = Profile(
    name: p.name,
    note: p.note,
    music: p.music,
    safety: gap.settings,
    shape: p.shape,
  );
  for (final n in gap.notes) {
    if (!notes.contains(n)) notes.add(n);
  }
  return ProfileImport(fixed, notes);
}

Map<String, Object?> _map(Object? v) =>
    v is Map<String, Object?> ? v : const <String, Object?>{};

/// Editor validation: errors block saving (music-and-profiles.md §3).
class ProfileError {
  final String field;
  final String message;
  const ProfileError(this.field, this.message);
  @override
  String toString() => '$field: $message';
}

List<ProfileError> validateProfile(Profile p) {
  final errors = <ProfileError>[];
  if (p.name.trim().isEmpty) {
    errors.add(const ProfileError('name', 'Give the profile a name.'));
  }
  final s = p.safety;
  void range(
    String field,
    String label,
    double v,
    double lo,
    double hi,
    double scale,
    String unit,
  ) {
    if (v < lo - 1e-12 || v > hi + 1e-12) {
      errors.add(
        ProfileError(
          field,
          '$label must be ${_n(lo * scale)}–${_n(hi * scale)} $unit.',
        ),
      );
    }
  }

  range(
    'maxBps',
    'Max BPS',
    s.maxBps,
    SafetySettings.minMaxBps,
    SafetySettings.maxMaxBps,
    1,
    'BPS',
  );
  range(
    'allowance',
    'Burst allowance',
    s.allowance,
    SafetySettings.minAllowance,
    SafetySettings.maxAllowance,
    1e3,
    'ms',
  );
  range(
    'minGap',
    'Minimum gap',
    s.minGap,
    SafetySettings.minMinGap,
    SafetySettings.maxMinGap,
    1e3,
    'ms',
  );
  range(
    'maxDuty',
    'Max duty',
    s.maxDuty,
    SafetySettings.minMaxDuty,
    SafetySettings.maxMaxDuty,
    100,
    '%',
  );
  final onTime = s.onTime;
  if (onTime != null) {
    range(
      'onTime',
      'On-time',
      onTime,
      SafetySettings.minOnTime,
      SafetySettings.maxOnTime,
      1e6,
      'µs',
    );
  }
  final needed = p.shape.length + SafetySettings.settleMargin;
  if (s.minGap < needed - 1e-12) {
    errors.add(
      ProfileError(
        'minGap',
        'Minimum gap must be at least ${_n(needed * 1e3)} ms for this pulse.',
      ),
    );
  }
  if (p.music.maxFrequency < p.music.minFrequency) {
    errors.add(
      const ProfileError('range', 'The highest note must be above the lowest.'),
    );
  }
  return errors;
}

/// One-time notice threshold (safety-engine.md §3).
const double highBpsNotice = 800;

String _n(double v) {
  final s = v.toStringAsFixed(3);
  return s.contains('.') ? s.replaceFirst(RegExp(r'\.?0+$'), '') : s;
}

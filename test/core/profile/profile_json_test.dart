import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tesla_midi/core/profile/builtin_profiles.dart';
import 'package:tesla_midi/core/profile/profile.dart';
import 'package:tesla_midi/core/profile/profile_json.dart';
import 'package:tesla_midi/core/render/pulse_shape.dart';
import 'package:tesla_midi/core/safety/safety_settings.dart';
import 'package:tesla_midi/core/synth/music_settings.dart';

Map<String, Object?> json(Profile p) =>
    jsonDecode(encodeProfile(p)) as Map<String, Object?>;

void main() {
  test('round trip keeps every value, for every built-in profile', () {
    for (final p in builtInProfiles) {
      final r = decodeProfile(encodeProfile(p));
      expect(r.notes, isEmpty, reason: p.name);
      final q = r.profile;
      expect(q.name, p.name);
      expect(q.builtIn, isFalse); // imports are never built-in
      expect(q.music.polyphony, p.music.polyphony);
      expect(q.music.priority, p.music.priority);
      expect(q.music.minFrequency, p.music.minFrequency);
      expect(q.music.maxFrequency, p.music.maxFrequency);
      expect(q.safety.maxBps, p.safety.maxBps);
      expect(q.safety.allowance, closeTo(p.safety.allowance, 1e-15));
      expect(q.safety.minGap, closeTo(p.safety.minGap, 1e-15));
      expect(q.safety.maxDuty, closeTo(p.safety.maxDuty, 1e-15));
      expect(
        q.safety.onTime,
        p.safety.onTime == null ? isNull : closeTo(p.safety.onTime!, 1e-15),
      );
      expect(q.shape.amplitude, p.shape.amplitude);
      expect(q.shape.length, closeTo(p.shape.length, 1e-15));
    }
  });

  test('round trip of a pulse whose ramp was lengthened', () {
    final p = Profile(
      name: 'short pulse',
      shape: PulseShape(width: 100e-6, lobeRatio: 1.0, ramp: 300e-6),
      safety: const SafetySettings(minGap: 0.0005),
    );
    final q = decodeProfile(encodeProfile(p)).profile;
    expect(q.shape.ramp, closeTo(p.shape.ramp, 1e-15));
    expect(q.shape.hold, p.shape.hold);
  });

  test('schema version is written and checked', () {
    final j = json(builtInProfiles.first);
    expect(j['schema'], profileSchemaVersion);
    j['schema'] = profileSchemaVersion + 1;
    expect(
      () => profileFromJson(j),
      throwsA(
        isA<ProfileFormatException>().having(
          (e) => e.message,
          'message',
          contains('newer version'),
        ),
      ),
    );
    expect(
      () => decodeProfile('not json'),
      throwsA(isA<ProfileFormatException>()),
    );
    expect(
      () => decodeProfile('[1,2]'),
      throwsA(isA<ProfileFormatException>()),
    );
    expect(
      () => decodeProfile('{"name":"x"}'),
      throwsA(isA<ProfileFormatException>()),
    );
  });

  test('import clamps to hard ranges and reports each change', () {
    final j = json(builtInProfiles.first);
    (j['safety']! as Map)['maxBps'] = 5000;
    (j['safety']! as Map)['minGapMs'] = 0.1;
    (j['safety']! as Map)['allowanceMs'] = 500;
    (j['music']! as Map)['voices'] = 99;
    (j['music']! as Map)['minHz'] = 900;
    (j['music']! as Map)['maxHz'] = 100;
    (j['pulse']! as Map)['amplitude'] = 3;
    final r = profileFromJson(j);
    final s = r.profile.safety;
    expect(s.maxBps, SafetySettings.maxMaxBps);
    expect(s.allowance, SafetySettings.maxAllowance);
    // Clamped to 0.3 ms, then raised to pulse length + settle (0.5 ms).
    expect(s.minGap, closeTo(0.0005, 1e-12));
    expect(r.profile.music.polyphony, 16);
    expect(
      (r.profile.music.minFrequency, r.profile.music.maxFrequency),
      (100, 900),
    );
    expect(r.profile.shape.amplitude, 1.0);
    expect(r.notes.length, greaterThanOrEqualTo(7));
    expect(
      r.notes.join('\n'),
      allOf(
        contains('Max BPS'),
        contains('Minimum gap'),
        contains('Voices'),
        contains('swapped'),
        contains('Output level'),
      ),
    );
    // Whatever was imported passes the editor's validation.
    expect(validateProfile(r.profile), isEmpty);
  });

  test(
    'unknown enum values fall back with a note; missing fields use defaults',
    () {
      final r = profileFromJson({
        'schema': 1,
        'name': '  ',
        'music': {'priority': 'loudest'},
      });
      expect(r.profile.name, 'Imported profile');
      expect(r.profile.music.priority, VoicePriority.highest);
      expect(r.notes.single, contains('loudest'));
      expect(r.profile.safety.maxBps, SafetySettings.defaultMaxBps);
    },
  );

  test('on-time outside 10–300 µs blocks saving and is clamped on import '
      '(Q-S3)', () {
    final p = builtInProfiles.first;
    final bad = p.copyWith(safety: p.safety.copyWith(onTime: 500e-6));
    expect(validateProfile(bad).single.field, 'onTime');
    final j = jsonDecode(encodeProfile(bad)) as Map<String, Object?>;
    final r = decodeProfile(jsonEncode(j));
    expect(r.profile.safety.onTime, closeTo(300e-6, 1e-12));
    expect(r.notes.any((n) => n.contains('On-time')), isTrue);
    expect(validateProfile(r.profile), isEmpty);
  });

  test('arpeggio priority round-trips (M15)', () {
    final p = builtInProfiles.first.copyWith(
      music: builtInProfiles.first.music.copyWith(
        priority: VoicePriority.arpeggio,
      ),
    );
    expect(
      decodeProfile(encodeProfile(p)).profile.music.priority,
      VoicePriority.arpeggio,
    );
  });

  test('editor validation: gap shorter than the pulse blocks saving', () {
    final bad = Profile(
      name: 'x',
      safety: const SafetySettings(minGap: 0.0004),
    );
    final errors = validateProfile(bad);
    expect(errors.map((e) => e.field), ['minGap']);
    expect(errors.single.message, contains('0.5 ms'));
    expect(validateProfile(Profile(name: ' ')).single.field, 'name');
    expect(validateProfile(builtInProfiles.first), isEmpty);
    final tooFast = Profile(
      name: 'x',
      safety: const SafetySettings(maxBps: 2500),
    );
    expect(validateProfile(tooFast).single.field, 'maxBps');
  });
}

/// Built-in profiles, read-only (music-and-profiles.md §2). Starting points,
/// not tested values. All use the safety defaults otherwise.
library;

import '../safety/safety_settings.dart';
import '../synth/music_settings.dart';
import 'profile.dart';

final List<Profile> builtInProfiles = List.unmodifiable([
  Profile(
    name: 'Bring-up',
    note: 'First runs, any coil.',
    builtIn: true,
    music: const MusicSettings(minFrequency: 60, maxFrequency: 400),
    safety: const SafetySettings(maxBps: 400),
  ),
  Profile(
    name: 'Small SSTC',
    builtIn: true,
    music: const MusicSettings(minFrequency: 80, maxFrequency: 1000),
    safety: const SafetySettings(maxBps: 1000),
  ),
  Profile(
    name: 'Small DRSSTC',
    note: 'Thinning expected.',
    builtIn: true,
    music: const MusicSettings(
      polyphony: 2,
      priority: VoicePriority.outer,
      minFrequency: 60,
      maxFrequency: 700,
    ),
    safety: const SafetySettings(maxBps: 700),
  ),
  Profile(
    name: 'Medium DRSSTC',
    note: 'Thinning expected.',
    builtIn: true,
    music: const MusicSettings(
      polyphony: 2,
      priority: VoicePriority.outer,
      minFrequency: 55,
      maxFrequency: 600,
    ),
    safety: const SafetySettings(maxBps: 500),
  ),
  Profile(
    name: 'Chords (careful)',
    note: 'Dense chords get thinned by the limit.',
    builtIn: true,
    music: const MusicSettings(
      polyphony: 3,
      priority: VoicePriority.newest,
      minFrequency: 70,
      maxFrequency: 600,
    ),
    safety: const SafetySettings(maxBps: 800),
  ),
  // The user's coil (values from the user, 2026-10-14; calculated, not yet
  // tested on the coil). On-time 124 µs = interrupter RP1 knob at ½: use
  // with RP1 at ½ or lower. Duty = 400 BPS × 124 µs ≈ 5 %.
  Profile(
    name: 'KB0032 DRSSTC',
    note: 'Use with the RP1 on-time knob at ½ or lower.',
    builtIn: true,
    music: const MusicSettings(minFrequency: 65, maxFrequency: 392),
    safety: const SafetySettings(
      maxBps: 400,
      allowance: 0.020,
      minGap: 0.0005,
      onTime: 124e-6,
      maxDuty: 0.05,
    ),
  ),
  Profile(
    name: 'KB0032 DRSSTC duet',
    note: 'RP1 at ½ or lower. 400 BPS shared by both voices.',
    builtIn: true,
    music: const MusicSettings(
      polyphony: 2,
      priority: VoicePriority.outer,
      minFrequency: 65,
      maxFrequency: 392,
    ),
    safety: const SafetySettings(
      maxBps: 400,
      allowance: 0.020,
      minGap: 0.0005,
      onTime: 124e-6,
      maxDuty: 0.05,
    ),
  ),
  // Same 5 % duty with RP1 fully down (user's scope, 2026-10-15: 37–47 µs
  // at RP1 minimum, 257–258 µs at maximum). On-time 50 µs = 47 µs worst
  // case + up to one feedback half-cycle in the driver. 5 % / 50 µs =
  // 1000 BPS, so one voice reaches B5 (988 Hz) without thinning.
  Profile(
    name: 'KB0032 DRSSTC, RP1 at minimum',
    note:
        'Only with the RP1 on-time knob fully down. At RP1 ½ this profile '
        'would run at ≈ 12 % duty.',
    builtIn: true,
    music: const MusicSettings(minFrequency: 65, maxFrequency: 988),
    safety: const SafetySettings(
      maxBps: 1000,
      allowance: 0.020,
      minGap: 0.0005,
      onTime: 50e-6,
      maxDuty: 0.05,
    ),
  ),
  // Melody and accompaniment together (user, 2026-10-15: one voice sounds
  // like a different song where they share a channel). Same limits as the
  // 1-voice RP1-minimum profile; the 1000 BPS cap is shared, so duty stays
  // 5 %. Pulses closer than the 0.5 ms gap are dropped (≈ 11 % on the
  // user's songs): two pulses that close would make one burst anyway.
  Profile(
    name: 'KB0032 DRSSTC duet, RP1 at minimum',
    note:
        'Only with the RP1 on-time knob fully down. 1000 BPS shared by both '
        'voices.',
    builtIn: true,
    music: const MusicSettings(
      polyphony: 2,
      priority: VoicePriority.outer,
      minFrequency: 65,
      maxFrequency: 988,
    ),
    safety: const SafetySettings(
      maxBps: 1000,
      allowance: 0.020,
      minGap: 0.0005,
      onTime: 50e-6,
      maxDuty: 0.05,
    ),
  ),
  // Every note gets a voice (user 2026-10-18, "All Voices", cap 16). Same
  // limits as the RP1-minimum profiles: the 1000 BPS cap and 5 % duty are
  // shared by all voices, so dense chords are thinned (gap and BPS), never
  // louder or hotter. Priority only matters beyond 16 held notes.
  Profile(
    name: 'All Voices',
    note:
        'Only with the RP1 on-time knob fully down. Every note plays; 1000 '
        'BPS shared by all voices, so dense chords get thinned.',
    builtIn: true,
    music: const MusicSettings(
      polyphony: MusicSettings.allVoices,
      priority: VoicePriority.newest,
      minFrequency: 65,
      maxFrequency: 988,
    ),
    safety: const SafetySettings(
      maxBps: 1000,
      allowance: 0.020,
      minGap: 0.0005,
      onTime: 50e-6,
      maxDuty: 0.05,
    ),
  ),
  Profile(
    name: 'Square test',
    note: 'Troubleshooting.',
    builtIn: true,
    mode: ProfileMode.squareTest,
    music: const MusicSettings(minFrequency: 60, maxFrequency: 400),
    safety: const SafetySettings(maxBps: 400),
  ),
]);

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
  Profile(
    name: 'Square test',
    note: 'Troubleshooting.',
    builtIn: true,
    mode: ProfileMode.squareTest,
    music: const MusicSettings(minFrequency: 60, maxFrequency: 400),
    safety: const SafetySettings(maxBps: 400),
  ),
]);

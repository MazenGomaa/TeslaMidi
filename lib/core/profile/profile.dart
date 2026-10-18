/// Profiles bundle music settings, safety limits and the pulse shape
/// (music-and-profiles.md §2).
library;

import '../render/pulse_shape.dart';
import '../safety/safety_settings.dart';
import '../synth/music_settings.dart';

enum ProfileMode {
  /// Merged pulse train (default, recommended).
  pulseTrain,

  /// Single-voice square test waveform (signal-design.md §5). Milestone M4.
  squareTest,
}

class Profile {
  final String name;
  final String note;
  final bool builtIn;
  final ProfileMode mode;
  final MusicSettings music;
  final SafetySettings safety;
  final PulseShape shape;

  Profile({
    required this.name,
    this.note = '',
    this.builtIn = false,
    this.mode = ProfileMode.pulseTrain,
    this.music = const MusicSettings(),
    this.safety = const SafetySettings(),
    PulseShape? shape,
  }) : shape = shape ?? PulseShape();

  /// A copy; copies are never built-in unless [builtIn] says so.
  Profile copyWith({
    String? name,
    String? note,
    bool builtIn = false,
    ProfileMode? mode,
    MusicSettings? music,
    SafetySettings? safety,
    PulseShape? shape,
  }) => Profile(
    name: name ?? this.name,
    note: note ?? this.note,
    builtIn: builtIn,
    mode: mode ?? this.mode,
    music: music ?? this.music,
    safety: safety ?? this.safety,
    shape: shape ?? this.shape,
  );

  /// Safety settings with hard ranges enforced and the minimum gap raised to
  /// pulse length + settle margin if needed. [notes] reports any change.
  ({SafetySettings settings, List<String> notes}) effectiveSafety() {
    final clamped = SafetySettings.clamped(
      maxBps: safety.maxBps,
      allowance: safety.allowance,
      minGap: safety.minGap,
      maxDuty: safety.maxDuty,
      onTime: safety.onTime,
    );
    final gap = clamped.settings.withGapForPulse(shape.length);
    return (settings: gap.settings, notes: [...clamped.notes, ...gap.notes]);
  }

  /// "1 voice", "2 voices", "All voices".
  String get voicesLabel => switch (music.polyphony) {
    1 => '1 voice',
    MusicSettings.allVoices => 'All voices',
    final n => '$n voices',
  };

  /// Informational, non-blocking (safety-engine.md §3).
  String? get thinningNote {
    if (music.maxFrequency * music.polyphony > safety.maxBps) {
      return 'Dense passages and high notes will be thinned by the limit.';
    }
    return null;
  }

  /// Whether this profile can run now: pulse train with 1–16 voices.
  /// The square test waveform needs M4.
  bool get supportedNow => mode == ProfileMode.pulseTrain;
}

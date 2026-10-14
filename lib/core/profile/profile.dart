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

  /// Informational, non-blocking (safety-engine.md §3).
  String? get thinningNote {
    if (music.maxFrequency * music.polyphony > safety.maxBps) {
      return 'Dense passages and high notes will be thinned by the limit.';
    }
    return null;
  }

  /// Whether this profile can run in M1 (one voice, pulse train only).
  /// Open item Q-M1: multi-voice profiles need M2, square test needs M4.
  bool get supportedNow =>
      mode == ProfileMode.pulseTrain && music.polyphony == 1;
}

/// Music settings that shape which notes become burst events
/// (music-and-profiles.md §1).
library;

/// Which held notes get a voice when more notes are held than voices.
enum VoicePriority {
  highest,
  lowest,
  newest,

  /// Top note + bottom note, then newest.
  outer,
}

/// What happens to a note outside the note range.
enum RangeMode {
  /// Move by octaves into the range (default).
  fold,

  /// Drop the note.
  drop,
}

class MusicSettings {
  static const int minPolyphony = 1;
  static const int maxPolyphony = 4;
  static const int maxTranspose = 36;

  /// Voices, 1–4.
  final int polyphony;
  final VoicePriority priority;

  /// Note range in Hz.
  final double minFrequency;
  final double maxFrequency;
  final RangeMode rangeMode;

  /// Semitones, −36..36.
  final int transpose;
  final bool pitchBend;

  /// Muted MIDI channels, 0-based (channel 10 = 9).
  final Set<int> mutedChannels;

  const MusicSettings({
    this.polyphony = 1,
    this.priority = VoicePriority.highest,
    this.minFrequency = 60,
    this.maxFrequency = 400,
    this.rangeMode = RangeMode.fold,
    this.transpose = 0,
    this.pitchBend = true,
    this.mutedChannels = const {9},
  }) : assert(polyphony >= minPolyphony && polyphony <= maxPolyphony),
       assert(transpose >= -maxTranspose && transpose <= maxTranspose),
       assert(minFrequency > 0 && maxFrequency >= minFrequency);

  MusicSettings copyWith({
    int? polyphony,
    VoicePriority? priority,
    double? minFrequency,
    double? maxFrequency,
    RangeMode? rangeMode,
    int? transpose,
    bool? pitchBend,
    Set<int>? mutedChannels,
  }) => MusicSettings(
    polyphony: polyphony ?? this.polyphony,
    priority: priority ?? this.priority,
    minFrequency: minFrequency ?? this.minFrequency,
    maxFrequency: maxFrequency ?? this.maxFrequency,
    rangeMode: rangeMode ?? this.rangeMode,
    transpose: transpose ?? this.transpose,
    pitchBend: pitchBend ?? this.pitchBend,
    mutedChannels: mutedChannels ?? this.mutedChannels,
  );
}

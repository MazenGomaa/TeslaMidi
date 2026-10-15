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

/// How note velocity affects the output (music-and-profiles.md §1).
enum VelocityMode {
  /// Velocity is ignored (default).
  ignore,

  /// Quiet notes send a smaller share of their bursts (velocity / 127),
  /// dropped before the safety engine. Changes the tone.
  density,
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
  static const double minTempo = 0.5;
  static const double maxTempo = 2.0;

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

  /// Solo channels. When not empty, only these play (mutes are ignored).
  final Set<int> soloChannels;

  /// Playback speed, 0.5–2.0 (50–200 %). Changes timing, not pitch.
  final double tempo;

  final VelocityMode velocity;

  /// One voice only: skip a lower note that just fills a short rest between
  /// two melody notes (`burst_generator.dart`, melodyGapMax). Off by default
  /// in the core; songs turn it on (SongSettings.melodyFocus).
  final bool melodyFocus;

  const MusicSettings({
    this.polyphony = 1,
    this.priority = VoicePriority.highest,
    this.minFrequency = 60,
    this.maxFrequency = 400,
    this.rangeMode = RangeMode.fold,
    this.transpose = 0,
    this.pitchBend = true,
    this.mutedChannels = const {9},
    this.soloChannels = const {},
    this.tempo = 1.0,
    this.velocity = VelocityMode.ignore,
    this.melodyFocus = false,
  }) : assert(tempo >= minTempo && tempo <= maxTempo),
       assert(polyphony >= minPolyphony && polyphony <= maxPolyphony),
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
    Set<int>? soloChannels,
    double? tempo,
    VelocityMode? velocity,
    bool? melodyFocus,
  }) => MusicSettings(
    polyphony: polyphony ?? this.polyphony,
    priority: priority ?? this.priority,
    minFrequency: minFrequency ?? this.minFrequency,
    maxFrequency: maxFrequency ?? this.maxFrequency,
    rangeMode: rangeMode ?? this.rangeMode,
    transpose: transpose ?? this.transpose,
    pitchBend: pitchBend ?? this.pitchBend,
    mutedChannels: mutedChannels ?? this.mutedChannels,
    soloChannels: soloChannels ?? this.soloChannels,
    tempo: tempo ?? this.tempo,
    velocity: velocity ?? this.velocity,
    melodyFocus: melodyFocus ?? this.melodyFocus,
  );

  /// Whether [channel] (0-based) plays: solo wins over mute.
  bool audible(int channel) => soloChannels.isEmpty
      ? !mutedChannels.contains(channel)
      : soloChannels.contains(channel);
}

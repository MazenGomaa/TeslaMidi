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

  /// Play it as written, outside the range (song setting "As written",
  /// 2026-10-15). High notes are thinned by the safety limit like any other.
  keep,
}

class MusicSettings {
  static const int minPolyphony = 1;
  static const int maxPolyphony = 16;

  /// "All" voices (user 2026-10-18): every held note gets a voice, up to
  /// this cap. The cap only keeps a file with stuck or pedal-smeared notes
  /// from slowing the renderer; the safety engine limits the merged stream
  /// whatever the voice count.
  static const int allVoices = maxPolyphony;
  static const int maxTranspose = 36;
  static const double minTempo = 0.5;
  static const double maxTempo = 2.0;

  /// Voices, 1–16 ([allVoices] = "All").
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

  /// Muted tracks (file track index, 0-based), like [mutedChannels]
  /// (user 2026-10-18: MIDI Clef-style mute per part). Files only: live
  /// MIDI has no tracks.
  final Set<int> mutedTracks;

  /// Solo tracks. When not empty, only these play (track mutes ignored).
  final Set<int> soloTracks;

  /// Playback speed, 0.5–2.0 (50–200 %). Changes timing, not pitch.
  final double tempo;

  final VelocityMode velocity;

  /// One voice only: skip a lower note that just fills a short rest between
  /// two melody notes (`burst_generator.dart`, melodyGapMax). Off by default
  /// in the core; songs turn it on (SongSettings.melodyFocus).
  final bool melodyFocus;

  /// Per-channel controls (2026-10-15, like MIDI Clef's channel list).
  /// The lead channel's highest note always gets voice 1 while it plays.
  final int? leadChannel;

  /// Octave shift per channel (0-based channel → −3…+3), before the range
  /// fit and folding.
  final Map<int, int> channelOctave;

  /// Level per channel, 0–1: the share of that channel's pulses that are
  /// sent (a coil pulse has one size, so level can only be density).
  /// Thinned before the safety engine; deterministic.
  final Map<int, double> channelLevel;

  static const int maxChannelOctave = 3;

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
    this.mutedTracks = const {},
    this.soloTracks = const {},
    this.tempo = 1.0,
    this.velocity = VelocityMode.ignore,
    this.melodyFocus = false,
    this.leadChannel,
    this.channelOctave = const {},
    this.channelLevel = const {},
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
    Set<int>? mutedTracks,
    Set<int>? soloTracks,
    double? tempo,
    VelocityMode? velocity,
    bool? melodyFocus,
    Object? leadChannel = _keep,
    Map<int, int>? channelOctave,
    Map<int, double>? channelLevel,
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
    mutedTracks: mutedTracks ?? this.mutedTracks,
    soloTracks: soloTracks ?? this.soloTracks,
    tempo: tempo ?? this.tempo,
    velocity: velocity ?? this.velocity,
    melodyFocus: melodyFocus ?? this.melodyFocus,
    leadChannel: identical(leadChannel, _keep)
        ? this.leadChannel
        : leadChannel as int?,
    channelOctave: channelOctave ?? this.channelOctave,
    channelLevel: channelLevel ?? this.channelLevel,
  );

  int octaveOf(int channel) =>
      (channelOctave[channel] ?? 0).clamp(-maxChannelOctave, maxChannelOctave);

  double levelOf(int channel) =>
      (channelLevel[channel] ?? 1.0).clamp(0.0, 1.0).toDouble();

  /// Whether [channel] (0-based) plays: solo wins over mute.
  bool audible(int channel) => soloChannels.isEmpty
      ? !mutedChannels.contains(channel)
      : soloChannels.contains(channel);

  /// Whether [track] plays: solo wins over mute.
  bool trackAudible(int track) => soloTracks.isEmpty
      ? !mutedTracks.contains(track)
      : soloTracks.contains(track);

  /// Whether a note on [channel] from [track] plays: both must be audible.
  bool noteAudible(int channel, int track) =>
      audible(channel) && trackAudible(track);
}

const Object _keep = Object();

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

  /// More notes than voices: the voices step through the held notes,
  /// highest first, every [MusicSettings.arpeggioStep] (auto-arpeggio, user
  /// 2026-10-18; idea from libOPNMIDI).
  arpeggio,
}

/// How note velocity affects the output (music-and-profiles.md §1).
enum VelocityMode {
  /// Velocity is ignored (default).
  ignore,

  /// Quiet notes send a smaller share of their bursts (velocity / 127),
  /// dropped before the safety engine. Changes the tone.
  density,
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

  /// Note range in Hz: what the coil plays well. The song's fit (one
  /// shift for the whole song, `range_fit.dart`) aims for it; no single
  /// note is ever moved or dropped (user 2026-10-15: fold / drop removed).
  final double minFrequency;
  final double maxFrequency;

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

  /// Muted parts (`partKey(track, channel)`; M16, user 2026-10-23). Song
  /// settings mute and solo parts only; the channel and track sets stay for
  /// live mode (channel 10 muted) and for settings not yet converted.
  final Set<int> mutedParts;

  /// Solo parts. When not empty, only these play (part mutes ignored).
  final Set<int> soloParts;

  /// Playback speed, 0.5–2.0 (50–200 %). Changes timing, not pitch.
  final double tempo;

  final VelocityMode velocity;

  /// Per-channel controls (2026-10-15, like MIDI Clef's channel list).
  /// The lead channel's highest note always gets voice 1 while it plays.
  final int? leadChannel;

  /// Octave shift per channel (0-based channel → −3…+3), before the range
  /// fit.
  final Map<int, int> channelOctave;

  /// Level per channel, 0–1: the share of that channel's pulses that are
  /// sent (a coil pulse has one size, so level can only be density).
  /// Thinned before the safety engine; deterministic.
  final Map<int, double> channelLevel;

  static const int maxChannelOctave = 3;

  /// Step length of [VoicePriority.arpeggio] in playback seconds: ≈ 33
  /// steps per second, so a 65 Hz note still gets two cycles per step
  /// (UNVERIFIED by ear on the coil).
  static const double arpeggioStep = 0.03;

  const MusicSettings({
    this.polyphony = 1,
    this.priority = VoicePriority.highest,
    this.minFrequency = 60,
    this.maxFrequency = 400,
    this.transpose = 0,
    this.pitchBend = true,
    this.mutedChannels = const {9},
    this.soloChannels = const {},
    this.mutedTracks = const {},
    this.soloTracks = const {},
    this.mutedParts = const {},
    this.soloParts = const {},
    this.tempo = 1.0,
    this.velocity = VelocityMode.ignore,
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
    int? transpose,
    bool? pitchBend,
    Set<int>? mutedChannels,
    Set<int>? soloChannels,
    Set<int>? mutedTracks,
    Set<int>? soloTracks,
    Set<int>? mutedParts,
    Set<int>? soloParts,
    double? tempo,
    VelocityMode? velocity,
    Object? leadChannel = _keep,
    Map<int, int>? channelOctave,
    Map<int, double>? channelLevel,
  }) => MusicSettings(
    polyphony: polyphony ?? this.polyphony,
    priority: priority ?? this.priority,
    minFrequency: minFrequency ?? this.minFrequency,
    maxFrequency: maxFrequency ?? this.maxFrequency,
    transpose: transpose ?? this.transpose,
    pitchBend: pitchBend ?? this.pitchBend,
    mutedChannels: mutedChannels ?? this.mutedChannels,
    soloChannels: soloChannels ?? this.soloChannels,
    mutedTracks: mutedTracks ?? this.mutedTracks,
    soloTracks: soloTracks ?? this.soloTracks,
    mutedParts: mutedParts ?? this.mutedParts,
    soloParts: soloParts ?? this.soloParts,
    tempo: tempo ?? this.tempo,
    velocity: velocity ?? this.velocity,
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

  /// Whether the part ([track], [channel]) plays: solo wins over mute.
  bool partAudible(int channel, int track) {
    final k = track * 16 + channel; // partKey (midi/channel_info.dart)
    return soloParts.isEmpty ? !mutedParts.contains(k) : soloParts.contains(k);
  }

  /// Whether a note on [channel] from [track] plays: its channel, its track
  /// and its part must all be audible.
  bool noteAudible(int channel, int track) =>
      audible(channel) && trackAudible(track) && partAudible(channel, track);
}

const Object _keep = Object();

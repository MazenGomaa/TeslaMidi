/// Per-song settings (music-and-profiles.md §3): restored when the same file
/// is opened again, keyed by a hash of its bytes.
library;

import 'dart:typed_data';

import '../synth/music_settings.dart';
import 'profile.dart';

enum RepeatMode { off, song, ab }

/// How the song is fitted to the profile's note range (one choice, user
/// 2026-10-15: "off" must really mean off).
enum FitMode {
  /// No shift and no folding: every note at its written pitch. Notes above
  /// the range are thinned by the safety limit; below it they click.
  asWritten,

  /// The whole song moves by octaves (key kept). No single note is ever
  /// moved: notes still outside play as written (user 2026-10-15: modes that
  /// move only some notes destroy the song, so there are none).
  octaves,

  /// The whole song moves by any number of semitones when that fits
  /// clearly better (new key). Leftovers play as written, like [octaves].
  anyKey,
}

class SongSettings {
  /// Profile used last time (store id), or null for the default.
  final String? profileId;
  final int transpose;

  /// Fit to the note range (`range_fit.dart`); the shift is added to
  /// [transpose]. Default: any key.
  final FitMode fit;

  /// The whole song is shifted ([FitMode.octaves] / [FitMode.anyKey]).
  bool get autoOctave => fit == FitMode.octaves || fit == FitMode.anyKey;
  bool get keyChange => fit == FitMode.anyKey;

  /// Per-channel controls (MusicSettings.leadChannel / channelOctave /
  /// channelLevel). Level in percent, 0–100.
  /// Pitch bend on/off, and velocity as pulse density (design.md: song
  /// settings).
  final bool pitchBend;
  final VelocityMode velocity;

  final int? lead;
  final Map<int, int> octave;
  final Map<int, int> level;

  /// 0.5–2.0.
  final double tempo;
  final Set<int> muted;
  final Set<int> solo;

  /// Per-track Mute / Solo (file track index; user 2026-10-18). A note
  /// plays only if its channel and its track are both audible.
  final Set<int> mutedTracks;
  final Set<int> soloTracks;
  final RepeatMode repeat;

  /// Note display colours: by track instead of by channel (user
  /// 2026-10-19: which track is a note from?).
  final bool colorByTrack;

  /// A–B loop points in song seconds (at tempo 100 %).
  final double? loopA;
  final double? loopB;

  const SongSettings({
    this.profileId,
    this.transpose = 0,
    this.fit = FitMode.anyKey,
    this.pitchBend = true,
    this.velocity = VelocityMode.ignore,
    this.lead,
    this.octave = const {},
    this.level = const {},
    this.tempo = 1.0,
    this.muted = const {9},
    this.solo = const {},
    this.mutedTracks = const {},
    this.soloTracks = const {},
    this.repeat = RepeatMode.off,
    this.colorByTrack = false,
    this.loopA,
    this.loopB,
  });

  SongSettings copyWith({
    String? profileId,
    int? transpose,
    FitMode? fit,
    bool? pitchBend,
    VelocityMode? velocity,
    Object? lead = _keep,
    Map<int, int>? octave,
    Map<int, int>? level,
    double? tempo,
    Set<int>? muted,
    Set<int>? solo,
    Set<int>? mutedTracks,
    Set<int>? soloTracks,
    RepeatMode? repeat,
    bool? colorByTrack,
    Object? loopA = _keep,
    Object? loopB = _keep,
  }) => SongSettings(
    profileId: profileId ?? this.profileId,
    transpose: transpose ?? this.transpose,
    fit: fit ?? this.fit,
    pitchBend: pitchBend ?? this.pitchBend,
    velocity: velocity ?? this.velocity,
    lead: identical(lead, _keep) ? this.lead : lead as int?,
    octave: octave ?? this.octave,
    level: level ?? this.level,
    tempo: tempo ?? this.tempo,
    muted: muted ?? this.muted,
    solo: solo ?? this.solo,
    mutedTracks: mutedTracks ?? this.mutedTracks,
    soloTracks: soloTracks ?? this.soloTracks,
    repeat: repeat ?? this.repeat,
    colorByTrack: colorByTrack ?? this.colorByTrack,
    loopA: identical(loopA, _keep) ? this.loopA : loopA as double?,
    loopB: identical(loopB, _keep) ? this.loopB : loopB as double?,
  );

  /// The profile's music settings with this song's settings applied.
  MusicSettings applyTo(Profile profile) => profile.music.copyWith(
    transpose: transpose,
    tempo: tempo,
    mutedChannels: muted,
    soloChannels: solo,
    mutedTracks: mutedTracks,
    soloTracks: soloTracks,
    pitchBend: pitchBend,
    velocity: velocity,
    leadChannel: lead,
    channelOctave: octave,
    channelLevel: {for (final e in level.entries) e.key: e.value / 100},
  );

  Map<String, Object?> toJson() => {
    if (profileId != null) 'profile': profileId,
    'transpose': transpose,
    'fit': fit.name,
    'pitchBend': pitchBend,
    'velocity': velocity.name,
    if (lead != null) 'lead': lead,
    if (octave.isNotEmpty)
      'octave': {for (final e in octave.entries) '${e.key}': e.value},
    if (level.isNotEmpty)
      'level': {for (final e in level.entries) '${e.key}': e.value},
    'tempo': tempo,
    'muted': muted.toList()..sort(),
    'solo': solo.toList()..sort(),
    if (mutedTracks.isNotEmpty) 'mutedTracks': mutedTracks.toList()..sort(),
    if (soloTracks.isNotEmpty) 'soloTracks': soloTracks.toList()..sort(),
    'repeat': repeat.name,
    if (colorByTrack) 'colorBy': 'track',
    if (loopA != null) 'loopA': loopA,
    if (loopB != null) 'loopB': loopB,
  };

  /// Lenient: out-of-range or missing values fall back to defaults/clamps.
  factory SongSettings.fromJson(Map<String, Object?> j) {
    Set<int> channels(Object? v) => v is List
        ? v.whereType<int>().where((c) => c >= 0 && c < 16).toSet()
        : const {};
    Set<int> tracks(Object? v) => v is List
        ? v.whereType<int>().where((t) => t >= 0 && t < 65536).toSet()
        : const {};
    Map<int, int> perChannel(Object? v, int lo, int hi) {
      if (v is! Map) return const {};
      final out = <int, int>{};
      for (final e in v.entries) {
        final ch = int.tryParse('${e.key}');
        final val = e.value;
        if (ch == null || ch < 0 || ch > 15 || val is! int) continue;
        out[ch] = val.clamp(lo, hi);
      }
      return out;
    }

    final leadValue = j['lead'];
    double? pos(Object? v) =>
        v is num && v.isFinite && v >= 0 ? v.toDouble() : null;
    final t = j['transpose'];
    final tempo = j['tempo'];
    return SongSettings(
      profileId: j['profile'] is String ? j['profile']! as String : null,
      fit:
          FitMode.values.where((m) => m.name == j['fit']).firstOrNull ??
          // "Fold each note" was removed (user 2026-10-15): play as written.
          (j['fit'] == 'fold' ? FitMode.asWritten : null) ??
          // Settings saved before 2026-10-15: two switches.
          (j['autoOctave'] == false
              ? FitMode.asWritten
              : (j['keyChange'] == false ? FitMode.octaves : FitMode.anyKey)),
      pitchBend: j['pitchBend'] is bool ? j['pitchBend']! as bool : true,
      velocity: VelocityMode.values.firstWhere(
        (v) => v.name == j['velocity'],
        orElse: () => VelocityMode.ignore,
      ),
      lead: leadValue is int && leadValue >= 0 && leadValue < 16
          ? leadValue
          : null,
      octave: perChannel(
        j['octave'],
        -MusicSettings.maxChannelOctave,
        MusicSettings.maxChannelOctave,
      ),
      level: perChannel(j['level'], 0, 100),
      transpose: t is int
          ? t.clamp(-MusicSettings.maxTranspose, MusicSettings.maxTranspose)
          : 0,
      tempo: tempo is num
          ? tempo.toDouble().clamp(
              MusicSettings.minTempo,
              MusicSettings.maxTempo,
            )
          : 1.0,
      muted: j.containsKey('muted') ? channels(j['muted']) : const {9},
      solo: channels(j['solo']),
      mutedTracks: tracks(j['mutedTracks']),
      soloTracks: tracks(j['soloTracks']),
      repeat: RepeatMode.values.firstWhere(
        (r) => r.name == j['repeat'],
        orElse: () => RepeatMode.off,
      ),
      colorByTrack: j['colorBy'] == 'track',
      loopA: pos(j['loopA']),
      loopB: pos(j['loopB']),
    );
  }
}

/// FNV-1a 64-bit hash of the file bytes, as 16 hex digits. Not
/// cryptographic; only identifies a file to restore its settings.
String songKey(Uint8List bytes) {
  var h = 0xcbf29ce484222325;
  for (final b in bytes) {
    h ^= b;
    h *= 0x100000001b3; // wraps mod 2^64 on the Dart VM
  }
  // Two 32-bit halves: a negative 64-bit int has no unsigned form in Dart.
  final hi = (h >> 32) & 0xFFFFFFFF, lo = h & 0xFFFFFFFF;
  return hi.toRadixString(16).padLeft(8, '0') +
      lo.toRadixString(16).padLeft(8, '0');
}

const Object _keep = Object();

/// Per-channel summary for the song settings (music-and-profiles.md §1).
library;

import 'gm_names.dart';
import 'midi_song.dart';

class ChannelInfo {
  /// 0-based MIDI channel (channel 10 = 9).
  final int channel;
  final int noteCount;
  final int lowestNote;
  final int highestNote;

  /// First program change on the channel, if any.
  final int? program;

  /// Name of the track that holds the channel's first note, if named.
  final String? trackName;

  const ChannelInfo({
    required this.channel,
    required this.noteCount,
    required this.lowestNote,
    required this.highestNote,
    this.program,
    this.trackName,
  });

  /// 1-based channel number as musicians write it.
  int get number => channel + 1;

  bool get isDrums => channel == 9;

  /// What to call the channel: track name, else the General MIDI
  /// instrument, else "Channel n".
  String get label {
    final t = trackName?.trim();
    if (t != null && t.isNotEmpty) return t;
    if (isDrums) return 'Drums';
    final p = program;
    if (p != null && p >= 0 && p < 128) return gmProgramNames[p];
    return 'Channel $number';
  }
}

/// One entry per channel that has notes, ascending by channel.
List<ChannelInfo> channelSummaries(MidiSong song) {
  final byChannel = <int, List<NoteSpan>>{};
  for (final n in song.notes) {
    (byChannel[n.channel] ??= []).add(n);
  }
  final channels = byChannel.keys.toList()..sort();
  return [
    for (final ch in channels)
      () {
        final notes = byChannel[ch]!;
        var lo = 127, hi = 0;
        for (final n in notes) {
          if (n.note < lo) lo = n.note;
          if (n.note > hi) hi = n.note;
        }
        final track = notes.first.track;
        return ChannelInfo(
          channel: ch,
          noteCount: notes.length,
          lowestNote: lo,
          highestNote: hi,
          program: song.firstProgram[ch],
          trackName: track < song.trackNames.length
              ? song.trackNames[track]
              : null,
        );
      }(),
  ];
}

/// One file track that has notes (song settings → Tracks, user
/// 2026-10-18: MIDI Clef-style mute per part).
class TrackInfo {
  /// 0-based track index in the file.
  final int track;
  final String? name;
  final int noteCount;
  final int lowestNote;
  final int highestNote;

  /// 0-based channels the track's notes use, ascending.
  final List<int> channels;

  const TrackInfo({
    required this.track,
    this.name,
    required this.noteCount,
    required this.lowestNote,
    required this.highestNote,
    required this.channels,
  });

  /// Track name, else "Track n" (1-based).
  String get label {
    final t = name?.trim();
    return t != null && t.isNotEmpty ? t : 'Track ${track + 1}';
  }
}

/// One entry per track that has notes, ascending by track.
List<TrackInfo> trackSummaries(MidiSong song) {
  final byTrack = <int, List<NoteSpan>>{};
  for (final n in song.notes) {
    (byTrack[n.track] ??= []).add(n);
  }
  final tracks = byTrack.keys.toList()..sort();
  return [
    for (final tr in tracks)
      () {
        final notes = byTrack[tr]!;
        var lo = 127, hi = 0;
        for (final n in notes) {
          if (n.note < lo) lo = n.note;
          if (n.note > hi) hi = n.note;
        }
        return TrackInfo(
          track: tr,
          name: tr < song.trackNames.length ? song.trackNames[tr] : null,
          noteCount: notes.length,
          lowestNote: lo,
          highestNote: hi,
          channels: (notes.map((n) => n.channel).toSet().toList()..sort()),
        );
      }(),
  ];
}

/// Key of a part (file track + channel) in mute / solo sets.
int partKey(int track, int channel) => track * 16 + channel;

/// One part of a file: the notes of one track on one channel (M16, user
/// 2026-10-23: one list for channels and tracks, what you see is what
/// plays).
class PartInfo {
  /// 0-based track index in the file.
  final int track;

  /// 0-based MIDI channel (channel 10 = 9).
  final int channel;
  final int noteCount;
  final int lowestNote;
  final int highestNote;

  /// First program change on the channel, if any.
  final int? program;
  final String? trackName;

  /// Parts in the same track (1 = the track uses one channel).
  final int partsInTrack;

  /// Another part of the same track has the same [instrument].
  final bool instrumentRepeats;

  const PartInfo({
    required this.track,
    required this.channel,
    required this.noteCount,
    required this.lowestNote,
    required this.highestNote,
    this.program,
    this.trackName,
    this.partsInTrack = 1,
    this.instrumentRepeats = false,
  });

  int get key => partKey(track, channel);
  bool get isDrums => channel == 9;

  /// The General MIDI instrument ("Drums" on channel 10), if known.
  String? get instrument {
    if (isDrums) return 'Drums';
    final p = program;
    return p != null && p >= 0 && p < 128 ? gmProgramNames[p] : null;
  }

  /// Track name, else the instrument, else "Channel n". A track with
  /// several channels (user 2026-10-23: format-0 files such as
  /// last_christmas.mid put every channel in one named track) names each
  /// part by its instrument, with " · ch n" when that alone is not unique.
  String get label {
    final t = trackName?.trim();
    final hasName = t != null && t.isNotEmpty;
    final ch = 'ch ${channel + 1}';
    if (partsInTrack <= 1) {
      if (hasName) return t;
      return instrument ?? 'Channel ${channel + 1}';
    }
    final i = instrument;
    if (i == null) return hasName ? '$t · $ch' : 'Channel ${channel + 1}';
    return instrumentRepeats ? '$i · $ch' : i;
  }
}

/// One entry per (track, channel) that has notes, by track then channel.
List<PartInfo> partSummaries(MidiSong song) {
  final byPart = <int, List<NoteSpan>>{};
  for (final n in song.notes) {
    (byPart[partKey(n.track, n.channel)] ??= []).add(n);
  }
  final keys = byPart.keys.toList()..sort();
  final perTrack = <int, List<int>>{};
  for (final k in keys) {
    (perTrack[k ~/ 16] ??= []).add(k % 16);
  }
  String? instrumentOf(int ch) => ch == 9
      ? 'Drums'
      : switch (song.firstProgram[ch]) {
          final p? when p >= 0 && p < 128 => gmProgramNames[p],
          _ => null,
        };
  return [
    for (final k in keys)
      () {
        final notes = byPart[k]!;
        var lo = 127, hi = 0;
        for (final n in notes) {
          if (n.note < lo) lo = n.note;
          if (n.note > hi) hi = n.note;
        }
        final tr = notes.first.track, ch = notes.first.channel;
        return PartInfo(
          track: tr,
          channel: ch,
          noteCount: notes.length,
          lowestNote: lo,
          highestNote: hi,
          program: song.firstProgram[ch],
          trackName: tr < song.trackNames.length ? song.trackNames[tr] : null,
          partsInTrack: perTrack[tr]!.length,
          instrumentRepeats:
              instrumentOf(ch) != null &&
              perTrack[tr]!
                      .where((c) => instrumentOf(c) == instrumentOf(ch))
                      .length >=
                  2,
        );
      }(),
  ];
}

const _names = [
  'C',
  'C#',
  'D',
  'D#',
  'E',
  'F',
  'F#',
  'G',
  'G#',
  'A',
  'A#',
  'B',
];

/// Scientific pitch name: 60 → "C4", 69 → "A4".
String noteName(int note) => '${_names[note % 12]}${note ~/ 12 - 1}';

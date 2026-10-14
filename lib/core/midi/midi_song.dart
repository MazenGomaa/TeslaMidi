/// Parsed MIDI song, with all times converted to seconds through the tempo map.
library;

/// Why a note span ended.
enum NoteEndKind {
  /// A note-off (or note-on with velocity 0). Sustain (CC64) may extend it.
  noteOff,

  /// CC 123 all-notes-off. Sustain may extend it, as for a note-off.
  allNotesOff,

  /// CC 120 all-sound-off. Ends the note at once, ignoring sustain.
  allSoundOff,

  /// The track ended with the note still on.
  endOfTrack,
}

/// One note from note-on to its matching note-off (FIFO per channel+pitch).
class NoteSpan {
  final int channel; // 0..15
  final int note; // 0..127
  final int velocity; // 1..127
  final int track;
  final int startTick;
  final int endTick;
  final double start; // seconds
  final double end; // seconds
  final NoteEndKind endKind;

  const NoteSpan({
    required this.channel,
    required this.note,
    required this.velocity,
    required this.track,
    required this.startTick,
    required this.endTick,
    required this.start,
    required this.end,
    required this.endKind,
  });

  double get duration => end - start;

  @override
  String toString() =>
      'NoteSpan(ch $channel, note $note, vel $velocity, $start–$end s, $endKind)';
}

/// Channel events other than notes that the synth needs, in time order.
sealed class ChannelEvent {
  final double time; // seconds
  final int tick;
  final int channel;
  const ChannelEvent(this.time, this.tick, this.channel);
}

/// CC64. [down] when value ≥ 64.
class SustainEvent extends ChannelEvent {
  final bool down;
  const SustainEvent(super.time, super.tick, super.channel, this.down);
}

/// Pitch bend, [value] in −8192..8191 (0 = centre).
class PitchBendEvent extends ChannelEvent {
  final int value;
  const PitchBendEvent(super.time, super.tick, super.channel, this.value);
}

/// RPN 0 (pitch-bend sensitivity) set by data entry: range in semitones.
class BendRangeEvent extends ChannelEvent {
  final double semitones;
  const BendRangeEvent(super.time, super.tick, super.channel, this.semitones);
}

class TempoChange {
  final int tick;
  final double time; // seconds at [tick]
  final int microsPerQuarter;
  const TempoChange(this.tick, this.time, this.microsPerQuarter);
}

class MidiSong {
  final int format; // 0 or 1
  final int ticksPerQuarter;
  final int trackCount;

  /// Name per track (from the first track-name meta event), or null.
  final List<String?> trackNames;

  /// Notes, sorted by start time (stable: file order for equal times).
  final List<NoteSpan> notes;

  /// Sustain, bend and bend-range events, sorted by time (stable).
  final List<ChannelEvent> channelEvents;

  /// First program change per channel.
  final Map<int, int> firstProgram;

  final List<TempoChange> tempoMap;

  /// Time of the last event in any track (seconds).
  final double duration;

  const MidiSong({
    required this.format,
    required this.ticksPerQuarter,
    required this.trackCount,
    required this.trackNames,
    required this.notes,
    required this.channelEvents,
    required this.firstProgram,
    required this.tempoMap,
    required this.duration,
  });

  /// Channels that have at least one note, ascending.
  List<int> get usedChannels =>
      (notes.map((n) => n.channel).toSet().toList()..sort());
}

/// Thrown for any file the parser cannot or will not play. [message] is meant
/// for the user.
class MidiParseException implements Exception {
  final String message;
  const MidiParseException(this.message);
  @override
  String toString() => 'MidiParseException: $message';
}

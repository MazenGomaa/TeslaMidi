/// One burst request in the merged pulse stream (signal-design.md §2).
class PulseEvent {
  /// Time in seconds (fractional sample precision).
  final double time;

  /// Source note and channel (of the earliest burst when merged).
  final int note;
  final int channel;
  final int velocity;

  /// Pulse width in seconds. In fixed-burst mode this is the profile's W; the
  /// field exists so the future mode can supply a width per note/velocity.
  final double width;

  /// How many voice bursts were merged into this event (≥ 1).
  final int mergedCount;

  const PulseEvent({
    required this.time,
    required this.note,
    required this.channel,
    required this.velocity,
    required this.width,
    this.mergedCount = 1,
  });

  PulseEvent shifted(double offset) => PulseEvent(
    time: time + offset,
    note: note,
    channel: channel,
    velocity: velocity,
    width: width,
    mergedCount: mergedCount,
  );

  @override
  String toString() => 'PulseEvent($time s, note $note, ch $channel)';
}

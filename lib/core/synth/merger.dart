/// Merges all voices' bursts into one pulse-event stream (signal-design.md §2).
library;

import 'burst_generator.dart';
import 'pulse_event.dart';

/// [bursts] must be sorted by time. Bursts that fall in the same output
/// sample merge into one event; the earliest time (and its note) is kept.
List<PulseEvent> mergeBursts(
  List<Burst> bursts, {
  required int sampleRate,
  required double width,
}) {
  final out = <PulseEvent>[];
  var i = 0;
  while (i < bursts.length) {
    final first = bursts[i];
    final sample = (first.time * sampleRate).floor();
    var j = i + 1;
    while (j < bursts.length &&
        (bursts[j].time * sampleRate).floor() == sample) {
      j++;
    }
    out.add(
      PulseEvent(
        time: first.time,
        note: first.note,
        channel: first.channel,
        velocity: first.velocity,
        width: width,
        mergedCount: j - i,
      ),
    );
    i = j;
  }
  return out;
}

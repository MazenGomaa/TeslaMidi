/// Test signals for the bench (developer options, music-and-profiles.md §4):
/// single pulse every second, a fixed-rate pulse train, a tone sweep. They
/// are event passes like a song's, so they go through the same safety engine
/// and renderer.
library;

import 'dart:math' as math;

import '../song_render.dart';
import '../synth/pulse_event.dart';

enum TestSignal { singlePulse, fixedRate, sweep }

PulseEvent _event(double t, double width) => PulseEvent(
  time: t,
  note: 0,
  channel: 0,
  velocity: 127,
  width: width,
  mergedCount: 1,
);

/// One pulse each second for [seconds].
EventPass singlePulsePass(int sampleRate, double width, {int seconds = 30}) =>
    EventPass(
      [for (var i = 0; i < seconds; i++) _event(i.toDouble(), width)],
      seconds.toDouble(),
      sampleRate,
    );

/// [rate] pulses per second for [seconds] (exact fractional times).
EventPass fixedRatePass(
  int sampleRate,
  double width,
  double rate, {
  double seconds = 10,
}) {
  final n = (rate * seconds).floor();
  return EventPass(
    [for (var i = 0; i < n; i++) _event(i / rate, width)],
    seconds,
    sampleRate,
  );
}

/// Exponential sweep from [fromHz] to [toHz] over [seconds]: the pulse rate
/// follows the instantaneous frequency.
EventPass sweepPass(
  int sampleRate,
  double width, {
  double fromHz = 60,
  double toHz = 1000,
  double seconds = 20,
}) {
  final k = math.log(toHz / fromHz) / seconds;
  final events = <PulseEvent>[];
  // Phase(t) = f0 (e^{kt} − 1) / k; a pulse at each whole cycle.
  for (var cycle = 0; ; cycle++) {
    final t = math.log(1 + cycle * k / fromHz) / k;
    if (t >= seconds) break;
    events.add(_event(t, width));
  }
  return EventPass(events, seconds, sampleRate);
}

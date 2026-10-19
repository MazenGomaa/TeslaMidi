import 'dart:async';
import 'dart:typed_data';

import 'audio_output.dart';

/// A source that can hold the output (player, live mode, generator).
abstract interface class OutputClient {
  /// The output was taken away: by another source starting, an Android
  /// stop event ([reason] set) or Stop everywhere. Called synchronously,
  /// before anything else is sent to the output; the client drops its play
  /// state at once and must not write again with its old token.
  void outputLost(String? reason);
}

/// The one owner of [AudioOutput] (review 2026-10-19 §5.1, M9).
///
/// Only the holder of the current token may start, write to or stop the
/// track. [claim] takes the output from the previous holder synchronously,
/// before any await, so two separately safety-checked streams can never
/// write to one track (H1); a start that is overtaken while it waits on the
/// platform is abandoned (M5), and a source that does not hold the output
/// never stops someone else's track (M6).
class OutputSession {
  final AudioOutput output;

  /// Called whenever the output becomes active or idle (auto-disarm).
  final void Function(bool active) onActive;

  OutputSession(this.output, {required this.onActive}) {
    _events = output.events.listen(_onEvent);
  }

  late final StreamSubscription<OutputEvent> _events;
  int _token = 0;
  OutputClient? _holder;

  /// The source holding the output now, if any.
  OutputClient? get holder => _holder;

  /// Takes the output for [client] and returns its token. The previous
  /// holder (if another client) is told at once ([OutputClient.outputLost]);
  /// a claim by the same client cancels its own older start.
  int claim(OutputClient client) {
    final old = _holder;
    _token++;
    _holder = client;
    if (old != null && !identical(old, client)) old.outputLost(null);
    return _token;
  }

  /// True while [token] is the current one.
  bool holds(int token) => _holder != null && token == _token;

  /// Opens the track. Null when [token] was overtaken (before or while the
  /// platform call ran): the caller gives up without touching the output.
  /// On a refusal the claim is released.
  Future<StartResult?> start(
    int token,
    int sampleRate, {
    bool lowLatency = false,
  }) async {
    if (!holds(token)) return null;
    final r = await output.start(sampleRate, lowLatency: lowLatency);
    if (!holds(token)) return null;
    if (r != StartResult.ok) {
      _token++;
      _holder = null;
    } else {
      onActive(true);
    }
    return r;
  }

  /// Writes for the holder; false (nothing sent) for a stale token.
  Future<bool> write(int token, Float32List interleavedStereo) async {
    if (!holds(token)) return false;
    final ok = await output.write(interleavedStereo);
    return ok && holds(token);
  }

  /// Ends [token]'s output (exact zero: the track is flushed). Does nothing
  /// when [token] is no longer the holder's: never stops another source.
  Future<void> release(int token) async {
    if (!holds(token)) return;
    _token++;
    _holder = null;
    onActive(false);
    await output.stop();
  }

  /// Stops whoever holds the output (Stop on every screen, app closed).
  Future<void> stopAll([String? reason]) async {
    final old = _holder;
    _token++;
    _holder = null;
    old?.outputLost(reason);
    onActive(false);
    await output.stop();
  }

  /// The reason shown for an Android stop event, or null for events that do
  /// not stop output.
  static String? stopReason(OutputEvent e) => switch (e) {
    OutputEvent.focusLoss => 'Stopped: another app took the audio focus.',
    OutputEvent.deviceChange => 'Stopped: the audio output device changed.',
    OutputEvent.noisy => 'Stopped: audio output disconnected.',
    OutputEvent.notificationStop => 'Stopped from the notification.',
    OutputEvent.screenOff => 'Stopped: the screen was turned off.',
    OutputEvent.fileOpened => null,
  };

  /// The message for a refused start.
  static String startMessage(StartResult r) => switch (r) {
    StartResult.noFocus =>
      'Another app has the audio focus. Close it and try again.',
    StartResult.notArmed => 'Not armed.',
    StartResult.ok => '',
  };

  /// Last Android stop event's reason (the arm controller disarms with it).
  final StreamController<String> _stops = StreamController.broadcast(
    sync: true,
  );

  /// Stop events, after the holder was told (reason text).
  Stream<String> get stops => _stops.stream;

  void _onEvent(OutputEvent e) {
    final why = stopReason(e);
    if (why == null) return;
    // The native side has already silenced the track.
    final old = _holder;
    _token++;
    _holder = null;
    old?.outputLost(why);
    onActive(false);
    _stops.add(why);
  }

  void dispose() {
    unawaited(_events.cancel());
    unawaited(_stops.close());
  }
}

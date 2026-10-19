/// What live mode and the generator share (review 2026-10-19 §4, M12): a
/// realtime synth fed to the low-latency output in 10 ms chunks, claiming
/// the one output from [OutputSession], polled 10 times a second for the
/// display.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../player/player_controller.dart';
import 'arm_controller.dart';
import 'audio_output.dart';
import 'output_session.dart';

abstract class RealtimeSource<S> extends ChangeNotifier
    implements OutputClient {
  /// 10 ms at 48 kHz: one platform write per chunk.
  static const int chunkFrames = 480;
  static const Duration pollInterval = Duration(milliseconds: 100);

  final AudioOutput output;
  final ArmController arm;

  /// Rate, polarity and lead-in come from the player's output settings.
  final PlayerController player;

  RealtimeSource({
    required this.output,
    required this.arm,
    required this.player,
  });

  S? _synth;

  /// The running synth, or null when stopped.
  @protected
  S? get synth => _synth;

  int _session = 0;
  int? _out;
  bool _starting = false;
  Timer? _poll;
  int _polls = 0;

  bool get running => _synth != null;

  /// A message for the user (refused start, stop reason), or null.
  String? message;

  /// Output delay, refreshed while running (app buffer and, when the phone
  /// reports it, the whole path to the output device).
  ({double buffered, double? total})? delay;

  /// A new synth for a start at [rate].
  @protected
  S createSynth(int rate);

  /// The next chunk of interleaved stereo frames.
  @protected
  Float32List render(S synth, int frames);

  /// Copies the synth's display state (about 10 times a second) and tells
  /// the page.
  @protected
  void poll(S synth);

  /// Clears display state when output stops.
  @protected
  void clearDisplay() {}

  /// Starts output; [blocker] is shown instead when set. Returns true when
  /// running.
  @protected
  Future<bool> startOutput({
    required String notArmedText,
    String? blocker,
  }) async {
    if (running || _starting) return running;
    if (!arm.armed || blocker != null) {
      message = blocker ?? notArmedText;
      notifyListeners();
      return false;
    }
    // Takes the output before any await: the player or the other realtime
    // source stops at once (only one source outputs at a time).
    final token = arm.session.claim(this);
    _out = token;
    _starting = true;
    final rate = player.sampleRate ?? await output.nativeSampleRate();
    final r = await arm.session.start(token, rate, lowLatency: true);
    // Overtaken while starting (Stop, Disarm, another source).
    if (_out != token || r == null) return false;
    _starting = false;
    if (r != StartResult.ok) {
      _out = null;
      message = OutputSession.startMessage(r);
      notifyListeners();
      return false;
    }
    final s = createSynth(rate);
    _synth = s;
    message = null;
    final session = ++_session;
    _poll?.cancel();
    _poll = Timer.periodic(pollInterval, (_) => _update());
    notifyListeners();
    unawaited(_feed(session, token, s));
    return true;
  }

  Future<void> _feed(int session, int token, S s) async {
    while (session == _session) {
      if (!arm.armed) {
        await stop(reason: arm.disarmReason);
        return;
      }
      final ok = await arm.session.write(token, render(s, chunkFrames));
      if (!ok) {
        if (session == _session) await stop();
        return;
      }
    }
  }

  void _update() {
    final s = _synth;
    if (s == null) return;
    if (_polls++ % 5 == 0) {
      unawaited(output.delay().then((d) => delay = d));
    }
    poll(s);
  }

  /// Stops at once (exact zero: the track is flushed).
  Future<void> stop({String? reason}) async {
    final token = _out;
    if (token == null && _synth == null && _poll == null) return;
    _drop();
    if (reason != null) message = reason;
    notifyListeners();
    if (token != null) await arm.session.release(token);
  }

  void _drop() {
    _session++;
    _out = null;
    _starting = false;
    _poll?.cancel();
    _poll = null;
    _synth = null;
    delay = null;
    clearDisplay();
  }

  /// Another source started, an Android stop event (the session disarms)
  /// or Stop everywhere.
  @override
  void outputLost(String? reason) {
    _drop();
    if (reason != null) message = reason;
    notifyListeners();
  }

  @override
  void dispose() {
    _drop();
    super.dispose();
  }
}

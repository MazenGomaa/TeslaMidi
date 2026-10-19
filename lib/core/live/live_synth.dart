/// Live mode (M3): MIDI notes as they arrive → voices → bursts → the same
/// merge rule, safety engine and pulse renderer as files, rendered in small
/// chunks. Pure Dart, so it is unit-tested like the file path.
///
/// Time is the output sample clock. A message takes effect at the start of
/// the next chunk. The first [leadIn] seconds (at least [startSilence]) are
/// exact zero (every
/// start begins with silence and full buckets, safety-engine.md §4).
library;

import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';

import '../profile/profile.dart';
import '../render/pulse_renderer.dart';
import '../safety/lead_in.dart';
import '../safety/safety_engine.dart';
import '../safety/safety_settings.dart';
import '../synth/music_settings.dart';
import '../synth/note_mapper.dart';
import '../synth/voice_choice.dart';
import 'midi_stream.dart';

class _Held implements HeldNote {
  @override
  final int id;
  @override
  final int channel;
  @override
  final int note; // after the channel octave
  final int key; // the key as played (for note-off)
  final int velocity;
  @override
  final double start;

  /// Released while the sustain pedal was down: sounds until pedal up.
  bool released = false;
  _Held(this.id, this.channel, this.note, this.key, this.velocity, this.start);
}

class _Voice {
  double frequency;

  /// Next burst = anchor + count / frequency: no accumulated rounding, and
  /// the same arithmetic as the file generator.
  double anchor;
  int count = 0;
  double density = 1.0;
  _Voice(this.frequency, this.anchor);

  double get next => anchor + count / frequency;

  /// Takes over [old]'s pending phase (no double pulse at a note change).
  _Voice.continuing(_Voice old, double t, this.frequency)
    : anchor = t + (old.next - t) * old.frequency / frequency;

  void retune(double t, double f) {
    if (f == frequency) return;
    anchor = t + (next - t) * frequency / f;
    count = 0;
    frequency = f;
  }
}

/// A sounding note for the display: written note and the played Hz.
typedef SoundingNote = ({int note, int channel, double frequency});

class LiveSynth {
  final int sampleRate;

  /// Exact zero at the start (≥ [startSilence], Output setting).
  final double leadIn;

  Profile _profile;
  late SafetySettings _safety;
  late SafetyEngine _engine;
  late PulseRenderer _renderer;
  OutputPolarity _polarity;

  /// Counters since start (kept across profile changes).
  final SafetyCounters counters = SafetyCounters();

  int _frame = 0;

  /// Last arpeggio step already applied (whole steps of playback time).
  int _arpeggioDone = -1;
  int _id = 0;
  final List<_Held> _held = [];
  final List<bool> _sustain = List.filled(16, false);
  final List<int> _bend = List.filled(16, 0);
  final Map<_Held, _Voice> _voices = {};
  final List<_Voice> _freed = [];

  /// Accepted pulses still needed for rendering (a pulse can spill into the
  /// next chunk), each with the renderer it started with: a profile or
  /// polarity change never re-shapes a pulse that is still sounding (review
  /// H3). Plus the pulse times of the last second for the meter.
  final List<({double time, PulseRenderer renderer})> _recent = [];
  final Queue<double> _lastSecond = Queue();

  /// The last [logSize] safety decisions (raw event log).
  static const int logSize = 200;
  final Queue<({double time, Verdict verdict})> log = Queue();

  LiveSynth(
    Profile profile,
    this.sampleRate, {
    OutputPolarity polarity = OutputPolarity.normal,
    double leadIn = startSilence,
  }) : leadIn = clampLeadIn(leadIn),
       _profile = profile,
       _polarity = polarity {
    _safety = profile.effectiveSafety().settings;
    _engine = SafetyEngine(_safety);
    _renderer = PulseRenderer(profile.shape, sampleRate, polarity: polarity);
  }

  Profile get profile => _profile;
  MusicSettings get _music => _profile.music;

  /// Output time of the next chunk's first sample.
  double get now => _frame / sampleRate;
  double get _t => math.max(now, leadIn);

  /// Accepted pulses in the last second (the BPS meter).
  int get bps => _lastSecond.length;

  /// Notes holding a voice now (for the readout and the keyboard).
  List<SoundingNote> get sounding => [
    for (final e in _voices.entries)
      (note: e.key.note, channel: e.key.channel, frequency: e.value.frequency),
  ];

  /// Keys currently down or sustained (for the on-screen keyboard).
  Set<int> get heldKeys => {for (final h in _held) h.key};

  // ---- input ----

  void handle(LiveMidiMessage m) {
    switch (m) {
      case LiveNoteOn():
        noteOn(m.channel, m.note, m.velocity);
      case LiveNoteOff():
        noteOff(m.channel, m.note);
      case LiveControl(controller: 64):
        sustain(m.channel, m.value >= 64);
      case LiveControl(controller: 120 || 123):
        allNotesOff(); // all sound off / all notes off
      case LiveControl():
        break;
      case LivePitchBend():
        pitchBend(m.channel, m.value);
    }
  }

  void noteOn(int channel, int key, int velocity) {
    if (!_music.audible(channel) || _music.levelOf(channel) <= 0) return;
    // Re-striking the same key ends the previous instance (no doubled voice).
    _held.removeWhere((h) => h.channel == channel && h.key == key);
    final note = (key + 12 * _music.octaveOf(channel)).clamp(0, 127);
    _held.add(_Held(_id++, channel, note, key, velocity, _t));
    _allocate();
  }

  void noteOff(int channel, int key) {
    for (final h in _held.where((h) => h.channel == channel && h.key == key)) {
      if (_sustain[channel]) {
        h.released = true;
      }
    }
    if (!_sustain[channel]) {
      _held.removeWhere((h) => h.channel == channel && h.key == key);
    }
    _allocate();
  }

  void sustain(int channel, bool down) {
    _sustain[channel] = down;
    if (!down) {
      _held.removeWhere((h) => h.channel == channel && h.released);
      _allocate();
    }
  }

  void pitchBend(int channel, int value) {
    _bend[channel] = value.clamp(-8192, 8191);
    if (!_music.pitchBend) return;
    for (final e in _voices.entries) {
      final f = _frequency(e.key);
      if (e.key.channel == channel && f != null) e.value.retune(_t, f);
    }
  }

  /// Silences every note (Stop, panic). The pedal is released too.
  void allNotesOff() {
    _held.clear();
    _sustain.fillRange(0, 16, false);
    _voices.clear();
    _freed.clear();
  }

  /// A new profile applies at once: the safety state carries over, so no
  /// burst can follow the change (same rule as the file player).
  void setProfile(Profile p) {
    final next = p.effectiveSafety().settings;
    _engine = SafetyEngine.restore(next, _engine.handover(next, _t));
    _safety = next;
    _profile = p;
    _renderer = PulseRenderer(p.shape, sampleRate, polarity: _polarity);
    _allocate();
    // Held notes follow the new transpose / range at once (they kept the
    // old pitch before).
    final t = _t;
    for (final e in _voices.entries) {
      final f = _frequency(e.key);
      if (f != null) e.value.retune(t, f);
    }
  }

  set polarity(OutputPolarity p) {
    _polarity = p;
    _renderer = PulseRenderer(_profile.shape, sampleRate, polarity: p);
  }

  // ---- voices ----

  /// Every note plays at its own pitch (never folded or dropped; the
  /// safety limit thins high notes).
  double? _frequency(_Held h) => noteFrequency(
    h.note,
    transpose: _music.transpose,
    bend: _music.pitchBend ? bendSemitones(_bend[h.channel], 2) : 0,
  );

  void _allocate([double? at]) {
    final t = at ?? _t;
    final eligible = _held.where((h) => _frequency(h) != null).toList();
    final chosen = chooseVoices(
      eligible,
      _music.polyphony,
      _music.priority,
      lead: _music.leadChannel,
      step: arpeggioStepAt(t),
    );
    _voices.removeWhere((h, v) {
      if (chosen.contains(h)) return false;
      _freed.add(v);
      return true;
    });
    _freed.removeWhere((v) => v.next < t);
    for (final h in chosen) {
      if (_voices.containsKey(h)) continue;
      final f = _frequency(h)!;
      _voices[h] = _freed.isEmpty
          ? _Voice(f, t) // first burst at note-on
          : _Voice.continuing(_freed.removeLast(), t, f);
    }
  }

  // ---- output ----

  /// Renders the next [frames] as interleaved stereo (mono on both).
  Float32List renderStereo(int frames) => monoToStereo(renderMono(frames));

  Float32List renderMono(int frames) {
    final t1 = (_frame + frames) / sampleRate;
    final bursts = <double>[];
    void emit(double until) {
      for (final e in _voices.entries) {
        final v = e.value;
        final share =
            (_music.velocity == VelocityMode.density
                ? e.key.velocity / 127
                : 1.0) *
            _music.levelOf(e.key.channel);
        while (v.next < until) {
          if (v.density >= 1) {
            bursts.add(v.next);
            v.density -= 1;
          }
          v.density += share;
          v.count++;
        }
      }
    }

    // Arpeggio with more notes than voices: the voices are chosen again on
    // every 30 ms step inside the chunk (same grid as the file path).
    // Counted in whole steps, so a boundary on a chunk edge is never
    // skipped (float equality at the edge).
    final lastStep = arpeggioStepAt(t1);
    if (_music.priority == VoicePriority.arpeggio &&
        _held.length > _music.polyphony) {
      const st = MusicSettings.arpeggioStep;
      final from = math.max(_arpeggioDone, arpeggioStepAt(leadIn)) + 1;
      for (var k = from; k <= lastStep; k++) {
        emit(k * st);
        _allocate(k * st);
      }
    }
    _arpeggioDone = lastStep;
    emit(t1);
    bursts.sort();
    // Same-sample bursts merge into one event (earliest time kept).
    int? lastSample;
    for (final b in bursts) {
      final s = (b * sampleRate).floor();
      if (s == lastSample) continue;
      lastSample = s;
      final verdict = _engine.offer(b);
      counters.count(verdict);
      log.add((time: b, verdict: verdict));
      if (log.length > logSize) log.removeFirst();
      if (verdict == Verdict.accepted) {
        _recent.add((time: b, renderer: _renderer));
        _lastSecond.add(b);
      }
    }
    final out = _renderPulses(frames);
    _frame += frames;
    // Keep only pulses that can still reach the next chunk.
    final margin = 1 / sampleRate;
    _recent.removeWhere((p) => p.time < now - p.renderer.shape.length - margin);
    while (_lastSecond.isNotEmpty && _lastSecond.first < now - 1) {
      _lastSecond.removeFirst();
    }
    return out;
  }

  /// Each run of pulses with the same renderer is rendered by it (the gap
  /// rule keeps pulses from overlapping).
  Float32List _renderPulses(int frames) {
    final first = _recent.isEmpty ? null : _recent.first.renderer;
    if (first == null || _recent.every((p) => identical(p.renderer, first))) {
      return (first ?? _renderer).render(
        [for (final p in _recent) p.time],
        _frame,
        frames,
      );
    }
    final out = Float32List(frames);
    var i = 0;
    while (i < _recent.length) {
      final r = _recent[i].renderer;
      final times = <double>[];
      while (i < _recent.length && identical(_recent[i].renderer, r)) {
        times.add(_recent[i].time);
        i++;
      }
      final part = r.render(times, _frame, frames);
      for (var n = 0; n < frames; n++) {
        if (part[n] != 0) out[n] = part[n];
      }
    }
    return out;
  }
}

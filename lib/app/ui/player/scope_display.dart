/// The scope-style display (docs/design.md §4–5): piano roll scrolling under
/// a fixed cyan play-head at 25 % width, the current note readout, and a
/// BPS strip with the limit line. The only animated element in the app.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../../core/midi/channel_info.dart';
import '../../../core/midi/midi_song.dart';
import '../../../core/song_render.dart';
import '../../../core/synth/burst_generator.dart';
import '../../../core/synth/music_settings.dart';
import '../theme.dart';

class ScopeDisplay extends StatefulWidget {
  final MidiSong? song;

  /// Song seconds per playback second (notes are drawn in playback time).
  final double tempo;
  final List<VoiceSegment> segments;
  final BpsGraph? graph;

  /// Playback seconds, and whether it is advancing.
  final double position;
  final bool playing;

  /// The music settings in use: which notes are audible (faded otherwise)
  /// and where a written note is drawn (transpose incl. the song's fit
  /// shift, plus the channel octave). Null: every note as written.
  final MusicSettings? music;

  /// Seconds shown across the width.
  final double window;

  /// Drag to seek (user 2026-10-18): start, the new position while
  /// dragging, release. Null: the display is not draggable.
  final VoidCallback? onScrubStart;
  final ValueChanged<double>? onScrub;
  final VoidCallback? onScrubEnd;

  /// True while the user drags (shows the time at the play-head).
  final bool scrubbing;

  /// Colour notes by file track instead of by channel.
  final bool colorByTrack;

  /// Long-press on a note (user 2026-10-19): the note under the finger.
  final ValueChanged<NoteSpan>? onNoteLongPress;

  const ScopeDisplay({
    super.key,
    required this.song,
    required this.tempo,
    required this.segments,
    required this.graph,
    required this.position,
    required this.playing,
    this.music,
    this.window = 6,
    this.onScrubStart,
    this.onScrub,
    this.onScrubEnd,
    this.scrubbing = false,
    this.colorByTrack = false,
    this.onNoteLongPress,
  });

  @override
  State<ScopeDisplay> createState() => _ScopeDisplayState();
}

class _ScopeDisplayState extends State<ScopeDisplay>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  Duration _now = Duration.zero;
  Duration _at = Duration.zero; // when [widget.position] was last updated
  double _lastPosition = 0;

  /// The shown position; the ticker moves it every frame. Only the painter,
  /// the readout and the scrub time listen to it (no rebuild per frame).
  final ValueNotifier<double> _pos = ValueNotifier(0);

  _RollData? _data;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((t) {
      _now = t;
      _pos.value = _shown;
    });
    _sync();
  }

  @override
  void didUpdateWidget(ScopeDisplay old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    if (widget.position != _lastPosition) {
      _lastPosition = widget.position;
      _at = _now;
    }
    if (widget.playing && !_ticker.isActive) {
      _ticker.start();
      _now = Duration.zero;
      _at = Duration.zero;
    } else if (!widget.playing && _ticker.isActive) {
      _ticker.stop();
    }
    _pos.value = _shown;
    final d = _data;
    if (d == null || !d.matches(widget.song, widget.segments, widget.music)) {
      _data = _RollData.build(widget.song, widget.segments, widget.music);
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _pos.dispose();
    super.dispose();
  }

  /// Between the player's 10 Hz updates the roll moves on smoothly; it is
  /// pulled back to the reported position at each update.
  double get _shown {
    if (!widget.playing) return widget.position;
    final dt = (_now - _at).inMicroseconds / 1e6;
    return widget.position + math.min(dt, 0.25);
  }

  double? _dragFrom; // position when the drag started
  double _dragDx = 0;

  @override
  Widget build(BuildContext context) {
    final draggable = widget.onScrub != null && widget.song != null;
    return LayoutBuilder(
      builder: (context, c) => GestureDetector(
        key: const Key('scopeDrag'),
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: !draggable
            ? null
            : (_) {
                _dragFrom = widget.position;
                _dragDx = 0;
                widget.onScrubStart?.call();
              },
        onHorizontalDragUpdate: !draggable
            ? null
            : (d) {
                _dragDx += d.delta.dx;
                // Dragging the notes left moves forward in the song.
                final t =
                    (_dragFrom ?? widget.position) -
                    _dragDx / c.maxWidth * widget.window;
                widget.onScrub?.call(t);
              },
        onHorizontalDragEnd: !draggable
            ? null
            : (_) {
                _dragFrom = null;
                widget.onScrubEnd?.call();
              },
        onHorizontalDragCancel: !draggable
            ? null
            : () {
                _dragFrom = null;
                widget.onScrubEnd?.call();
              },
        onLongPressStart: widget.onNoteLongPress == null
            ? null
            : (d) {
                final n = _noteAt(
                  d.localPosition,
                  Size(c.maxWidth, c.maxHeight),
                );
                if (n != null) widget.onNoteLongPress!(n);
              },
        child: _body(),
      ),
    );
  }

  /// The note drawn under [p] (same geometry as the painter), else the
  /// nearest note sounding at that time within two rows.
  NoteSpan? _noteAt(Offset p, Size size) {
    final song = widget.song;
    final d = _data;
    if (song == null || d == null || song.notes.isEmpty) return null;
    final rollHeight = size.height - _RollPainter.stripHeight;
    if (p.dy > rollHeight) return null;
    final t0 = _pos.value - widget.window * 0.25;
    final t = t0 + p.dx / size.width * widget.window;
    final rowH = rollHeight / (d.hi - d.lo + 1);
    final row = d.hi - (p.dy / rowH).floor();
    NoteSpan? best;
    var bestD = 3;
    for (var i = 0; i < song.notes.length; i++) {
      final n = song.notes[i];
      final a = n.start / widget.tempo, b = n.end / widget.tempo;
      if (a > t + 0.05) break; // sorted by start
      if (b < t - 0.05) continue;
      final dist = (d.shown[i] - row).abs();
      if (dist < bestD) {
        bestD = dist;
        best = n;
      }
    }
    return best;
  }

  Widget _body() {
    return Container(
      decoration: Tokens.displayBox,
      clipBehavior: Clip.antiAlias,
      // Repaints at 60 fps on its own layer: the rest of the page stays.
      child: RepaintBoundary(
        child: Stack(
          children: [
            Positioned.fill(
              child: CustomPaint(
                key: const Key('scope'),
                painter: _RollPainter(
                  data: _data!,
                  colorByTrack: widget.colorByTrack,
                  tempo: widget.tempo,
                  segments: widget.segments,
                  graph: widget.graph,
                  position: _pos,
                  window: widget.window,
                ),
              ),
            ),
            Positioned(
              left: 8,
              top: 6,
              child: ValueListenableBuilder<double>(
                valueListenable: _pos,
                builder: (_, pos, _) =>
                    _Readout(current: _current(widget.segments, pos)),
              ),
            ),
            if (widget.scrubbing)
              Positioned(
                right: 8,
                top: 6,
                child: ValueListenableBuilder<double>(
                  valueListenable: _pos,
                  builder: (_, pos, _) => Text(
                    _clock(pos),
                    key: const Key('scrubTime'),
                    style: const TextStyle(
                      color: Tokens.traceCyan,
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      fontFeatures: tabular,
                    ),
                  ),
                ),
              ),
            if (widget.song == null)
              const Center(
                child: Text(
                  'Open a MIDI file',
                  style: TextStyle(color: Tokens.legendDim, fontSize: 16),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Voiced notes sounding at [pos].
List<VoiceSegment> _current(List<VoiceSegment> segments, double pos) => [
  for (final s in segments)
    if (s.start <= pos && pos < s.end) s,
];

/// Per-song drawing data, rebuilt only when the song, the voiced notes or
/// the note-placing settings change (not per frame): where each note is
/// drawn, whether it is audible, the note range and the longest note (for
/// finding the first visible one by binary search).
class _RollData {
  final MidiSong? song;
  final List<VoiceSegment> segments;
  final int transpose;
  final List<int> octaves;
  final List<bool> audible;
  final Int16List shown;
  final int lo, hi;
  final double longestNote, longestSegment;

  _RollData._(
    this.song,
    this.segments,
    this.transpose,
    this.octaves,
    this.audible,
    this.shown,
    this.lo,
    this.hi,
    this.longestNote,
    this.longestSegment,
  );

  static List<int> _octaves(MusicSettings? m) => [
    for (var ch = 0; ch < 16; ch++) m?.octaveOf(ch) ?? 0,
  ];

  static List<bool> _audible(MidiSong? s, MusicSettings? m) => [
    for (final n in s?.notes ?? const <NoteSpan>[])
      m?.noteAudible(n.channel, n.track) ?? true,
  ];

  bool matches(MidiSong? s, List<VoiceSegment> seg, MusicSettings? m) =>
      identical(s, song) &&
      identical(seg, segments) &&
      (m?.transpose ?? 0) == transpose &&
      listEquals(_octaves(m), octaves) &&
      listEquals(_audible(s, m), audible);

  factory _RollData.build(
    MidiSong? s,
    List<VoiceSegment> segments,
    MusicSettings? m,
  ) {
    final transpose = m?.transpose ?? 0;
    final octaves = _octaves(m);
    final notes = s?.notes ?? const <NoteSpan>[];
    final shown = Int16List(notes.length);
    var lo = 127, hi = 0;
    var longest = 0.0;
    for (var i = 0; i < notes.length; i++) {
      final n = notes[i];
      final k = n.note + transpose + 12 * octaves[n.channel];
      shown[i] = k;
      lo = math.min(lo, k);
      hi = math.max(hi, k);
      longest = math.max(longest, n.end - n.start);
    }
    var longestSeg = 0.0;
    for (final seg in segments) {
      final k = _playedNote(seg);
      lo = math.min(lo, k);
      hi = math.max(hi, k);
      longestSeg = math.max(longestSeg, seg.end - seg.start);
    }
    return _RollData._(
      s,
      segments,
      transpose,
      octaves,
      _audible(s, m),
      shown,
      lo - 1,
      hi + 1,
      longest,
      longestSeg,
    );
  }
}

class _Readout extends StatelessWidget {
  final List<VoiceSegment> current;
  const _Readout({required this.current});

  @override
  Widget build(BuildContext context) {
    if (current.isEmpty) {
      return const Text(
        '–',
        key: Key('currentNote'),
        style: TextStyle(color: Tokens.legendDim, fontSize: 16),
      );
    }
    final lines = current.take(4).toList();
    return Column(
      key: const Key('currentNote'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (i, s) in lines.indexed)
          Text(
            '${noteName(_playedNote(s))}  ${s.frequency.toStringAsFixed(1)} Hz',
            style: TextStyle(
              color: i == 0 ? Tokens.traceYellow : Tokens.traceCyan,
              fontSize: 16,
              fontWeight: FontWeight.w600,
              fontFeatures: tabular,
            ),
          ),
      ],
    );
  }
}

/// The note actually played (after transpose and the song's fit), from its
/// Hz.
int _playedNote(VoiceSegment s) =>
    (69 + 12 * math.log(s.frequency / 440) / math.ln2).round();

class _RollPainter extends CustomPainter {
  final _RollData data;
  final bool colorByTrack;
  final double tempo;
  final List<VoiceSegment> segments;
  final BpsGraph? graph;
  final ValueListenable<double> position;
  final double window;

  _RollPainter({
    required this.data,
    required this.colorByTrack,
    required this.tempo,
    required this.segments,
    required this.graph,
    required this.position,
    required this.window,
  }) : super(repaint: position);

  static const double stripHeight = 36;

  /// First index whose start is ≥ [t] in a list sorted by start.
  static int _firstFrom(int length, double Function(int) startOf, double t) {
    var lo = 0, hi = length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (startOf(mid) < t) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final s = data.song;
    final pos = position.value;
    final rollHeight = size.height - stripHeight;
    final pxPerSec = size.width / window;
    final t0 = pos - window * 0.25; // play-head at 25 %
    double x(double t) => (t - t0) * pxPerSec;

    // Graticule: a faint line per second and per octave.
    final grid = Paint()
      ..color = Tokens.graticule
      ..strokeWidth = 1;
    for (var sec = t0.ceilToDouble(); sec < t0 + window; sec++) {
      canvas.drawLine(Offset(x(sec), 0), Offset(x(sec), rollHeight), grid);
    }

    if (s != null && s.notes.isNotEmpty) {
      final lo = data.lo, hi = data.hi;
      final rowH = rollHeight / (hi - lo + 1);
      double y(int note) => (hi - note) * rowH;
      for (var c = (lo ~/ 12 + 1) * 12; c <= hi; c += 12) {
        canvas.drawLine(Offset(0, y(c)), Offset(size.width, y(c)), grid);
      }
      final h = math.max(2.0, rowH - 1);
      final tEnd = t0 + window;

      // Every note, faded (muted channels fainter still). Notes are sorted
      // by start: start from the first that can still be visible.
      final fill = Paint();
      final notes = s.notes;
      for (
        var i = _firstFrom(
          notes.length,
          (i) => notes[i].start / tempo,
          t0 - data.longestNote / tempo,
        );
        i < notes.length;
        i++
      ) {
        final n = notes[i];
        final a = n.start / tempo, b = n.end / tempo;
        if (b < t0) continue;
        if (a > tEnd) break;
        final col = colorByTrack
            ? Tokens.track(n.track)
            : Tokens.channel(n.channel);
        fill.color = data.audible[i]
            ? Tokens.faded(col)
            : col.withValues(alpha: 0.12);
        canvas.drawRect(
          Rect.fromLTWH(
            x(a),
            y(data.shown[i]),
            math.max(1, (b - a) * pxPerSec),
            h,
          ),
          fill,
        );
      }
      // Notes that got a voice: solid, at the pitch actually played.
      for (
        var i = _firstFrom(
          segments.length,
          (i) => segments[i].start,
          t0 - data.longestSegment,
        );
        i < segments.length;
        i++
      ) {
        final seg = segments[i];
        if (seg.end < t0) continue;
        if (seg.start > tEnd) break;
        fill.color = colorByTrack
            ? Tokens.track(seg.track)
            : Tokens.channel(seg.channel);
        canvas.drawRect(
          Rect.fromLTWH(
            x(seg.start),
            y(_playedNote(seg)),
            math.max(1, (seg.end - seg.start) * pxPerSec),
            h,
          ),
          fill,
        );
      }
    }

    // BPS strip: yellow bars, red where pulses were dropped, limit line.
    final g = graph;
    final top = rollHeight;
    canvas.drawLine(
      Offset(0, top),
      Offset(size.width, top),
      Paint()..color = Tokens.displayFrame,
    );
    if (g != null && g.length > 0) {
      final maxBps = math.max(g.limitBps * 1.15, 1.0);
      double by(double bps) =>
          size.height - 2 - (bps / maxBps) * (stripHeight - 6);
      final bar = Paint();
      final first = math.max(0, (t0 / g.binSeconds).floor());
      final last = math.min(
        g.length - 1,
        ((t0 + window) / g.binSeconds).ceil(),
      );
      for (var i = first; i <= last; i++) {
        final xa = x(i * g.binSeconds), xb = x((i + 1) * g.binSeconds);
        bar.color = g.dropped[i] > 0 ? Tokens.stopRed : Tokens.traceYellow;
        canvas.drawRect(
          Rect.fromLTRB(xa + 0.5, by(g.bpsAt(i)), xb - 0.5, size.height - 2),
          bar,
        );
      }
      final limitY = by(g.limitBps);
      final dash = Paint()
        ..color = Tokens.legendDim
        ..strokeWidth = 1;
      for (var dx = 0.0; dx < size.width; dx += 8) {
        canvas.drawLine(Offset(dx, limitY), Offset(dx + 4, limitY), dash);
      }
    }

    // Play-head.
    final px = x(pos);
    canvas.drawLine(
      Offset(px, 0),
      Offset(px, size.height),
      Paint()
        ..color = Tokens.traceCyan
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(_RollPainter old) =>
      !identical(old.data, data) ||
      old.colorByTrack != colorByTrack ||
      old.position != position ||
      old.segments != segments ||
      old.graph != graph ||
      old.tempo != tempo ||
      old.window != window;
}

String _clock(double s) {
  final m = s ~/ 60;
  final sec = s - m * 60;
  return '$m:${sec.toStringAsFixed(1).padLeft(4, '0')}';
}

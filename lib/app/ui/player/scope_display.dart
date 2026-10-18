/// The scope-style display (docs/design.md §4–5): piano roll scrolling under
/// a fixed cyan play-head at 25 % width, the current note readout, and a
/// BPS strip with the limit line. The only animated element in the app.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../../core/midi/channel_info.dart';
import '../../../core/midi/midi_song.dart';
import '../../../core/song_render.dart';
import '../../../core/synth/burst_generator.dart';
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
  final bool Function(int channel, int track) audible;

  /// Where a written note is drawn: after transpose, the song's fit shift
  /// and the channel octave (so a whole-song shift moves everything).
  final int Function(int channel, int note) shownNote;

  /// Seconds shown across the width.
  final double window;

  /// Drag to seek (user 2026-10-18): start, the new position while
  /// dragging, release. Null: the display is not draggable.
  final VoidCallback? onScrubStart;
  final ValueChanged<double>? onScrub;
  final VoidCallback? onScrubEnd;

  /// True while the user drags (shows the time at the play-head).
  final bool scrubbing;

  const ScopeDisplay({
    super.key,
    required this.song,
    required this.tempo,
    required this.segments,
    required this.graph,
    required this.position,
    required this.playing,
    required this.audible,
    this.shownNote = _asWritten,
    this.window = 6,
    this.onScrubStart,
    this.onScrub,
    this.onScrubEnd,
    this.scrubbing = false,
  });

  static int _asWritten(int channel, int note) => note;

  @override
  State<ScopeDisplay> createState() => _ScopeDisplayState();
}

class _ScopeDisplayState extends State<ScopeDisplay>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  Duration _now = Duration.zero;
  Duration _at = Duration.zero; // when [widget.position] was last updated
  double _lastPosition = 0;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((t) => setState(() => _now = t));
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
  }

  @override
  void dispose() {
    _ticker.dispose();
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
    final pos = _shown;
    final current = [
      for (final s in widget.segments)
        if (s.start <= pos && pos < s.end) s,
    ];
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
        child: _body(pos, current),
      ),
    );
  }

  Widget _body(double pos, List<VoiceSegment> current) {
    return Container(
      decoration: BoxDecoration(
        color: Tokens.display,
        borderRadius: BorderRadius.circular(Tokens.displayRadius),
        border: Border.all(color: Tokens.displayFrame),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          Positioned.fill(
            child: CustomPaint(
              key: const Key('scope'),
              painter: _RollPainter(
                song: widget.song,
                tempo: widget.tempo,
                segments: widget.segments,
                graph: widget.graph,
                position: pos,
                window: widget.window,
                audible: widget.audible,
                shownNote: widget.shownNote,
              ),
            ),
          ),
          Positioned(left: 8, top: 6, child: _Readout(current: current)),
          if (widget.scrubbing)
            Positioned(
              right: 8,
              top: 6,
              child: Text(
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
          if (widget.song == null)
            const Center(
              child: Text(
                'Open a MIDI file',
                style: TextStyle(color: Tokens.legendDim, fontSize: 16),
              ),
            ),
        ],
      ),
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

/// The note actually played (after transpose and folding), from its Hz.
int _playedNote(VoiceSegment s) =>
    (69 + 12 * math.log(s.frequency / 440) / math.ln2).round();

class _RollPainter extends CustomPainter {
  final MidiSong? song;
  final double tempo;
  final List<VoiceSegment> segments;
  final BpsGraph? graph;
  final double position;
  final double window;
  final bool Function(int channel, int track) audible;
  final int Function(int channel, int note) shownNote;

  _RollPainter({
    required this.song,
    required this.tempo,
    required this.segments,
    required this.graph,
    required this.position,
    required this.window,
    required this.audible,
    required this.shownNote,
  });

  static const double stripHeight = 36;

  @override
  void paint(Canvas canvas, Size size) {
    final s = song;
    final rollHeight = size.height - stripHeight;
    final pxPerSec = size.width / window;
    final t0 = position - window * 0.25; // play-head at 25 %
    double x(double t) => (t - t0) * pxPerSec;

    // Graticule: a faint line per second and per octave.
    final grid = Paint()
      ..color = Tokens.graticule
      ..strokeWidth = 1;
    for (var sec = t0.ceilToDouble(); sec < t0 + window; sec++) {
      canvas.drawLine(Offset(x(sec), 0), Offset(x(sec), rollHeight), grid);
    }

    if (s != null && s.notes.isNotEmpty) {
      var lo = 127, hi = 0;
      for (final n in s.notes) {
        final k = shownNote(n.channel, n.note);
        lo = math.min(lo, k);
        hi = math.max(hi, k);
      }
      for (final seg in segments) {
        final k = _playedNote(seg);
        lo = math.min(lo, k);
        hi = math.max(hi, k);
      }
      lo -= 1;
      hi += 1;
      final rowH = rollHeight / (hi - lo + 1);
      double y(int note) => (hi - note) * rowH;
      for (var c = (lo ~/ 12 + 1) * 12; c <= hi; c += 12) {
        canvas.drawLine(Offset(0, y(c)), Offset(size.width, y(c)), grid);
      }
      final h = math.max(2.0, rowH - 1);
      final tEnd = t0 + window;

      // Every note, faded (muted channels fainter still).
      final fill = Paint();
      for (final n in s.notes) {
        final a = n.start / tempo, b = n.end / tempo;
        if (b < t0) continue;
        if (a > tEnd) break; // sorted by start
        final col = Tokens.channel(n.channel);
        fill.color = audible(n.channel, n.track)
            ? Tokens.faded(col)
            : col.withValues(alpha: 0.12);
        canvas.drawRect(
          Rect.fromLTWH(
            x(a),
            y(shownNote(n.channel, n.note)),
            math.max(1, (b - a) * pxPerSec),
            h,
          ),
          fill,
        );
      }
      // Notes that got a voice: solid, at the pitch actually played (a
      // folded note shows where it sounds).
      for (final seg in segments) {
        if (seg.end < t0) continue;
        if (seg.start > tEnd) break; // sorted by start
        fill.color = Tokens.channel(seg.channel);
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
    final px = x(position);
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
      old.position != position ||
      old.song != song ||
      old.segments != segments ||
      old.graph != graph ||
      old.tempo != tempo ||
      old.shownNote != shownNote;
}

String _clock(double s) {
  final m = s ~/ 60;
  final sec = s - m * 60;
  return '$m:${sec.toStringAsFixed(1).padLeft(4, '0')}';
}

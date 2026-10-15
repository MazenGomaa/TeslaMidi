/// On-screen keyboard (screens.md §3): two octaves drawn like keys on a
/// panel, multi-touch, sliding between keys. Keys that hold a voice are
/// trace yellow; other held keys are light grey.
library;

import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart';

import '../theme.dart';

class PianoKeyboard extends StatefulWidget {
  /// MIDI note of the leftmost C.
  final int base;
  final int octaves;
  final Set<int> held;
  final Set<int> sounding;
  final ValueChanged<int> onDown;
  final ValueChanged<int> onUp;

  const PianoKeyboard({
    super.key,
    required this.base,
    required this.onDown,
    required this.onUp,
    this.octaves = 2,
    this.held = const {},
    this.sounding = const {},
  });

  @override
  State<PianoKeyboard> createState() => _PianoKeyboardState();
}

const _whiteSteps = [0, 2, 4, 5, 7, 9, 11];
const _blackAfterWhite = {
  0: 1,
  1: 3,
  3: 6,
  4: 8,
  5: 10,
}; // white idx → semitone

class _PianoKeyboardState extends State<PianoKeyboard> {
  final Map<int, int> _pointers = {}; // pointer → note

  int get _whites => widget.octaves * 7 + 1; // ends on a C

  /// The note under [p] in a keyboard of [size].
  int _noteAt(Offset p, Size size) {
    final w = size.width / _whites;
    final whiteIdx = (p.dx / w).floor().clamp(0, _whites - 1);
    if (p.dy < size.height * 0.6) {
      // Black keys sit across the boundary after some white keys.
      for (final cand in [whiteIdx, whiteIdx - 1]) {
        if (cand < 0 || cand >= _whites - 1) continue;
        final semi = _blackAfterWhite[cand % 7];
        if (semi == null) continue;
        final centre = (cand + 1) * w;
        if ((p.dx - centre).abs() < w * 0.32) {
          return widget.base + 12 * (cand ~/ 7) + semi;
        }
      }
    }
    return widget.base + 12 * (whiteIdx ~/ 7) + _whiteSteps[whiteIdx % 7];
  }

  void _down(PointerEvent e, Size size) {
    final n = _noteAt(e.localPosition, size);
    _pointers[e.pointer] = n;
    widget.onDown(n);
  }

  void _move(PointerEvent e, Size size) {
    final n = _noteAt(e.localPosition, size);
    final old = _pointers[e.pointer];
    if (old == null || old == n) return;
    _pointers[e.pointer] = n;
    if (!_pointers.values.any((x) => x == old)) widget.onUp(old);
    widget.onDown(n);
  }

  void _up(PointerEvent e) {
    final old = _pointers.remove(e.pointer);
    if (old != null && !_pointers.values.any((x) => x == old)) {
      widget.onUp(old);
    }
  }

  @override
  void didUpdateWidget(PianoKeyboard old) {
    super.didUpdateWidget(old);
    if (old.base != widget.base) {
      // Octave changed: release what the old layout was holding.
      for (final n in _pointers.values.toSet()) {
        widget.onUp(n);
      }
      _pointers.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        final size = Size(c.maxWidth, c.maxHeight);
        return Listener(
          key: const Key('keyboard'),
          onPointerDown: (e) => _down(e, size),
          onPointerMove: (e) => _move(e, size),
          onPointerUp: _up,
          onPointerCancel: _up,
          child: CustomPaint(
            size: size,
            painter: _KeysPainter(
              base: widget.base,
              whites: _whites,
              held: widget.held,
              sounding: widget.sounding,
            ),
          ),
        );
      },
    );
  }
}

class _KeysPainter extends CustomPainter {
  final int base;
  final int whites;
  final Set<int> held;
  final Set<int> sounding;
  _KeysPainter({
    required this.base,
    required this.whites,
    required this.held,
    required this.sounding,
  });

  Color _fill(int note, Color normal) => sounding.contains(note)
      ? Tokens.traceYellow
      : (held.contains(note) ? Tokens.legendDim : normal);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width / whites;
    final border = Paint()
      ..color = Tokens.panel
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    final fill = Paint();
    final label = TextPainter(textDirection: TextDirection.ltr);
    for (var i = 0; i < whites; i++) {
      final note = base + 12 * (i ~/ 7) + _whiteSteps[i % 7];
      final r = RRect.fromRectAndCorners(
        Rect.fromLTWH(i * w, 0, w, size.height),
        bottomLeft: const Radius.circular(4),
        bottomRight: const Radius.circular(4),
      );
      fill.color = _fill(note, Tokens.legend);
      canvas
        ..drawRRect(r, fill)
        ..drawRRect(r, border);
      if (i % 7 == 0) {
        label
          ..text = TextSpan(
            text: 'C${note ~/ 12 - 1}',
            style: const TextStyle(
              color: Tokens.panel,
              fontSize: 11,
              fontFamily: 'BarlowSemiCondensed',
            ),
          )
          ..layout();
        label.paint(
          canvas,
          Offset(i * w + (w - label.width) / 2, size.height - 18),
        );
      }
    }
    for (var i = 0; i < whites - 1; i++) {
      final semi = _blackAfterWhite[i % 7];
      if (semi == null) continue;
      final note = base + 12 * (i ~/ 7) + semi;
      final bw = w * 0.62;
      fill.color = _fill(note, Tokens.display);
      canvas.drawRRect(
        RRect.fromRectAndCorners(
          Rect.fromLTWH((i + 1) * w - bw / 2, 0, bw, size.height * 0.6),
          bottomLeft: const Radius.circular(3),
          bottomRight: const Radius.circular(3),
        ),
        fill,
      );
    }
  }

  @override
  bool shouldRepaint(_KeysPainter old) =>
      old.base != base ||
      !setEquals(old.held, held) ||
      !setEquals(old.sounding, sounding);
}

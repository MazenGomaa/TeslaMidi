/// On-screen keyboard (screens.md §3): two octaves drawn like keys on a
/// panel with piano proportions (one row per octave when the area is tall),
/// multi-touch, sliding between keys. Keys that hold a voice are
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

/// Black key width and length as fractions of a white key (real piano
/// ≈ 13.7/23.5 mm wide, 95/150 mm long).
const _blackWidth = 0.58;
const _blackLength = 0.63;

/// One row of keys: [whites] white keys starting on the C at [base], drawn
/// in [rect].
class KeyRow {
  final int base;
  final int whites;
  final Rect rect;
  const KeyRow(this.base, this.whites, this.rect);
  double get whiteWidth => rect.width / whites;
}

/// White key length / width, close to a real piano (≈ 150 mm × 23 mm is
/// 6.5; a bit shorter here so a phone screen fits two rows).
const keyAspect = 5.5;

/// Gap between stacked rows.
const _rowGap = 8.0;

/// Splits the keyboard into rows that keep piano-like key proportions. In a
/// tall area (phone portrait) each octave gets its own row, higher octave on
/// top, so keys are twice as wide instead of long thin strips. Rows are
/// never taller than [keyAspect] × the white-key width; spare height stays
/// empty above the keys.
List<KeyRow> keyboardRows(int base, int octaves, Size size) {
  final stacked = octaves > 1 && size.height > size.width * 0.75;
  final count = stacked ? octaves : 1;
  final whites = stacked ? 8 : octaves * 7 + 1; // each row ends on a C
  final w = size.width / whites;
  final fit = (size.height - _rowGap * (count - 1)) / count;
  final h = fit < w * keyAspect ? fit : w * keyAspect;
  final total = h * count + _rowGap * (count - 1);
  final top = size.height - total;
  return [
    for (var r = 0; r < count; r++)
      KeyRow(
        stacked ? base + 12 * (count - 1 - r) : base,
        whites,
        Rect.fromLTWH(0, top + r * (h + _rowGap), size.width, h),
      ),
  ];
}

class _PianoKeyboardState extends State<PianoKeyboard> {
  final Map<int, int> _pointers = {}; // pointer → note

  /// The note under [p] in a keyboard of [size], or null between rows.
  int? _noteAt(Offset p, Size size) {
    final rows = keyboardRows(widget.base, widget.octaves, size);
    KeyRow? row;
    for (final r in rows) {
      if (p.dy >= r.rect.top && p.dy < r.rect.bottom) row = r;
    }
    if (row == null) return null;
    final w = row.whiteWidth;
    final local = p - row.rect.topLeft;
    final whiteIdx = (local.dx / w).floor().clamp(0, row.whites - 1);
    if (local.dy < row.rect.height * _blackLength) {
      // Black keys sit across the boundary after some white keys.
      for (final cand in [whiteIdx, whiteIdx - 1]) {
        if (cand < 0 || cand >= row.whites - 1) continue;
        final semi = _blackAfterWhite[cand % 7];
        if (semi == null) continue;
        final centre = (cand + 1) * w;
        if ((local.dx - centre).abs() < w * _blackWidth / 2) {
          return row.base + 12 * (cand ~/ 7) + semi;
        }
      }
    }
    return row.base + 12 * (whiteIdx ~/ 7) + _whiteSteps[whiteIdx % 7];
  }

  void _down(PointerEvent e, Size size) {
    final n = _noteAt(e.localPosition, size);
    if (n == null) return;
    _pointers[e.pointer] = n;
    widget.onDown(n);
  }

  void _move(PointerEvent e, Size size) {
    final n = _noteAt(e.localPosition, size);
    final old = _pointers[e.pointer];
    if (old == n) return;
    if (old != null) {
      _pointers.remove(e.pointer);
      if (!_pointers.values.any((x) => x == old)) widget.onUp(old);
    }
    if (n != null) {
      _pointers[e.pointer] = n;
      widget.onDown(n);
    }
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
      // Octave changed: release what the old layout was holding. After
      // this frame: onUp notifies listeners, which must not happen during
      // build (review M11).
      final held = _pointers.values.toSet();
      _pointers.clear();
      final onUp = widget.onUp;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        for (final n in held) {
          onUp(n);
        }
      });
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
              rows: keyboardRows(widget.base, widget.octaves, size),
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
  final List<KeyRow> rows;
  final Set<int> held;
  final Set<int> sounding;
  _KeysPainter({
    required this.rows,
    required this.held,
    required this.sounding,
  });

  Color _fill(int note, Color normal) => sounding.contains(note)
      ? Tokens.traceYellow
      : (held.contains(note) ? Tokens.legendDim : normal);

  @override
  void paint(Canvas canvas, Size size) {
    for (final row in rows) {
      _paintRow(canvas, row);
    }
  }

  void _paintRow(Canvas canvas, KeyRow row) {
    final w = row.whiteWidth;
    final r0 = row.rect;
    final border = Paint()
      ..color = Tokens.panel
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    final fill = Paint();
    final label = TextPainter(textDirection: TextDirection.ltr);
    for (var i = 0; i < row.whites; i++) {
      final note = row.base + 12 * (i ~/ 7) + _whiteSteps[i % 7];
      final r = RRect.fromRectAndCorners(
        Rect.fromLTWH(r0.left + i * w, r0.top, w, r0.height),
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
          Offset(r0.left + i * w + (w - label.width) / 2, r0.bottom - 18),
        );
      }
    }
    label.dispose();
    for (var i = 0; i < row.whites - 1; i++) {
      final semi = _blackAfterWhite[i % 7];
      if (semi == null) continue;
      final note = row.base + 12 * (i ~/ 7) + semi;
      final bw = w * _blackWidth;
      fill.color = _fill(note, Tokens.display);
      canvas.drawRRect(
        RRect.fromRectAndCorners(
          Rect.fromLTWH(
            r0.left + (i + 1) * w - bw / 2,
            r0.top,
            bw,
            r0.height * _blackLength,
          ),
          bottomLeft: const Radius.circular(3),
          bottomRight: const Radius.circular(3),
        ),
        fill,
      );
    }
  }

  @override
  bool shouldRepaint(_KeysPainter old) =>
      old.rows.length != rows.length ||
      old.rows.first.base != rows.first.base ||
      old.rows.first.rect != rows.first.rect ||
      !setEquals(old.held, held) ||
      !setEquals(old.sounding, sounding);
}

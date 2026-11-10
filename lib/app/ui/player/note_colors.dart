/// One colour per part (M16, user 2026-10-23): the same colour on the part's
/// card in Song settings, on the display and in the long-press sheet.
library;

import 'package:flutter/material.dart';

import '../../../core/midi/channel_info.dart';
import '../theme.dart';

class NoteColors {
  /// The song's parts ([PlayerController.parts]).
  final List<PartInfo> parts;

  final Map<int, Color> _part;

  NoteColors(this.parts) : _part = _partColors(parts);

  /// Parts are counted in order, so the first part gets the first colour
  /// (also when track 0 only holds the tempo); drum parts are grey, like
  /// channel 10 before.
  static Map<int, Color> _partColors(List<PartInfo> parts) {
    final m = <int, Color>{};
    var k = 0;
    for (final p in parts) {
      m[p.key] = p.isDrums
          ? Tokens.legendDim
          : Tokens.channelColors[k++ % Tokens.channelColors.length];
    }
    return m;
  }

  /// The colour of a note on [channel] from [track]; a part not in the list
  /// falls back to its channel's colour.
  Color note(int channel, int track) =>
      _part[partKey(track, channel)] ?? Tokens.channel(channel);

  @override
  bool operator ==(Object other) =>
      other is NoteColors && identical(other.parts, parts);

  @override
  int get hashCode => identityHashCode(parts);
}

/// A small colour square.
class Swatch extends StatelessWidget {
  final Color color;
  final double size;

  const Swatch({super.key, required this.color, this.size = 10});

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(2),
    ),
  );
}

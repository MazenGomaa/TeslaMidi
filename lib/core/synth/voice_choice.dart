/// Which held notes get the voices (music-and-profiles.md §1). Shared by
/// the file generator and live mode, so both choose the same way.
library;

import 'music_settings.dart';

/// The arpeggio step number at playback time [t] (file and live mode use
/// the same 30 ms grid).
int arpeggioStepAt(double t) => (t / MusicSettings.arpeggioStep + 1e-9).floor();

/// What the chooser needs to know about a held note.
abstract interface class HeldNote {
  int get id; // order of arrival, for ties
  int get note;
  int get channel;
  double get start;
}

/// Picks up to [n] of [held]. [lead]: that channel's highest note takes
/// voice 1 while it plays; the rest follow [priority]. [step]: the
/// arpeggio step number (playback time / [MusicSettings.arpeggioStep]).
List<T> chooseVoices<T extends HeldNote>(
  List<T> held,
  int n,
  VoicePriority priority, {
  int? lead,
  int step = 0,
}) {
  if (held.length <= n) return held.toList();
  if (lead != null) {
    T? top;
    for (final i in held) {
      if (i.channel == lead && (top == null || i.note > top.note)) top = i;
    }
    if (top != null) {
      final rest = held.where((i) => i != top).toList();
      return [
        top,
        if (n > 1) ...chooseVoices(rest, n - 1, priority, step: step),
      ];
    }
  }
  int newestFirst(T a, T b) {
    final c = b.start.compareTo(a.start);
    return c != 0 ? c : b.id.compareTo(a.id);
  }

  final sorted = held.toList();
  switch (priority) {
    case VoicePriority.highest:
      sorted.sort((a, b) {
        final c = b.note.compareTo(a.note);
        return c != 0 ? c : newestFirst(a, b);
      });
      return sorted.take(n).toList();
    case VoicePriority.lowest:
      sorted.sort((a, b) {
        final c = a.note.compareTo(b.note);
        return c != 0 ? c : newestFirst(a, b);
      });
      return sorted.take(n).toList();
    case VoicePriority.newest:
      sorted.sort(newestFirst);
      return sorted.take(n).toList();
    case VoicePriority.outer:
      sorted.sort((a, b) {
        final c = b.note.compareTo(a.note);
        return c != 0 ? c : newestFirst(a, b);
      });
      final picked = <T>[sorted.first];
      if (n >= 2) picked.add(sorted.last);
      final rest = sorted.sublist(1, sorted.length - 1)..sort(newestFirst);
      picked.addAll(rest.take(n - picked.length));
      return picked;
    case VoicePriority.arpeggio:
      // Highest first; each step moves the window of n notes on by n,
      // wrapping round, so every held note sounds in turn.
      sorted.sort((a, b) {
        final c = b.note.compareTo(a.note);
        return c != 0 ? c : a.id.compareTo(b.id);
      });
      final from = (step * n) % sorted.length;
      return [for (var k = 0; k < n; k++) sorted[(from + k) % sorted.length]];
  }
}

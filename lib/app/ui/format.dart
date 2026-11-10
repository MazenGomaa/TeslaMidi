/// Small text formats shared by the pages (review 2026-10-19 §5.6).
library;

import '../../core/midi/channel_info.dart';
import '../../core/profile/song_settings.dart';

/// Short fit state for the line next to the profile chip (user
/// 2026-10-18: the longer texts were cut off): "Shift −1 oct", "As written".
String fitText(FitMode fit, int shift) {
  switch (fit) {
    case FitMode.asWritten:
      return 'As written';
    case FitMode.octaves:
    case FitMode.anyKey:
      break;
  }
  if (shift == 0) return 'Fits, no shift';
  final sign = shift > 0 ? '+' : '−';
  final n = shift.abs();
  if (n % 12 == 0) return 'Shift $sign${n ~/ 12} oct';
  return 'Shift $sign$n st (new key)';
}

/// The other edits of this song, short: "Transpose +2 · Tempo 90 % · 2 parts
/// edited · 1 ch edited · Loop A–B". Empty when nothing was changed.
String editsText(SongSettings s, List<PartInfo> parts) {
  // Mute / Solo against the default (drum parts muted, M16).
  final edited = [
    for (final p in parts)
      if (s.partSolo(p.key) || s.partMuted(p.key) != p.isDrums) p.key,
  ];
  // Lead, octave and level stay per channel.
  final channels = <int>{
    for (final e in s.octave.entries)
      if (e.value != 0) e.key,
    for (final e in s.level.entries)
      if (e.value != 100) e.key,
    ?s.lead,
  };
  return [
    if (s.transpose != 0)
      'Transpose ${s.transpose > 0 ? '+' : '−'}${s.transpose.abs()}',
    if ((s.tempo - 1).abs() > 1e-9) 'Tempo ${(s.tempo * 100).round()} %',
    if (edited.isNotEmpty)
      '${edited.length} ${edited.length == 1 ? 'part' : 'parts'} edited',
    if (channels.isNotEmpty) '${channels.length} ch edited',
    if (s.loopA != null && s.loopB != null) 'Loop A–B',
  ].join(' · ');
}

/// "1:05" (minutes and whole seconds).
String formatTime(double seconds) {
  final s = seconds.isFinite ? seconds.floor() : 0;
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

/// A number without trailing zeros: 0.5, 12, 0.125 (at most [digits]
/// decimals).
String plainNumber(double v, {int digits = 3}) {
  final s = v.toStringAsFixed(digits);
  return s.contains('.') ? s.replaceFirst(RegExp(r'\.?0+$'), '') : s;
}

import 'dart:convert';
import 'dart:io';

import '../../core/profile/song_settings.dart';
import 'serial_writer.dart';

/// Per-song settings in one JSON file, most recent first, capped at
/// [maxSongs] entries.
class SongSettingsStore {
  static const int maxSongs = 500;
  final File file;
  SongSettingsStore(Directory root) : file = File('${root.path}/songs.json');

  /// key → (settings, file name, last opened).
  final Map<String, ({SongSettings settings, String name, DateTime opened})>
  _songs = {};

  Future<void> load() async {
    _songs.clear();
    if (!file.existsSync()) return;
    try {
      final j = jsonDecode(await file.readAsString());
      if (j is! Map<String, Object?>) return;
      for (final e in j.entries) {
        final v = e.value;
        if (v is! Map<String, Object?>) continue;
        final s = v['settings'];
        _songs[e.key] = (
          settings: s is Map<String, Object?>
              ? SongSettings.fromJson(s)
              : const SongSettings(),
          name: v['name'] is String ? v['name']! as String : '',
          opened: DateTime.tryParse('${v['opened']}') ?? DateTime(2000),
        );
      }
    } on Object {
      // A damaged or unreadable file only loses remembered settings; start
      // fresh (never blocks the app from starting, review M7).
      _songs.clear();
    }
  }

  SongSettings? get(String key) => _songs[key]?.settings;

  /// Recent songs, newest first.
  List<({String key, String name, DateTime opened})> get recent {
    final list = [
      for (final e in _songs.entries)
        (key: e.key, name: e.value.name, opened: e.value.opened),
    ]..sort((a, b) => b.opened.compareTo(a.opened));
    return list;
  }

  Future<void> put(
    String key,
    String name,
    SongSettings s, {
    DateTime? now,
  }) async {
    _songs[key] = (settings: s, name: name, opened: now ?? DateTime.now());
    if (_songs.length > maxSongs) {
      final oldest = recent.skip(maxSongs).map((r) => r.key).toList();
      for (final k in oldest) {
        _songs.remove(k);
      }
    }
    // Written in turn, with the newest state (review M8).
    await _writer.coalesce(() => writeAtomic(file, jsonEncode(_json())));
  }

  final SerialWriter _writer = SerialWriter();

  Map<String, Object?> _json() => {
    for (final e in _songs.entries)
      e.key: {
        'name': e.value.name,
        'opened': e.value.opened.toIso8601String(),
        'settings': e.value.settings.toJson(),
      },
  };
}

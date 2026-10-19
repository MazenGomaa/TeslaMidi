/// Recent files for the Library (screens.md §5): copies of the last opened
/// songs in app-private storage, so they reopen with one tap (no file
/// permission kept). Newest first, at most [maxFiles].
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'serial_writer.dart';

class RecentFile {
  final String key; // song key (file hash)
  final String name;
  final DateTime opened;
  const RecentFile(this.key, this.name, this.opened);

  Map<String, Object?> toJson() => {
    'key': key,
    'name': name,
    'opened': opened.toIso8601String(),
  };

  static RecentFile? fromJson(Object? j) {
    if (j is! Map) return null;
    final key = j['key'], name = j['name'], opened = j['opened'];
    if (key is! String || name is! String || opened is! String) return null;
    if (!RegExp(r'^[0-9a-f]{1,32}$').hasMatch(key)) return null;
    final t = DateTime.tryParse(opened);
    return t == null ? null : RecentFile(key, name, t);
  }
}

class RecentFiles extends ChangeNotifier {
  static const int maxFiles = 20;
  final Directory dir;
  RecentFiles(Directory root) : dir = Directory('${root.path}/recent');

  final List<RecentFile> _items = [];
  List<RecentFile> get items => List.unmodifiable(_items);

  File get _index => File('${dir.path}/index.json');
  File _file(String key) => File('${dir.path}/$key.mid');

  Future<void> load() async {
    _items.clear();
    try {
      final list = jsonDecode(await _index.readAsString());
      if (list is List) {
        for (final j in list) {
          final r = RecentFile.fromJson(j);
          if (r != null && _file(r.key).existsSync()) _items.add(r);
        }
      }
    } on Object {
      // Missing or damaged index: start empty.
    }
    notifyListeners();
  }

  Future<void> add(String key, String name, Uint8List bytes) async {
    try {
      await dir.create(recursive: true);
      final f = _file(key);
      if (!f.existsSync()) await f.writeAsBytes(bytes, flush: true);
      _items
        ..removeWhere((r) => r.key == key)
        ..insert(0, RecentFile(key, name, DateTime.now()));
      while (_items.length > maxFiles) {
        final old = _items.removeLast();
        final of = _file(old.key);
        if (of.existsSync()) await of.delete();
      }
      await _save();
    } on FileSystemException {
      // Recents are a convenience; never an error for the user.
    }
    notifyListeners();
  }

  Future<Uint8List?> read(RecentFile r) async {
    final f = _file(r.key);
    return f.existsSync() ? f.readAsBytes() : null;
  }

  Future<void> remove(String key) async {
    _items.removeWhere((r) => r.key == key);
    notifyListeners();
    final f = _file(key);
    try {
      if (f.existsSync()) await f.delete();
      await _save();
    } on FileSystemException {
      // Ignore.
    }
  }

  /// Empties the list and deletes its copies (user 2026-10-18). The open
  /// song is not affected: the player keeps its own copy for the restore at
  /// start (`last_song.mid`), and per-song settings live in their own store.
  Future<void> clear() async {
    final keys = [for (final r in _items) r.key];
    _items.clear();
    notifyListeners();
    try {
      for (final k in keys) {
        final f = _file(k);
        if (f.existsSync()) await f.delete();
      }
      await _save();
    } on FileSystemException {
      // Ignore.
    }
  }

  final SerialWriter _writer = SerialWriter();

  /// Writes in turn with the newest list (review M8).
  Future<void> _save() => _writer.coalesce(
    () => writeAtomic(_index, jsonEncode([for (final r in _items) r.toJson()])),
  );
}

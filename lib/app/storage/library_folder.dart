/// The folder picked in the Library (user 2026-10-18: ⏭ cycles through
/// the songs of the selected folder). Read access through the system
/// folder picker, kept across restarts; the folder is remembered.
library;

import 'package:flutter/foundation.dart';

import '../output/audio_output.dart';

class LibraryFolder extends ChangeNotifier {
  static const String uriKey = 'folderUri';
  static const String nameKey = 'folderName';

  final FileSource files;
  final SettingsStore? settings;
  LibraryFolder(this.files, {this.settings});

  String? uri;
  String? name;
  List<({String name, String uri})> entries = const [];

  /// Why the folder could not be read (e.g. access was removed), or null.
  String? error;

  Future<void> load() async {
    uri = await settings?.getString(uriKey);
    name = await settings?.getString(nameKey);
    if (uri != null && uri!.isNotEmpty) {
      await refresh();
    } else {
      uri = null;
    }
  }

  Future<void> pick() async {
    final f = await files.pickFolder();
    if (f == null) return;
    uri = f.uri;
    name = f.name;
    await settings?.setString(uriKey, f.uri);
    await settings?.setString(nameKey, f.name);
    await refresh();
  }

  Future<void> refresh() async {
    final u = uri;
    if (u == null) return;
    try {
      entries = await files.listFolder(u);
      error = null;
    } on FileReadException catch (e) {
      entries = const [];
      error = '${e.message} Pick the folder again.';
    }
    notifyListeners();
  }

  Future<void> forget() async {
    uri = null;
    name = null;
    entries = const [];
    error = null;
    await settings?.setString(uriKey, '');
    await settings?.setString(nameKey, '');
    notifyListeners();
  }
}

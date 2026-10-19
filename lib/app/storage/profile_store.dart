import 'dart:io';

import '../../core/profile/builtin_profiles.dart';
import '../../core/profile/profile.dart';
import '../../core/profile/profile_json.dart';
import 'serial_writer.dart';

/// A profile with its storage id. Built-ins have ids `builtin:<name>`.
class StoredProfile {
  final String id;
  final Profile profile;
  const StoredProfile(this.id, this.profile);
  bool get builtIn => profile.builtIn;
}

class ProfileStoreException implements Exception {
  final String message;
  const ProfileStoreException(this.message);
  @override
  String toString() => message;
}

/// User profiles as JSON files in `<dir>/profiles/` (app-private storage, no
/// plugin). Built-ins come from code and are read-only.
class ProfileStore {
  final Directory dir;
  ProfileStore(Directory root) : dir = Directory('${root.path}/profiles');

  final List<StoredProfile> _user = [];

  /// Notes from loading files that were clamped or skipped; shown on the
  /// Profiles page until dismissed.
  final List<String> loadNotes = [];

  List<StoredProfile> get builtIns => [
    for (final p in builtInProfiles) StoredProfile('builtin:${p.name}', p),
  ];

  List<StoredProfile> get user => List.unmodifiable(_user);

  List<StoredProfile> get all => [...builtIns, ..._user];

  StoredProfile? byId(String id) {
    for (final p in all) {
      if (p.id == id) return p;
    }
    return null;
  }

  Future<void> load() async {
    _user.clear();
    loadNotes.clear();
    final List<File> files;
    try {
      if (!dir.existsSync()) return;
      files =
          dir
              .listSync()
              .whereType<File>()
              .where((f) => f.path.endsWith('.json'))
              .toList()
            ..sort((a, b) => a.path.compareTo(b.path));
    } on FileSystemException catch (e) {
      loadNotes.add('Profiles folder cannot be read ($e)');
      return;
    }
    for (final f in files) {
      final id = f.uri.pathSegments.last.replaceAll('.json', '');
      try {
        final r = decodeProfile(await f.readAsString());
        _user.add(StoredProfile(id, r.profile));
        for (final n in r.notes) {
          loadNotes.add('${r.profile.name}: $n');
        }
      } on ProfileFormatException catch (e) {
        loadNotes.add('${f.uri.pathSegments.last}: $e');
      } on Object catch (e) {
        // Unreadable (IO, encoding): skip it, never block the app (M7).
        loadNotes.add('${f.uri.pathSegments.last}: cannot be read ($e)');
      }
    }
  }

  /// "Add profile": a new user profile starting from Bring-up.
  Future<StoredProfile> add() =>
      _create(builtInProfiles.first.copyWith(name: uniqueName('My profile')));

  Future<StoredProfile> duplicate(String id) {
    final src = _require(id);
    return _create(
      src.profile.copyWith(name: uniqueName('${src.profile.name} copy')),
    );
  }

  /// Imports JSON text; returns the new profile and what was clamped.
  Future<(StoredProfile, List<String>)> importJson(String text) async {
    final r = decodeProfile(text);
    final p = r.profile.copyWith(name: uniqueName(r.profile.name));
    return (await _create(p), r.notes);
  }

  String exportJson(String id) => encodeProfile(_require(id).profile);

  /// Saves an edited user profile. Validation errors block saving.
  Future<StoredProfile> save(String id, Profile edited) async {
    final i = _user.indexWhere((p) => p.id == id);
    if (i < 0) {
      throw const ProfileStoreException(
        'Built-in profiles cannot be changed. Duplicate it first.',
      );
    }
    final errors = validateProfile(edited);
    if (errors.isNotEmpty) throw ProfileStoreException(errors.first.message);
    final name = edited.name.trim();
    if (_nameTaken(name, exceptId: id)) {
      throw ProfileStoreException('A profile named "$name" already exists.');
    }
    final p = edited.copyWith(name: name);
    await _write(id, p);
    _user[i] = StoredProfile(id, p);
    return _user[i];
  }

  Future<StoredProfile> rename(String id, String name) =>
      save(id, _require(id).profile.copyWith(name: name));

  Future<void> delete(String id) async {
    final i = _user.indexWhere((p) => p.id == id);
    if (i < 0) {
      throw const ProfileStoreException('Built-in profiles cannot be deleted.');
    }
    final f = File('${dir.path}/$id.json');
    if (f.existsSync()) await f.delete();
    _user.removeAt(i);
  }

  String uniqueName(String base) {
    if (!_nameTaken(base)) return base;
    for (var n = 2; ; n++) {
      final candidate = '$base $n';
      if (!_nameTaken(candidate)) return candidate;
    }
  }

  bool _nameTaken(String name, {String? exceptId}) => all.any(
    (p) =>
        p.id != exceptId && p.profile.name.toLowerCase() == name.toLowerCase(),
  );

  StoredProfile _require(String id) =>
      byId(id) ?? (throw const ProfileStoreException('Profile not found.'));

  int _counter = 0;

  Future<StoredProfile> _create(Profile p) async {
    final id =
        'u${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}${_counter++}';
    await _write(id, p);
    final s = StoredProfile(id, p);
    _user.add(s);
    return s;
  }

  final SerialWriter _writer = SerialWriter();

  /// Atomic write (temp file, then rename), one at a time (review M8).
  /// Throws [ProfileStoreException] when the file cannot be written.
  Future<void> _write(String id, Profile p) async {
    final text = encodeProfile(p);
    final ok = await _writer.run(
      () => writeAtomic(File('${dir.path}/$id.json'), text),
    );
    if (!ok) throw const ProfileStoreException('Cannot save the profile.');
  }
}

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tesla_midi/app/storage/profile_store.dart';
import 'package:tesla_midi/core/profile/profile_json.dart';
import 'package:tesla_midi/core/safety/safety_settings.dart';

void main() {
  late Directory tmp;
  late ProfileStore store;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('profiles');
    store = ProfileStore(tmp);
    await store.load();
  });
  tearDown(() => tmp.delete(recursive: true));

  test('built-ins are listed first and read-only', () async {
    expect(store.all.first.profile.name, 'Bring-up');
    expect(store.user, isEmpty);
    final id = store.builtIns.first.id;
    await expectLater(store.delete(id), throwsA(isA<ProfileStoreException>()));
    await expectLater(
      store.save(id, store.builtIns.first.profile),
      throwsA(isA<ProfileStoreException>()),
    );
  });

  test('add, rename, duplicate, delete, and it persists', () async {
    final a = await store.add();
    expect(a.profile.name, 'My profile');
    expect(a.builtIn, isFalse);
    final b = await store.add();
    expect(b.profile.name, 'My profile 2');
    await store.rename(a.id, 'Big coil');
    final c = await store.duplicate(a.id);
    expect(c.profile.name, 'Big coil copy');
    await store.delete(b.id);

    final again = ProfileStore(tmp);
    await again.load();
    expect(again.user.map((p) => p.profile.name).toSet(), {
      'Big coil',
      'Big coil copy',
    });
    expect(again.loadNotes, isEmpty);
  });

  test('names are unique (case-insensitive), also against built-ins', () async {
    final a = await store.add();
    await expectLater(
      store.rename(a.id, 'bring-up'),
      throwsA(isA<ProfileStoreException>()),
    );
    final dup = await store.duplicate('builtin:Bring-up');
    expect(dup.profile.name, 'Bring-up copy');
  });

  test('saving is blocked by validation errors', () async {
    final a = await store.add();
    final bad = a.profile.copyWith(
      safety: const SafetySettings(minGap: 0.0004),
    );
    await expectLater(
      store.save(a.id, bad),
      throwsA(
        isA<ProfileStoreException>().having(
          (e) => e.message,
          'message',
          contains('Minimum gap'),
        ),
      ),
    );
  });

  test('import clamps and reports; export round-trips', () async {
    final text = store
        .exportJson('builtin:KB0032 DRSSTC')
        .replaceFirst('"maxBps": 400.0', '"maxBps": 9000.0');
    final (p, notes) = await store.importJson(text);
    expect(p.profile.name, 'KB0032 DRSSTC 2'); // built-in name taken
    expect(p.profile.safety.maxBps, SafetySettings.maxMaxBps);
    expect(notes.single, contains('Max BPS'));
    final back = decodeProfile(store.exportJson(p.id));
    expect(back.notes, isEmpty);
  });

  test('a corrupt file is reported, not fatal', () async {
    await store.add();
    File('${store.dir.path}/broken.json').writeAsStringSync('{oops');
    final again = ProfileStore(tmp);
    await again.load();
    expect(again.user, hasLength(1));
    expect(again.loadNotes.single, contains('broken.json'));
  });
}

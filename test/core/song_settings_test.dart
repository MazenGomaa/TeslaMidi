import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tesla_midi/app/storage/song_settings_store.dart';
import 'package:tesla_midi/core/profile/builtin_profiles.dart';
import 'package:tesla_midi/core/profile/song_settings.dart';

void main() {
  test('song key: FNV-1a 64, stable, differs per content', () {
    // Published FNV-1a 64 test vectors.
    expect(songKey(Uint8List(0)), 'cbf29ce484222325');
    expect(songKey(Uint8List.fromList('a'.codeUnits)), 'af63dc4c8601ec8c');
    expect(songKey(Uint8List.fromList('foobar'.codeUnits)), '85944171f73967e8');
    expect(
      songKey(Uint8List.fromList([1, 2, 3])),
      isNot(songKey(Uint8List.fromList([1, 2, 4]))),
    );
  });

  test('settings apply on top of the profile', () {
    final p = builtInProfiles.first;
    final m = const SongSettings(
      transpose: -12,
      tempo: 1.5,
      muted: {1},
      solo: {3},
    ).applyTo(p);
    expect((m.transpose, m.tempo), (-12, 1.5));
    expect(m.mutedChannels, {1});
    expect(m.soloChannels, {3});
    expect(m.minFrequency, p.music.minFrequency); // profile values kept
    expect(m.polyphony, p.music.polyphony);
  });

  test('JSON round trip; bad values clamp or fall back', () {
    const s = SongSettings(
      profileId: 'u1',
      transpose: 5,
      tempo: 0.75,
      muted: {9, 2},
      repeat: RepeatMode.ab,
      loopA: 10,
      loopB: 20.5,
    );
    final back = SongSettings.fromJson(s.toJson());
    expect(back.toJson(), s.toJson());
    // Parts (M16): round trip; an old "colorBy" key is ignored.
    const parts = SongSettings(mutedParts: {25, 41}, soloParts: {16});
    final partsBack = SongSettings.fromJson(parts.toJson());
    expect(partsBack.mutedParts, {25, 41});
    expect(partsBack.soloParts, {16});
    expect(partsBack.usesParts, isTrue);
    expect(SongSettings.fromJson(const {'colorBy': 'track'}).usesParts, false);
    expect(SongSettings.fromJson(const {}).mutedParts, isNull);
    final bad = SongSettings.fromJson({
      'transpose': 99,
      'tempo': 9,
      'muted': [3, 'x', 40],
      'repeat': 'forever',
      'loopA': -1,
    });
    expect(bad.transpose, 36);
    expect(bad.tempo, 2.0);
    expect(bad.muted, {3});
    expect(bad.repeat, RepeatMode.off);
    expect(bad.loopA, isNull);
    expect(SongSettings.fromJson({}).muted, {9}); // default: drums muted
    expect(SongSettings.fromJson({}).fit, FitMode.anyKey);
    // Saved before the fit choice existed: the two switches map over.
    expect(SongSettings.fromJson({'autoOctave': false}).fit, FitMode.asWritten);
    // "Fold each note" was removed: such songs play as written.
    expect(SongSettings.fromJson({'fit': 'fold'}).fit, FitMode.asWritten);
    expect(SongSettings.fromJson({'keyChange': false}).fit, FitMode.octaves);
    expect(
      SongSettings.fromJson(const SongSettings(fit: FitMode.asWritten).toJson())
          .fit,
      FitMode.asWritten,
    );
  });

  group('store', () {
    late Directory tmp;
    setUp(() async => tmp = await Directory.systemTemp.createTemp('songs'));
    tearDown(() => tmp.delete(recursive: true));

    test('persists, lists recent first, caps the count', () async {
      final store = SongSettingsStore(tmp);
      await store.load();
      await store.put(
        'a',
        'A.mid',
        const SongSettings(transpose: 2),
        now: DateTime(2026, 1, 1),
      );
      await store.put(
        'b',
        'B.mid',
        const SongSettings(),
        now: DateTime(2026, 1, 2),
      );
      final again = SongSettingsStore(tmp);
      await again.load();
      expect(again.get('a')!.transpose, 2);
      expect(again.recent.map((r) => r.name), ['B.mid', 'A.mid']);
      for (var i = 0; i < SongSettingsStore.maxSongs + 5; i++) {
        await again.put(
          'k$i',
          'f$i',
          const SongSettings(),
          now: DateTime(2027).add(Duration(minutes: i)),
        );
      }
      expect(again.recent, hasLength(SongSettingsStore.maxSongs));
      expect(again.get('a'), isNull); // oldest dropped
    });

    test('a damaged file starts fresh instead of failing', () async {
      File('${tmp.path}/songs.json').writeAsStringSync('{broken');
      final store = SongSettingsStore(tmp);
      await store.load();
      expect(store.recent, isEmpty);
    });
  });
}

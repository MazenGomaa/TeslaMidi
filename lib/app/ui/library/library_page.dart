/// Library (screens.md §5): open a file or a folder, recent files, the
/// bundled classics (coil version or original), built-in tunes and bench
/// test files. Opening switches to the Player; a song opened from a list
/// makes that list the player's playlist (⏮ / ⏭, Repeat All).
library;

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;

import '../../../core/tunes/builtin_tunes.dart';
import '../../../core/tunes/classics.dart';
import '../../player/player_controller.dart';
import '../../storage/library_folder.dart';
import '../../storage/recent_files.dart';
import '../settings/credits_page.dart';
import '../theme.dart';
import '../widgets/tab_listenable_builder.dart';

class LibraryPage extends StatelessWidget {
  final PlayerController player;
  final RecentFiles? recent;
  final LibraryFolder? folder;

  /// Called after a song was opened (switch to the Player).
  final VoidCallback onOpened;

  const LibraryPage({
    super.key,
    required this.player,
    required this.onOpened,
    this.recent,
    this.folder,
  });

  /// Only while a file loads: opening a song while one plays stops it and
  /// opens the new one (user 2026-10-18).
  bool get _blocked => player.state == PlayerState.loading;

  Future<void> _open(Future<void> Function() load) async {
    await load();
    if (player.song != null) onOpened();
  }

  @override
  Widget build(BuildContext context) {
    return TabListenableBuilder(
      listenable: Listenable.merge([player, ?recent, ?folder]),
      builder: (context) {
        final textTheme = Theme.of(context).textTheme;
        final items = recent?.items ?? const <RecentFile>[];
        return Scaffold(
          appBar: AppBar(title: const Text('Library')),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            children: [
              SizedBox(
                height: 64,
                child: FilledButton.icon(
                  key: const Key('libraryOpen'),
                  onPressed: _blocked ? null : () => _open(player.openPicked),
                  icon: const Icon(Icons.folder_open),
                  label: const Text(
                    'Open a MIDI file',
                    style: TextStyle(fontSize: 20),
                  ),
                ),
              ),
              if (folder != null) ...[
                const SizedBox(height: 8),
                SizedBox(
                  height: 48,
                  child: OutlinedButton.icon(
                    key: const Key('libraryFolder'),
                    onPressed: folder!.pick,
                    icon: const Icon(Icons.drive_folder_upload),
                    label: Text(
                      folder!.uri == null ? 'Open a folder' : 'Change folder',
                    ),
                  ),
                ),
                if (folder!.uri != null) ..._folderSection(textTheme),
              ],
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    child: Text('Recent files', style: textTheme.titleMedium),
                  ),
                  if (items.isNotEmpty)
                    TextButton(
                      key: const Key('clearRecent'),
                      onPressed: () => _confirmClear(context),
                      child: const Text('Clear'),
                    ),
                ],
              ),
              if (items.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    'Files you open appear here.',
                    style: textTheme.bodySmall,
                  ),
                ),
              for (final (i, r) in items.indexed)
                ListTile(
                  key: Key('recent_${r.key}'),
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.music_note),
                  title: Text(r.name, overflow: TextOverflow.ellipsis),
                  subtitle: Text(_ago(r.opened)),
                  enabled: !_blocked,
                  onTap: () => _open(
                    () => player.openFrom(
                      Playlist('Recent', [
                        for (final x in items)
                          PlaylistEntry(x.name, () => recent!.read(x)),
                      ]),
                      i,
                    ),
                  ),
                  trailing: IconButton(
                    tooltip: 'Remove from recent files',
                    onPressed: () => recent!.remove(r.key),
                    icon: const Icon(Icons.close),
                  ),
                ),
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    child: Text('Classics', style: textTheme.titleMedium),
                  ),
                  TextButton(
                    key: const Key('classicsCredits'),
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const CreditsPage(),
                      ),
                    ),
                    child: const Text('Credits'),
                  ),
                ],
              ),
              Text(
                'Coil: melody + bass, 65–392 Hz, made for the coil. '
                'OG: the original score, every voice.',
                style: textTheme.bodySmall,
              ),
              for (final c in classics) _classic(c),
              const SizedBox(height: 20),
              Text('Built-in tunes', style: textTheme.titleMedium),
              for (final (i, t) in builtInTunes.indexed)
                _tune(t, 'Built-in tunes', builtInTunes, i),
              const SizedBox(height: 20),
              Text('Test files', style: textTheme.titleMedium),
              Text(
                'For the bench: scope on the interrupter, coil power off.',
                style: textTheme.bodySmall,
              ),
              for (final (i, t) in testTunes.indexed)
                _tune(t, 'Test files', testTunes, i),
            ],
          ),
        );
      },
    );
  }

  Future<void> _confirmClear(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear recent files?'),
        content: const Text(
          'The list is emptied. The open song stays open, and every song '
          'keeps its saved settings for when you open it again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('clearRecentOk'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (ok ?? false) await recent?.clear();
  }

  List<Widget> _folderSection(TextTheme textTheme) {
    final f = folder!;
    final list = Playlist(f.name ?? 'Folder', [
      for (final e in f.entries)
        PlaylistEntry(
          e.name,
          () async => (await player.files.readUri(e.uri))?.bytes,
        ),
    ]);
    return [
      const SizedBox(height: 12),
      Row(
        children: [
          const Icon(Icons.folder, color: Tokens.legendDim, size: 20),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              f.name ?? 'Folder',
              key: const Key('folderName'),
              style: textTheme.titleMedium,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          IconButton(
            tooltip: 'Read the folder again',
            onPressed: f.refresh,
            icon: const Icon(Icons.refresh),
          ),
          IconButton(
            key: const Key('folderClose'),
            tooltip: 'Close the folder',
            onPressed: f.forget,
            icon: const Icon(Icons.close),
          ),
        ],
      ),
      if (f.error != null)
        Text(f.error!, style: const TextStyle(color: Tokens.hazard)),
      if (f.error == null && f.entries.isEmpty)
        Text('No MIDI files in this folder.', style: textTheme.bodySmall),
      for (final (i, e) in f.entries.indexed)
        ListTile(
          key: Key('folder_${e.name}'),
          contentPadding: EdgeInsets.zero,
          dense: true,
          leading: const Icon(Icons.music_note),
          title: Text(e.name, overflow: TextOverflow.ellipsis),
          enabled: !_blocked,
          onTap: () => _open(() => player.openFrom(list, i)),
        ),
    ];
  }

  static Future<Uint8List?> _asset(String asset) async {
    final data = await rootBundle.load(asset);
    // Exactly this asset's bytes: the ByteData can be a view into a larger
    // (cached) buffer.
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  }

  /// Coil versions of every classic, and the originals where they exist.
  static final Playlist _coilList = Playlist('Classics (coil)', [
    for (final c in classics)
      PlaylistEntry('${c.title} (coil).mid', () => _asset(c.coilAsset)),
  ]);
  static final List<Classic> _withOriginal = [
    for (final c in classics)
      if (c.hasOriginal) c,
  ];
  static final Playlist _ogList = Playlist('Classics (OG)', [
    for (final c in _withOriginal)
      PlaylistEntry('${c.title} (original).mid', () => _asset(c.originalAsset)),
  ]);

  // Two explicit buttons (user 2026-10-18): Coil and OG (the original).
  // They sit beside the tile, not in its `trailing`: a ListTile merges its
  // children's semantics, and buttons inside that merge changing state trip
  // a framework assertion.
  Widget _classic(Classic c) => Row(
    children: [
      Expanded(
        child: ListTile(
          key: Key('classic_${c.id}'),
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.library_music, color: Tokens.legendDim),
          title: Text(c.title),
          subtitle: Text(
            '${c.composer} · ${_length(c.seconds)}'
            '${c.coilVoices == 1 ? ' · 1 voice' : ''}'
            '${c.needsCredit ? ' · ${c.license}' : ''}',
          ),
        ),
      ),
      const SizedBox(width: 6),
      _versionButton(
        Key('coil_${c.id}'),
        'Coil',
        () => _open(() => player.openFrom(_coilList, classics.indexOf(c))),
        filled: true,
      ),
      const SizedBox(width: 6),
      c.hasOriginal
          ? _versionButton(
              Key('original_${c.id}'),
              'OG',
              () => _open(
                () => player.openFrom(_ogList, _withOriginal.indexOf(c)),
              ),
            )
          : const SizedBox(width: 52),
    ],
  );

  Widget _versionButton(
    Key key,
    String label,
    VoidCallback onTap, {
    bool filled = false,
  }) {
    final style = (filled ? FilledButton.styleFrom : OutlinedButton.styleFrom)(
      minimumSize: const Size(52, 38),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      visualDensity: VisualDensity.compact,
      // Coil is the main choice: light like the other primary buttons.
      backgroundColor: filled ? Tokens.legend : null,
      foregroundColor: filled ? Tokens.panel : null,
    );
    final child = Text(label);
    final onPressed = _blocked ? null : onTap;
    return filled
        ? FilledButton(
            key: key,
            style: style,
            onPressed: onPressed,
            child: child,
          )
        : OutlinedButton(
            key: key,
            style: style,
            onPressed: onPressed,
            child: child,
          );
  }

  Widget _tune(BuiltInTune t, String label, List<BuiltInTune> all, int index) =>
      ListTile(
        key: Key('tune_${t.id}'),
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.queue_music, color: Tokens.legendDim),
        title: Text(t.title),
        subtitle: Text(t.description),
        enabled: !_blocked,
        onTap: () => _open(
          () => player.openFrom(
            Playlist(label, [
              for (final x in all)
                PlaylistEntry(x.fileName, () async => x.bytes),
            ]),
            index,
          ),
        ),
      );
}

String _length(int seconds) =>
    '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';

String _ago(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'Just now';
  if (d.inHours < 1) return '${d.inMinutes} min ago';
  if (d.inDays < 1) return '${d.inHours} h ago';
  return '${d.inDays} days ago';
}

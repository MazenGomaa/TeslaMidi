/// Library (screens.md §5): open a file, recent files, the bundled classics
/// (coil version or original), built-in tunes and bench test files. Opening
/// switches to the Player.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;

import '../../../core/tunes/builtin_tunes.dart';
import '../../../core/tunes/classics.dart';
import '../more/credits_page.dart';
import '../../player/player_controller.dart';
import '../../storage/recent_files.dart';
import '../theme.dart';

class LibraryPage extends StatelessWidget {
  final PlayerController player;
  final RecentFiles? recent;

  /// Called after a song was opened (switch to the Player).
  final VoidCallback onOpened;

  const LibraryPage({
    super.key,
    required this.player,
    required this.onOpened,
    this.recent,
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
    return ListenableBuilder(
      listenable: Listenable.merge([player, ?recent]),
      builder: (context, _) {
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
              for (final r in items)
                ListTile(
                  key: Key('recent_${r.key}'),
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.music_note),
                  title: Text(r.name, overflow: TextOverflow.ellipsis),
                  subtitle: Text(_ago(r.opened)),
                  enabled: !_blocked,
                  onTap: () => _open(() async {
                    final bytes = await recent!.read(r);
                    if (bytes != null) await player.load(r.name, bytes);
                  }),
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
              for (final t in builtInTunes) _tune(t),
              const SizedBox(height: 20),
              Text('Test files', style: textTheme.titleMedium),
              Text(
                'For the bench: scope on the interrupter, coil power off.',
                style: textTheme.bodySmall,
              ),
              for (final t in testTunes) _tune(t),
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

  Future<void> _openAsset(String asset, String name) => _open(() async {
    final data = await rootBundle.load(asset);
    // Exactly this asset's bytes: the ByteData can be a view into a larger
    // (cached) buffer.
    await player.load(
      name,
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    );
  });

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
        () => _openAsset(c.coilAsset, '${c.title} (coil).mid'),
        filled: true,
      ),
      const SizedBox(width: 6),
      c.hasOriginal
          ? _versionButton(
              Key('original_${c.id}'),
              'OG',
              () => _openAsset(c.originalAsset, '${c.title} (original).mid'),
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

  Widget _tune(BuiltInTune t) => ListTile(
    key: Key('tune_${t.id}'),
    contentPadding: EdgeInsets.zero,
    leading: const Icon(Icons.queue_music, color: Tokens.legendDim),
    title: Text(t.title),
    subtitle: Text(t.description),
    enabled: !_blocked,
    onTap: () => _open(() => player.load(t.fileName, t.bytes)),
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

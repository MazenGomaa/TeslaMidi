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

  bool get _blocked =>
      player.state == PlayerState.playing ||
      player.state == PlayerState.loading;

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
              if (_blocked)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    'Pause the player to open another file.',
                    style: textTheme.bodySmall,
                  ),
                ),
              const SizedBox(height: 20),
              Text('Recent files', style: textTheme.titleMedium),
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
                'Tap: the coil version (melody + bass, 65–392 Hz). '
                'Original: the score as written, every voice.',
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

  Future<void> _openAsset(String asset, String name) => _open(() async {
    final data = await rootBundle.load(asset);
    // Exactly this asset's bytes: the ByteData can be a view into a larger
    // (cached) buffer.
    await player.load(
      name,
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    );
  });

  // The Original button sits beside the tile, not in its `trailing`: a
  // ListTile merges its children's semantics, and a button inside that
  // merge changing state trips a framework assertion.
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
          enabled: !_blocked,
          onTap: () => _openAsset(c.coilAsset, '${c.title} (coil).mid'),
        ),
      ),
      if (c.hasOriginal)
        TextButton(
          key: Key('original_${c.id}'),
          onPressed: _blocked
              ? null
              : () => _openAsset(c.originalAsset, '${c.title} (original).mid'),
          child: const Text('Original'),
        ),
    ],
  );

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

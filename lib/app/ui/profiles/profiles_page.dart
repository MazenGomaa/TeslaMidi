/// Profiles (docs/design.md §4): built-in (read-only, Duplicate) and yours
/// (Edit, Duplicate, Export, Delete); Add profile and Import.
library;

import 'dart:convert';

import 'package:flutter/material.dart';

import '../../../core/profile/profile.dart';
import '../../../core/profile/profile_json.dart';
import '../../output/audio_output.dart';
import '../../player/player_controller.dart';
import '../../storage/profile_store.dart';
import '../theme.dart';
import 'profile_editor.dart';

class ProfilesPage extends StatefulWidget {
  final ProfileStore store;
  final PlayerController player;
  final FileSource files;

  const ProfilesPage({
    super.key,
    required this.store,
    required this.player,
    required this.files,
  });

  @override
  State<ProfilesPage> createState() => _ProfilesPageState();
}

class _ProfilesPageState extends State<ProfilesPage> {
  ProfileStore get store => widget.store;

  /// Messages and rebuilds after an await check [mounted] (the page can
  /// be closed meanwhile; review M12).
  void _say(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _changed() async {
    if (mounted) setState(() {});
    await widget.player.profilesChanged();
  }

  Future<void> _guard(Future<void> Function() action) async {
    try {
      await action();
    } on ProfileStoreException catch (e) {
      _say(e.message);
    } on ProfileFormatException catch (e) {
      _say(e.message);
    } on FileReadException catch (e) {
      _say(e.message);
    } on FormatException {
      _say('This is not a profile file.');
    }
  }

  Future<void> _edit(StoredProfile e) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => ProfileEditor(
        initial: e.profile,
        onSave: (edited) async {
          try {
            await store.save(e.id, edited);
            await _changed();
            return null;
          } on ProfileStoreException catch (x) {
            return x.message;
          }
        },
      ),
    ),
  );

  Future<void> _add() => _guard(() async {
    final e = await store.add();
    await _changed();
    if (mounted) await _edit(e);
  });

  Future<void> _duplicate(StoredProfile e) => _guard(() async {
    final c = await store.duplicate(e.id);
    await _changed();
    _say('Added "${c.profile.name}".');
  });

  Future<void> _delete(StoredProfile e) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Delete profile?'),
        content: Text('"${e.profile.name}" will be deleted.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            key: const Key('confirmDelete'),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _guard(() async {
      await store.delete(e.id);
      await _changed();
    });
  }

  Future<void> _export(StoredProfile e) => _guard(() async {
    final json = store.exportJson(e.id);
    final safe = e.profile.name.replaceAll(RegExp(r'[^A-Za-z0-9 _-]'), '_');
    final ok = await widget.files.save(
      '$safe.json',
      'application/json',
      utf8.encode(json),
    );
    if (ok) _say('Exported "${e.profile.name}".');
  });

  Future<void> _import() => _guard(() async {
    final f = await widget.files.pickJson();
    if (f == null) return;
    final (e, notes) = await store.importJson(utf8.decode(f.bytes));
    await _changed();
    _say(
      notes.isEmpty
          ? 'Imported "${e.profile.name}".'
          : 'Imported "${e.profile.name}". Changed to fit the limits: '
                '${notes.join(' ')}',
    );
  });

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final current = widget.player.profileId;
    Widget row(StoredProfile e) {
      final p = e.profile;
      final mine = !e.builtIn;
      return Card(
        key: Key('profile_${e.id}'),
        child: ListTile(
          title: Text(p.name),
          subtitle: Text(_summary(p)),
          leading: Icon(
            e.id == current
                ? Icons.radio_button_checked
                : Icons.radio_button_off,
            color: e.id == current ? Tokens.legend : Tokens.legendDim,
          ),
          onTap: () => widget.player.selectProfile(p, id: e.id).then((_) {
            if (mounted) setState(() {});
          }),
          trailing: PopupMenuButton<String>(
            key: Key('profileMenu_${e.id}'),
            onSelected: (a) => switch (a) {
              'edit' => _edit(e),
              'duplicate' => _duplicate(e),
              'export' => _export(e),
              'delete' => _delete(e),
              _ => null,
            },
            itemBuilder: (_) => [
              if (mine) const PopupMenuItem(value: 'edit', child: Text('Edit')),
              const PopupMenuItem(value: 'duplicate', child: Text('Duplicate')),
              const PopupMenuItem(value: 'export', child: Text('Export')),
              if (mine)
                const PopupMenuItem(value: 'delete', child: Text('Delete')),
            ],
          ),
        ),
      );
    }

    final builtIns = store.builtIns.toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Profiles')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: [
          // Files that were clamped or skipped at start: shown until
          // dismissed (once per app start).
          if (store.loadNotes.isNotEmpty)
            Card(
              key: const Key('profileLoadNotes'),
              child: ListTile(
                leading: const Icon(Icons.info_outline, color: Tokens.hazard),
                title: const Text(
                  'Some saved profiles were changed or skipped',
                ),
                subtitle: Text(store.loadNotes.join('\n')),
                trailing: IconButton(
                  tooltip: 'Dismiss',
                  icon: const Icon(Icons.close),
                  onPressed: () => setState(store.loadNotes.clear),
                ),
              ),
            ),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  key: const Key('addProfile'),
                  onPressed: _add,
                  icon: const Icon(Icons.add),
                  label: const Text('Add profile'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  key: const Key('importProfile'),
                  onPressed: _import,
                  icon: const Icon(Icons.file_open),
                  label: const Text('Import'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Text('Yours', style: textTheme.titleMedium),
          const SizedBox(height: 8),
          if (store.user.isEmpty)
            Text(
              'None yet. Add one, or duplicate a built-in and edit it.',
              style: textTheme.bodySmall,
            ),
          for (final e in store.user) ...[row(e), const SizedBox(height: 8)],
          const SizedBox(height: 12),
          Text('Built-in', style: textTheme.titleMedium),
          const SizedBox(height: 8),
          for (final e in builtIns) ...[row(e), const SizedBox(height: 8)],
        ],
      ),
    );
  }
}

/// "1 voice, 400 BPS, 65–392 Hz" (design.md §4).
String _summary(Profile p) {
  return '${p.voicesLabel}, ${p.safety.maxBps.round()} BPS, '
      '${p.music.minFrequency.round()}–${p.music.maxFrequency.round()} Hz';
}

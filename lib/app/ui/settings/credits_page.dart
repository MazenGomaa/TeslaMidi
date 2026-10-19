/// Credits (Settings → About, Library → Classics): the bundled music with
/// its source and license (CC BY / CC BY-SA require this credit), and the
/// typeface.
library;

import 'package:flutter/material.dart';

import '../../../core/tunes/classics.dart';

class CreditsPage extends StatelessWidget {
  const CreditsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Credits')),
      body: ListView(
        key: const Key('creditsList'),
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: [
          Text('Music', style: t.titleMedium),
          const SizedBox(height: 4),
          Text(
            'Scores from the Mutopia Project (www.mutopiaproject.org), '
            'compiled to MIDI with LilyPond. The coil versions are changed: '
            'reduced to melody and bass and transposed by octaves to fit '
            'the coil. Originals are unchanged. Own arrangements are by '
            'Tesla MIDI and public domain.',
            style: t.bodySmall,
          ),
          for (final c in classics)
            ListTile(
              key: Key('credit_${c.id}'),
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text('${c.title}, ${c.composer}'),
              subtitle: Text(
                [
                  c.source,
                  if (c.typesetter.isNotEmpty) 'typeset by ${c.typesetter}',
                  c.license,
                  if (c.licenseUrl.isNotEmpty) c.licenseUrl,
                ].join(' · '),
              ),
            ),
          const Divider(height: 28),
          Text('Typeface', style: t.titleMedium),
          const SizedBox(height: 4),
          Text(
            'Barlow and Barlow Semi Condensed, SIL Open Font License 1.1.',
            style: t.bodySmall,
          ),
        ],
      ),
    );
  }
}

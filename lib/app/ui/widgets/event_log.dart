/// Raw event log (music-and-profiles.md §4): the last safety decisions,
/// newest first, coloured by verdict.
library;

import 'package:flutter/material.dart';

import '../../../core/safety/safety_engine.dart';
import '../theme.dart';

class EventLogView extends StatelessWidget {
  final List<({double time, Verdict verdict})> entries;
  final double? height;
  const EventLogView({super.key, required this.entries, this.height = 240});

  @override
  Widget build(BuildContext context) {
    if (entries.isEmpty) {
      return Text(
        'Nothing yet: start output.',
        style: Theme.of(context).textTheme.bodySmall,
      );
    }
    final shown = entries.reversed.take(200).toList();
    return Container(
      key: const Key('eventLog'),
      height: height,
      decoration: BoxDecoration(
        color: Tokens.display,
        borderRadius: BorderRadius.circular(Tokens.displayRadius),
        border: Border.all(color: Tokens.displayFrame),
      ),
      child: ListView.builder(
        itemCount: shown.length,
        itemBuilder: (context, i) {
          final e = shown[i];
          final (label, color) = switch (e.verdict) {
            Verdict.accepted => ('sent', Tokens.traceYellow),
            Verdict.droppedGap => ('dropped: gap', Tokens.traceCyan),
            Verdict.droppedLimit => ('dropped: limit', Tokens.stopRed),
          };
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
            child: Text(
              '${e.time.toStringAsFixed(5)} s  $label',
              style: TextStyle(
                color: color,
                fontSize: 13,
                fontFeatures: tabular,
              ),
            ),
          );
        },
      ),
    );
  }
}

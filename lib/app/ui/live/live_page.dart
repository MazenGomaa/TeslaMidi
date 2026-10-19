/// Live (screens.md §3), one screen without scrolling (user 2026-10-15):
/// profile and MIDI input on one row, Start/Stop with the note readout, the
/// meter, and the keyboard taking the rest of the height.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/midi/channel_info.dart' show noteName;
import '../../live/live_controller.dart';
import '../../player/player_controller.dart';
import '../player/profile_chip.dart';
import '../theme.dart';
import '../widgets/tab_listenable_builder.dart';
import 'keyboard.dart';

class LivePage extends StatefulWidget {
  final LiveController live;
  final PlayerController player;
  const LivePage({super.key, required this.live, required this.player});

  @override
  State<LivePage> createState() => _LivePageState();
}

class _LivePageState extends State<LivePage> {
  @override
  void initState() {
    super.initState();
    unawaited(widget.live.refreshDevices());
  }

  @override
  Widget build(BuildContext context) {
    final live = widget.live;
    final player = widget.player;
    return TabListenableBuilder(
      listenable: Listenable.merge([live, player, live.arm]),
      builder: (context) {
        final c = live.counters;
        final safety = player.profile.effectiveSafety().settings;
        final open = live.devices.where((d) => d.open).firstOrNull;
        return Scaffold(
          body: Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Text('Live', style: Theme.of(context).textTheme.titleLarge),
                    const SizedBox(width: 10),
                    Flexible(child: ProfileChip(player: player)),
                    const Spacer(),
                    // Flexible: a long device name is cut, never overflows
                    // the header at 360 dp (review M13).
                    Flexible(
                      flex: 2,
                      child: TextButton.icon(
                        key: const Key('midiButton'),
                        onPressed: () => _devices(context),
                        icon: Icon(
                          open == null ? Icons.piano_off : Icons.piano,
                          size: 20,
                        ),
                        label: Text(
                          open == null ? 'MIDI' : open.name,
                          overflow: TextOverflow.ellipsis,
                          maxLines: 1,
                        ),
                      ),
                    ),
                  ],
                ),
                if (live.message != null)
                  Text(
                    live.message!,
                    key: const Key('liveMessage'),
                    maxLines: 2,
                    style: const TextStyle(color: Tokens.hazard, fontSize: 13),
                  ),
                const SizedBox(height: 6),
                SizedBox(
                  height: 52,
                  child: Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          key: const Key('liveStart'),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(52),
                            backgroundColor: live.running
                                ? Tokens.control
                                : Tokens.legend,
                            foregroundColor: live.running
                                ? Tokens.legend
                                : Tokens.panel,
                          ),
                          onPressed: live.running
                              ? () => live.stop()
                              : (live.arm.armed ? live.start : null),
                          icon: Icon(
                            live.running ? Icons.stop : Icons.play_arrow,
                          ),
                          label: Text(
                            live.running
                                ? 'Stop live'
                                : (live.arm.armed
                                      ? 'Start live'
                                      : 'Arm to play'),
                            style: const TextStyle(fontSize: 16),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Container(
                          height: 52,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          decoration: BoxDecoration(
                            color: Tokens.display,
                            borderRadius: BorderRadius.circular(
                              Tokens.displayRadius,
                            ),
                            border: Border.all(color: Tokens.displayFrame),
                          ),
                          alignment: Alignment.centerLeft,
                          child: Text(
                            live.sounding.isEmpty
                                ? '–'
                                : live.sounding
                                      .map(
                                        (n) =>
                                            '${noteName(n.note)} ${n.frequency.toStringAsFixed(1)} Hz',
                                      )
                                      .join('  '),
                            key: const Key('liveReadout'),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Tokens.traceYellow,
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              fontFeatures: tabular,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      '${live.bps}',
                      key: const Key('liveBps'),
                      style: Theme.of(context).textTheme.displaySmall,
                    ),
                    const SizedBox(width: 6),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(
                        'BPS of ${safety.effectiveMaxBps.round()}'
                        '${safety.onTime == null ? '' : '\nduty ${(live.bps * safety.onTime! * 100).toStringAsFixed(1)} %'}',
                        style: const TextStyle(fontSize: 12, height: 1.1),
                      ),
                    ),
                    Expanded(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: Text(
                          'Sent ${c?.sent ?? 0}  Gap ${c?.droppedGap ?? 0}  '
                          'Limit ${c?.droppedLimit ?? 0}'
                          '${delayText(live.delay)}',
                          key: const Key('liveCounters'),
                          textAlign: TextAlign.right,
                          style: const TextStyle(
                            fontSize: 13,
                            fontFeatures: tabular,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                _KeyboardBar(live: live),
                Expanded(
                  child: PianoKeyboard(
                    base: live.keyboardBase,
                    held: live.heldKeys,
                    sounding: {for (final n in live.sounding) n.note},
                    onDown: live.keyDown,
                    onUp: live.keyUp,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _devices(BuildContext context) => showModalBottomSheet<void>(
    context: context,
    backgroundColor: Tokens.panel,
    builder: (_) => ListenableBuilder(
      listenable: widget.live,
      builder: (context, _) => _DeviceSheet(live: widget.live),
    ),
  );
}

class _KeyboardBar extends StatelessWidget {
  final LiveController live;
  const _KeyboardBar({required this.live});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        IconButton(
          key: const Key('octaveDown'),
          tooltip: 'Octave down',
          onPressed: live.keyboardBase > 12 ? () => live.shiftOctave(-1) : null,
          icon: const Icon(Icons.chevron_left),
        ),
        Text(
          'C${live.keyboardBase ~/ 12 - 1}–C${live.keyboardBase ~/ 12 + 1}',
          style: const TextStyle(fontFeatures: tabular),
        ),
        IconButton(
          key: const Key('octaveUp'),
          tooltip: 'Octave up',
          onPressed: live.keyboardBase < 96 ? () => live.shiftOctave(1) : null,
          icon: const Icon(Icons.chevron_right),
        ),
        const Spacer(),
        // Hold to sustain, like a pedal.
        Listener(
          onPointerDown: (_) => live.setPedal(true),
          onPointerUp: (_) => live.setPedal(false),
          onPointerCancel: (_) => live.setPedal(false),
          child: Container(
            key: const Key('pedal'),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
            decoration: BoxDecoration(
              color: live.pedal ? Tokens.legend : Tokens.control,
              borderRadius: BorderRadius.circular(Tokens.radius),
            ),
            child: Text(
              'Sustain',
              style: TextStyle(
                color: live.pedal ? Tokens.panel : Tokens.legend,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _DeviceSheet extends StatelessWidget {
  final LiveController live;
  const _DeviceSheet({required this.live});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text('MIDI input', style: t.titleMedium)),
                if (live.midi != null && live.midiAvailable)
                  TextButton.icon(
                    key: const Key('scanBle'),
                    onPressed: live.scanning ? null : live.scan,
                    icon: live.scanning
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.bluetooth_searching),
                    label: Text(live.scanning ? 'Scanning' : 'Scan Bluetooth'),
                  ),
              ],
            ),
            if (live.midi == null || !live.midiAvailable)
              Text(
                'MIDI input is not available on this phone. Use the '
                'on-screen keyboard.',
                style: t.bodySmall,
              )
            else if (live.devices.isEmpty)
              Text(
                'Connect a USB MIDI keyboard (USB-C adapter) or scan for a '
                'Bluetooth MIDI device.',
                style: t.bodySmall,
              ),
            for (final d in live.devices)
              ListTile(
                key: Key('midi_${d.id}'),
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  d.kind == 'usb'
                      ? Icons.usb
                      : (d.kind == 'bluetooth' ? Icons.bluetooth : Icons.piano),
                ),
                title: Text(d.name),
                subtitle: Text(d.open ? 'Connected' : d.kind),
                trailing: d.open
                    ? TextButton(
                        onPressed: live.closeDevice,
                        child: const Text('Disconnect'),
                      )
                    : TextButton(
                        onPressed: () => live.openDevice(d.id),
                        child: const Text('Connect'),
                      ),
              ),
            const SizedBox(height: 8),
            Text(
              'Bluetooth output adds delay; a wired USB-C audio adapter is '
              'faster.',
              style: t.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

/// "Delay: app 25 ms · total 480 ms" (second line), or empty.
String delayText(({double buffered, double? total})? d) {
  if (d == null) return '';
  final app = (d.buffered * 1000).round();
  final total = d.total;
  return '\nDelay: app $app ms'
      '${total == null ? '' : ' · total ${(total * 1000).round()} ms'}';
}

/// Live (docs/design.md §4, screens.md §3): input device picker, the
/// keyboard, sustain, the same profile, meter and safety as the player, and
/// a note that Bluetooth adds delay.
library;

import 'package:flutter/material.dart';

import '../../../core/midi/channel_info.dart' show noteName;
import '../../../core/profile/profile.dart';
import '../../live/live_controller.dart';
import '../../player/player_controller.dart';
import '../theme.dart';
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
    widget.live.refreshDevices();
  }

  @override
  Widget build(BuildContext context) {
    final live = widget.live;
    final player = widget.player;
    return ListenableBuilder(
      listenable: Listenable.merge([live, player, live.arm]),
      builder: (context, _) {
        final t = Theme.of(context).textTheme;
        final c = live.counters;
        final limit = player.profile.effectiveSafety().settings.effectiveMaxBps;
        return Scaffold(
          appBar: AppBar(title: const Text('Live')),
          body: Column(
            children: [
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  children: [
                    if (live.message != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                          live.message!,
                          key: const Key('liveMessage'),
                          style: const TextStyle(color: Tokens.hazard),
                        ),
                      ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<Profile>(
                      key: const Key('liveProfile'),
                      initialValue: player.profile,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Profile'),
                      items: [
                        for (final x in player.profiles)
                          DropdownMenuItem(
                            value: x,
                            child: Text(
                              x.name,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (x) =>
                          x == null ? null : player.selectProfile(x),
                    ),
                    const SizedBox(height: 12),
                    _Devices(live: live),
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 64,
                      child: FilledButton.icon(
                        key: const Key('liveStart'),
                        style: FilledButton.styleFrom(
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
                          live.running ? 'Stop live' : 'Start live',
                          style: const TextStyle(fontSize: 20),
                        ),
                      ),
                    ),
                    if (!live.arm.armed)
                      const Padding(
                        padding: EdgeInsets.only(top: 4),
                        child: Text(
                          'Arm to play live.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Tokens.legendDim),
                        ),
                      ),
                    const SizedBox(height: 12),
                    Container(
                      height: 56,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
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
                                  .join('   '),
                        key: const Key('liveReadout'),
                        style: const TextStyle(
                          color: Tokens.traceYellow,
                          fontSize: 20,
                          fontWeight: FontWeight.w600,
                          fontFeatures: tabular,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          '${live.bps}',
                          key: const Key('liveBps'),
                          style: t.displaySmall,
                        ),
                        const SizedBox(width: 8),
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Text(
                            'BPS of ${limit.round()}'
                            '${player.profile.safety.onTime == null ? '' : '   duty ${(live.bps * player.profile.safety.onTime! * 100).toStringAsFixed(1)} %'}',
                          ),
                        ),
                      ],
                    ),
                    Text(
                      'Sent ${c?.sent ?? 0}   Gap ${c?.droppedGap ?? 0}   '
                      'Limit ${c?.droppedLimit ?? 0}',
                      key: const Key('liveCounters'),
                      style: const TextStyle(fontFeatures: tabular),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Bluetooth adds delay; a wired USB-C audio adapter is '
                      'faster.',
                      style: t.bodySmall,
                    ),
                  ],
                ),
              ),
              _KeyboardBar(live: live),
              SizedBox(
                height: 150,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: PianoKeyboard(
                    base: live.keyboardBase,
                    held: live.heldKeys,
                    sounding: {for (final n in live.sounding) n.note},
                    onDown: live.keyDown,
                    onUp: live.keyUp,
                  ),
                ),
              ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }
}

class _KeyboardBar extends StatelessWidget {
  final LiveController live;
  const _KeyboardBar({required this.live});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          IconButton(
            key: const Key('octaveDown'),
            tooltip: 'Octave down',
            onPressed: live.keyboardBase > 12
                ? () => live.shiftOctave(-1)
                : null,
            icon: const Icon(Icons.chevron_left),
          ),
          Text(
            'C${live.keyboardBase ~/ 12 - 1}–C${live.keyboardBase ~/ 12 + 1}',
            style: const TextStyle(fontFeatures: tabular),
          ),
          IconButton(
            key: const Key('octaveUp'),
            tooltip: 'Octave up',
            onPressed: live.keyboardBase < 96
                ? () => live.shiftOctave(1)
                : null,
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
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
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
      ),
    );
  }
}

class _Devices extends StatelessWidget {
  final LiveController live;
  const _Devices({required this.live});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    if (live.midi == null || !live.midiAvailable) {
      return Text(
        'MIDI input: not available on this phone. Use the keyboard below.',
        style: t.bodySmall,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text('MIDI input', style: t.titleMedium)),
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
        if (live.devices.isEmpty)
          Text(
            'Connect a USB MIDI keyboard (USB-C adapter) or scan for a '
            'Bluetooth MIDI device.',
            style: t.bodySmall,
          ),
        for (final d in live.devices)
          ListTile(
            key: Key('midi_${d.id}'),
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
      ],
    );
  }
}

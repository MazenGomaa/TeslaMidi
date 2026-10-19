/// Help (screens.md §6): the coil background, signal and limits in plain
/// words, Bluetooth tips, and the required safety text (safety-engine.md §7,
/// signal-design.md §6).
library;

import 'package:flutter/material.dart';

/// Required wording (safety-engine.md §7). Tests check it is shown.
const requiredSafetyText =
    'These limits cover only this app\'s audio. They are not a substitute '
    'for hardware protection (a duty limiter and over-current detection in '
    'the coil). Other apps\' sounds also reach the coil and bypass these '
    'limits.';

/// How to choose the output polarity (open item, user 2026-10-19): shown in
/// Help and from Settings → Output → "How to choose".
const polarityGuide = <String>[
  'The interrupter fires when the audio goes up through its threshold. '
      'The app\'s pulse goes up first, then down. Some Bluetooth receivers '
      'flip the signal, so the pulse arrives down first: then choose '
      'Inverted. Your first receiver needed Inverted.',
  'With a scope: play Library → Test files → Single pulse every second and '
      'look at the interrupter\'s audio input. It must show a short step up '
      'first, then the dip. Down first: switch the setting. Then check the '
      'interrupter output: exactly one burst per pulse.',
  'Without a scope (coil power OFF, interrupter on): play the single '
      'pulses at the lowest volume and raise the volume one step at a time '
      'until the interrupter fires every second (watch its fiber-optic LED). '
      'Note that volume, switch the polarity and repeat. The setting that '
      'fires at the lower volume is the right one: the wrong one fires on '
      'the smaller second step, needs more volume and is often jittery.',
  'Check again after changing the receiver, the phone or the cable: the '
      'setting belongs to that chain, not to the coil.',
];

class HelpPage extends StatelessWidget {
  const HelpPage({super.key});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    Widget h(String s) => Padding(
      padding: const EdgeInsets.only(top: 20, bottom: 6),
      child: Text(s, style: t.titleMedium),
    );
    Widget p(String s) =>
        Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(s));
    return Scaffold(
      appBar: AppBar(title: const Text('Help')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
        children: [
          h('Safety first'),
          p(requiredSafetyText),
          p(
            'The app starts disarmed. Nothing is output until you arm. Stop '
            'silences the output at once and disarms. The app also stops and '
            'disarms when another app takes the audio, when the output '
            'device changes, when headphones or the receiver disconnect, and '
            'when the screen is turned off. While armed the screen stays on.',
          ),
          h('How the coil uses the sound'),
          p(
            'The interrupter fires one burst each time the audio crosses its '
            'threshold. The burst length is set by the interrupter\'s on-time '
            'knob, not by the app. The pitch you hear is the number of bursts '
            'per second (BPS).',
          ),
          p(
            'So the app does not send music as sound waves. Every note becomes '
            'a train of short pulses, all notes are merged into one stream, '
            'and the safety limits decide which pulses are sent.',
          ),
          p(
            'Duty = BPS × on-time. High duty heats the power transistors. Keep '
            'the on-time knob low when you raise BPS, and start every new song '
            'at low power.',
          ),
          h('The limits'),
          p(
            'Max BPS: the average pulse rate. Pulses above it are dropped, '
            'never delayed. Burst allowance: how many pulses can come early '
            'in a burst. Minimum gap: no two pulses closer than this.',
          ),
          p(
            'High notes and many voices need more BPS. When the limit is '
            'reached, notes get thinned: they sound rougher, not louder. The '
            'red bars on the player display show where pulses were dropped.',
          ),
          h('First runs'),
          p(
            'Start with the Bring-up profile, the interrupter\'s on-time knob '
            'at its minimum and the phone volume at a normal level. Use the '
            'test files in the Library with a scope on the interrupter before '
            'running the coil.',
          ),
          h('Output polarity'),
          for (final s in polarityGuide) p(s),
          h('Bluetooth and phone settings'),
          p(
            'Turn off the equaliser, Dolby and other sound enhancement. Turn '
            'off absolute volume if pulses are unreliable. Keep the phone '
            'volume below your warning level: high volume can fire extra '
            'bursts that the limits do not count.',
          ),
          p(
            'Close other media apps and use Do Not Disturb. Do Not Disturb '
            'silences notification sounds but not other apps\' media or '
            'alarms; their audio still reaches the coil.',
          ),
          p(
            'Bluetooth adds delay: about half a second with the first test '
            'receiver (by ear; it depends on the receiver). Live mode shows '
            'the delay it can measure. For live playing a wired USB-C audio '
            'adapter is faster. If the first note of a song is missing over '
            'Bluetooth, set Settings → Output → Silence before playing to 1 s '
            'or 2 s.',
          ),
          h('Song settings'),
          p(
            'Per channel: Mute, Solo, Lead (that channel always gets voice '
            '1), Octave and Level. Fit to the note range moves the whole song (never single notes) so most of it fits; As written leaves it alone. Everything is remembered '
            'for each file.',
          ),
          h('Generator'),
          p(
            'A function generator for the bench: a pulse train (or a single '
            'test waveform) at a set frequency, with gate, sweep, vibrato, a '
            'second tone and Shots. It uses the same safety engine, limits '
            'and Arm rules as music. Pass-through and "negative lobe off" '
            'are for special interrupters only; read their notes first.',
          ),
        ],
      ),
    );
  }
}

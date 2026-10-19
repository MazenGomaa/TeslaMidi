# How the coil uses the audio

Background for the developer. Read before writing audio code.

## Interrupter basics
A DRSSTC/SSTC runs its power bridge in short **bursts**. The **interrupter** decides when each burst starts and how long it lasts. The **burst rate is the pitch** you hear. The interrupter sends this on/off signal to the driver over an optical fiber.

Audio-input interrupters come in two kinds. The app must work correctly with **A** and supports **B** only in the Generator (pass-through, M6).

## A. Fixed-burst (default assumption)
Example: the source project's kit interrupter (KB003 kit), confirmed from the schematic.

1. Audio → RC low-pass → AC-coupling capacitor → **comparator** (LM393) biased at mid-supply. Threshold ≈ **+50 mV** above bias, hysteresis ≈ **50 mV** (so the lower trip point is near the bias level; UNVERIFIED: check against the source project's `docs/schematic-notes.md`).
2. Each comparator transition caused by an **upward crossing** triggers a **555 monostable** that makes one burst. Its length, the **on-time** (typically 20–250 µs), is set by a knob on the interrupter.
3. The 555 is **not retriggerable**: edges during a burst are ignored.

Consequences:
- **Volume changes nothing** above the threshold. Any normal phone level fires it.
  - **Not over Bluetooth (device test 1, 2026-10-14):** codec ringing and noise between pulses scale with volume, while the threshold is fixed (≈ 50 mV). A pulse of ≈ 0.9 V puts the threshold at ≈ 5 % of the pulse, where ringing can fire extra bursts. Keep the receiver output low (target to be confirmed by device test 1b, `STATUS.md`).
- **Waveform shape does not change the sound.** Only the **times of upward crossings** matter: one crossing = one burst.
- To fire again, the signal must first fall **below the lower trip point** (re-arm the comparator) and then rise above the threshold. The pulse's negative lobe does this (`signal-design.md`).
- The app **cannot change on-time**; it only chooses **when** bursts start.
- **Duty = bursts per second × on-time.** High duty overheats or destroys the power transistors. The example interrupter has **no duty limit** of its own.

## B. Pass-through
The coil runs **while** the audio is above the threshold, so the app's pulse width **is** the on-time. It must be capped by the app (`safety-engine.md`, `music-and-profiles.md` §4).

Over Bluetooth, lossy codecs smear pulse width, so on-time is not accurate, and widths below ≈ 100 µs may not survive at all. Pass-through should use the **wired** path. The app warns when pass-through is selected with Bluetooth output or an on-time below 100 µs.

## Signal paths
- **Bluetooth (A2DP):** phone → BT audio receiver → interrupter audio input. Adds latency (≈ 0.5 s by ear with one receiver, 2026-10-18; depends on the receiver) and codec artefacts.
- **Wired:** phone → USB-C audio adapter → interrupter audio input. Lower latency, no codec. Whether to document this as an official option is an open item.

## Why ordinary MIDI player apps are a problem
- They synthesise normal instrument waveforms and mix voices. The interrupter turns that into unpredictable pulse patterns: wrong pitches and uncontrolled extra bursts.
- Some play **ads with loud audio**, which goes straight to the coil. In the source project, that was one of the conditions around an IGBT failure.

This app plays no audio other than what the user loaded, needs no network, and has no ads.

## Audience
The app must work for **any** coil owner. Most have no scope and do not know their on-time, so the normal UI works in **pulses per second (BPS)**; on-time is an advanced setting (profile editor → Advanced).

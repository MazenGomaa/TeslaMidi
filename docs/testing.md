# Testing

## 1. Unit tests (run with `flutter test`, no device needed)
**Parser**
- Generated MIDI: tempo changes, running status, overlapping same-pitch notes, note-on velocity 0, format 0 and 1, `.rmi` wrapper.
- Rejections with clear messages: format 2, SMPTE division, truncated/malformed files (no crash).
- A few real public-domain files.

**Voices**
- Voice allocation for each priority mode (highest, lowest, newest, outer).
- Transpose, whole-song range fit (octaves / any key), notes outside the range play as written, pitch bend with RPN range, sustain.

**Safety engine** (property tests over random event streams and random valid settings; invariants from `safety-engine.md` §6):
- BPS bound in every window; minimum gap never violated.
- With on-time set: duty bound over any window ≥ the burst allowance (`Max duty × window + duty-bucket size + one on-time`).
- Buckets never smaller than one pulse / one on-time.
- Accepted pulse times are unchanged input times (dropped, never shifted).
- Deterministic.
- Hard ranges clamp on profile load/import; minimum gap is raised to `P + S` when needed.

**Renderer**
- Zero sum per pulse (within float rounding), including the fractional first sample.
- Exact zero between pulses and in silence; pulses never overlap.
- **Comparator simulation:** run the output through a comparator model with hysteresis (upper trip T, lower trip T − H) and count upward-crossing triggers. Exactly **one trigger per accepted pulse**:
  - on the raw output, for T from 5 % to 50 % of the pulse amplitude;
  - after a **codec-like low-pass** (linear-phase FIR, cutoff ≈ 16 kHz, so it rings like a lossy codec), for T from 10 % to 50 %.
  - Use H = T (lower trip at bias), as in the source project's interrupter (UNVERIFIED, `hardware.md`).
  - Through the **KB0032 interrupter input** (R10/C10 ≈ 2.1 kHz low-pass, C9 ≈ 15 Hz high-pass, LM393 +50 mV with ≈ 50 mV hysteresis; Q-D2, values from the interrupter schematic): one trigger per pulse in both polarities from 0.1 to 1.5 V peak for the default pulse (custom shapes from 0.4 to 1 V), raw and after the codec low-pass; constant delay (spread ≤ 2 samples); nothing below the threshold.
- Fractional edge: for a note between whole-sample periods, the mean interval between rendered edges matches the note period to within 1 µs over a long run.
- Fractional edge, per edge: after the codec-like low-pass, every edge is within 2 µs of its event time (the mean-interval check alone also passes with whole-sample edges).
- Output polarity: inverted output is the exact negation (silence stays +0.0); inverted output through an inverting receiver fires once per pulse at the event time.
- Mono: both channels identical.

**Architecture**
- No file in the synth core imports `package:flutter/`.
- Release merged manifest contains no `android.permission.INTERNET` (`tool/check_release_permissions.sh`; there is no CI, the agent runs it for every release APK).

- **Live mode (M3):** live output equals the file path sample for sample for the same notes; first 0.5 s exact zero; limits hold; sustain; profile change carries the safety state; MIDI byte parser (running status, real-time bytes, SysEx). App: Arm needed, low-latency start, player and live exclusive, focus loss / notification Stop disarm.
- **Tools (M4):** WAV header; forced sample rate.
- **Review fixes (M9–M11):** one output owner (a start overtaken by another source, double tap, Pause / Disarm during a start, a load never stops live mode, noisy and notification Stop disarm, Stop everywhere); live keeps a sounding pulse's shape and sign across a profile / polarity change; generator mode switch never cuts a cycle or overlaps a pulse; on-time ≤ 0 / NaN = not set; slider drags coalesce passes and the newest settings win; played timeline segments are freed with counters unchanged; load errors never leave "loading"; unreadable store files never block the start; overlapping writes; hidden tabs do not rebuild; profile editor validates the pulse fields; live retunes held notes on a profile change.
- **Player and library (M7):** disarm while playing → Paused with silence; opening a song while one plays; Clear Recent keeps the open song, last-song copy and song settings; fit/edits text; lead-in clamp (0.5–2 s) and exact zero for that long in player, live and generator; the display waits for sound; drag-to-seek (silence while dragging, snap to a voiced note, resume); playlists (wrap, previous after 3 s = start, next keeps playing, Repeat All, Recent fallback, unreadable entry); folder pick / list / remember / lost access; UI: folder → song → ⏭, transport fits 360 dp.
- **All Voices + tracks (M8):** every held note gets a voice up to 16, beyond that the priority picks; All Voices uses the RP1-minimum limits inside the hard ranges (duty ≤ 5 %); a dense chord on All Voices keeps the gap and BPS invariants (dropped, not delayed); profile JSON `"all"` round trip and clamp; track mute/solo on one channel (both channel and track must be audible); song settings JSON; UI: Tracks only for multi-track files, editor offers All.
- **Library classics:** catalog matches the asset files; licenses only PD / CC BY / CC BY-SA with URL and typesetter for CC; every coil version inside 65–392 Hz, at most two notes at a time, needs no app shift, drops < 12 % on the KB0032 duet; every original parses. UI: open coil and original, credits list them.
- **Generator (M6):** exact frequency (anchor + count), first 0.5 s exact zero, no double pulse on a frequency change, tone off / silence give exact zero, shots, time and count gate, sweep end points, vibrato bounds, second tone merges and the BPS/gap invariants hold, settings clamp to the hard ranges and the gap rule, a shorter pulse after a change never starts inside a longer one, lobe off (+A then zero), pass-through width and blockers, waveform mode (±A only, dropped cycles zero, one voice), JSON and preset round-trip, scope. App: Arm needed, low latency, blockers stop a start, settings and presets saved, generator / live / player exclusive, Shot, focus loss, copy from a profile. UI: Generator tab start/stop and all settings tabs, fits 360 dp without overflow, no hidden options (7 taps do nothing), sample rate in Settings shows the warning strip.

## 2. Golden tests
Rendered stats (pulse counts, drops by reason) for each built-in tune × each built-in profile. Stored as a checked-in file; a change must be reviewed, not just regenerated.

## 3. Device tests (manual; record results in `STATUS.md`)
1. **Phone → Bluetooth receiver → scope, no coil.**
   - Single pulse every 1 s, then notes at 62, 196, 392 and 988 Hz (`tool/device_test_1/`).
   - Check: one clean rising edge per event, no extra crossings between pulses, for each codec the phone offers.
   - Note the latency (tap-to-pulse in live mode) and the receiver's output amplitude.
   - Repeat with the wired adapter if available.
2. **On a coil, low power.** Bring-up profile, on-time knob low: scale tune, then a real song. Watch for skipped notes, extra bursts, heat.

## 4. Per-milestone checks
Each milestone in `STATUS.md` lists which of the above must pass before it's done. `flutter analyze` clean and `flutter test` green are always required.

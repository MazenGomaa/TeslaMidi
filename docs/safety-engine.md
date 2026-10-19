# Safety engine (requirements)

All limits act on **pulse events** before audio is rendered, in every mode: file, live, generator (pulses, waveforms, pass-through, lobe off). No output path bypasses this engine. Changing a default or hard range here needs the user's approval.

## 1. Limits

| Rule | Where set | Default | Hard range |
|---|---|---|---|
| **Max BPS** (average bursts per second) | normal UI | 400 | 10–2000 |
| **Burst allowance** (token-bucket size, expressed as time at Max BPS) | normal UI | 20 ms | 5–100 ms |
| **Minimum gap** between burst starts | normal UI | **0.6 ms** | **0.3–20 ms**, and ≥ pulse length P + settle margin S (§2) |
| Max duty % (only when on-time is set) | profile editor → Advanced; Generator → Limits | 5 % | 0.5–10 % |
| On-time (the interrupter's burst length; turns on the duty rule) | profile editor → Advanced; Generator → Limits | not set | **10–300 µs** (user approval 2026-10-19, Q-S3); ≤ 0 / NaN = not set |

Hard ranges are enforced in the core, not only in the UI: values outside them are clamped when a profile is loaded or imported, and the clamp is reported.

## 2. Rules
- **Token bucket (BPS).** Tokens refill at Max BPS. The bucket holds `max(1, MaxBPS × allowance)` pulses (default 400 × 20 ms = 8; never less than one pulse, so low limits still play, approved 2026-10-14). Burst allowance is the bucket size, not a duration: at the peak rate the default bucket empties in ≈ 6 ms. A pulse that finds no token is **dropped**, never delayed (delaying shifts timing and makes noise).
- **Duty bucket (only when on-time is set).** A second bucket counts on-time against Max duty with the same allowance window; it holds `max(on-time, Max duty × allowance)`. A pulse must pass **both** buckets; the stricter wins.
- **Minimum gap.** A pulse closer than the gap to the previous **accepted** pulse is dropped. Events in the same sample were already merged into one (`signal-design.md` §2).
- **Gap vs. pulse length.** The minimum gap must be ≥ `P + S` (pulse length + 50 µs settle margin; default 450 + 50 = 500 µs), so rendered pulses never overlap. The profile editor shows an error and won't save a profile that breaks this; the core raises the gap to `P + S` as a backstop and reports it.
- **Gap vs. on-time.** The gap must stay above the longest on-time an interrupter can make (fixed-burst kits: up to ≈ 250 µs), plus margin. That's why the floor is 0.3 ms.
- The effective peak rate is at most `1 / minimum gap` (default ≈ 1667 bursts/s), whatever Max BPS says.

## 3. Pitch, BPS and warnings
- **Pitch is the burst rate**: one voice at f Hz needs f BPS. If Max BPS is below the notes being played, high notes get thinned (rougher, quieter).
- The profile editor shows an **informational** note (not an error, not blocking) when `max note frequency × voices > Max BPS`: "dense passages and high notes will be thinned by the limit". Most built-in polyphonic profiles show this note by design.
- Raising Max BPS above **800** shows a one-time warning on the page (no system dialogs).
- Help text gives the duty relation: **duty = BPS × on-time**, e.g. 400 BPS × 100 µs = 4 % (calculated). That's why users start with the interrupter's on-time knob low.
- Duty example for the profile Advanced help (the source project's coil, not a default): on-time ≈ 180 µs at the 5 % default Max duty allows ≈ 277 BPS (calculated). Setting on-time can therefore lower the effective limit below Max BPS; the UI shows the effective limit.

## 4. Arm, stop and output control
- **Arm switch.** Nothing is output until the user arms. Disarmed:
  - on app start;
  - on output-device change (Bluetooth device connected/disconnected/switched, wired adapter plugged/unplugged);
  - on audio-focus loss of any kind (`signal-design.md` §6);
  - when the **screen goes off** (power button; `ACTION_SCREEN_OFF`), whether or not anything plays: output stops at once with exact zero and the app disarms, natively and in Dart (user decision 2026-10-19: the screen never times out while armed, so it only goes off on purpose, and the app must not keep playing then);
  - after the **auto-disarm time** with no output: Settings → Output → Auto-disarm, **default 20 s**, choices 10 s / 20 s / 1 min / 5 min / 10 min, no "never" (user decision 2026-10-18; was a fixed 10 min). "No output" = nothing playing: a paused or finished song is idle; live mode and the generator count as output while they run. Checked every second.
  - While armed, the **screen stays on** (`FLAG_KEEP_SCREEN_ON`; no dim, no lock); disarmed, the phone's own timeout applies (user 2026-10-18).
- **Stop.** A large, always-visible Stop button. Also stop on `ACTION_AUDIO_BECOMING_NOISY` (headphones / Bluetooth disconnect). A **disarm while playing** (the rail switch, idle timeout) pauses the player at its position with exact zero (2026-10-18; before, the player stayed "playing" without output). Stopping outputs exact zero immediately (no fade) and **disarms** (user decision 2026-10-14), including the stop on `BECOMING_NOISY` and the notification Stop; both disarm on the native side too, not only via Dart (M9).
- **One source at a time.** The player, live mode and the generator never output together: each claims the one output, and the claim stops the previous holder before anything else happens (M9; before, a start still waiting on Android could miss a stop, so two separately checked streams could share the track). Pause (the Play/Pause button) keeps the app armed.
- **Start silence.** 0.5 s of exact zero before any song, and after a seek or resume. After at least one burst allowance of silence the buckets start full. Output → **Silence before playing** (2026-10-18) can lengthen it to 1 s or 2 s for player, live and generator (some Bluetooth receivers clip the first notes while waking up); 0.5 s stays the default and the minimum (`clampLeadIn`, 0.5–2 s).
- **Defaults are conservative and apply to every new install.** Imported profiles go through the same clamping.

## 5. Counters
Shown in the player and live screens: pulses sent, dropped by gap, dropped by limit (BPS or duty), and a live BPS meter (plus duty % when on-time is set).

## 6. Invariants (unit-tested, `testing.md`)
For any input event stream and any valid settings:
1. Accepted pulses in any window of length t ≤ `MaxBPS × t + bucket size` (+1 for boundary rounding).
2. No two accepted pulses are closer than the minimum gap.
3. With on-time set: total on-time over any window ≥ the burst allowance ≤ `Max duty × window + duty-bucket size` (+ one on-time). (Corrected 2026-10-14: a token bucket can exceed the average by its size, as in invariant 1.)
4. Accepted pulse times equal their input event times exactly (dropped, never shifted).
5. The engine is deterministic: the same input and settings give the same output.

## 7. Help-screen text (required)
These limits cover **only this app's audio**. They are not a substitute for hardware protection (a duty limiter and over-current detection in the coil). Other apps' sounds also reach the coil and bypass these limits.

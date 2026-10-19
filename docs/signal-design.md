# Signal design

The most important doc. Read `hardware.md` first.

## 1. Output = one merged pulse train
- For every active note, compute the times at which that note wants a burst: one per period of the note's frequency.
- Merge all notes into **one** stream of pulse events, pass it through the safety engine (`safety-engine.md`), and render each **accepted** event as **one short audio pulse** with exactly **one sharp upward edge**.
- **Never sum waveforms.** Summed squares or sines create extra and missing crossings → wrong pitches and uncontrolled extra bursts.

## 2. Note → burst times
- Note frequency = `440 × 2^((note − 69 + transpose + bend) / 12)`, played as is: no single note is moved or dropped; the whole song may be shifted into the note range (`music-and-profiles.md`).
- One **phase accumulator per voice**, advanced in double precision; a burst event is emitted each time the phase wraps. The event time is the exact (fractional-sample) wrap time.
- Pitch bend changes the accumulator rate without resetting phase.
- A newly started note fires its first burst at note-on, **unless it takes over a voice whose next burst is still pending** (legato, a melody note replacing a bass note in a short rest, a rest shorter than one period). Then it continues that voice's phase, like pitch bend: the old voice's remaining fraction of a cycle is played at the new frequency, so the interval from the last old burst to the first new one lies between the two periods. Restarting at note-on there gave an interval as short as a few µs (a double pulse, heard as a click; 40–60 % of note changes in real songs, some dropped by the gap check). The onset moves by at most one period of the new note. (2026-10-15)
- Events from different voices that fall in the **same sample** merge into one event (one burst).
- Each event carries: time (seconds, fractional), source voice/note, velocity, and a pulse-width field. In fixed-burst mode the width is the profile's W; the field exists so the future mode (`architecture.md` §5) can supply a width per (note, velocity, envelope).

## 3. Pulse shape
Default numbers are in the table; W, lobe ratio and ramp are in the profile editor (Advanced) and the Generator.

```
 +A ┌──────┐
    │      │
  0 ┘      │                ╱‾‾‾‾ 0 (exact zero)
           │              ╱
 −L        └─────────────╱
    |<-W->|<----H---->|<R>|
```

| Part | Symbol | Default | Range |
|---|---|---|---|
| Amplitude (output level) | A | 0.8 of full scale | 0.05–1 (normal UI) |
| Positive width | W | **150 µs** | 100–1000 µs (profile Advanced) |
| Lobe ratio | k = L/A | 0.6 | 0.3–1.0 (profile Advanced) |
| Lobe return ramp | R | 100 µs | 50–300 µs (profile Advanced) |
| Lobe hold | H | computed | ≥ 0 |
| Settle margin after pulse | S | 50 µs | fixed |

**Zero DC (required).** The input is AC-coupled; DC shifts the bias and changes which crossings fire. The lobe area must equal the positive area:

`A·W = L·(H + R/2)`  →  `H = W/k − R/2`. If that is negative, set H = 0 and `R = 2W/k`.

Defaults: H = 150/0.6 − 50 = 200 µs, total pulse length **P = W + H + R = 450 µs**.

After quantising to samples, correct the hold samples so that the **sum of the pulse's samples is exactly zero** (within float rounding). This is a unit-tested property.

**Why the ramp.** Lossy codecs ring by roughly 9 % of any sharp step (UNVERIFIED per codec). The main rising edge is supposed to fire, and ringing right after it is ignored by the 555. A **sharp** return from −L to 0 would overshoot above zero later, possibly after the burst has ended, and could fire an extra burst. So the only sharp upward step in a pulse is the main edge. The downward step from +A to −L is allowed to be sharp: its ringing stays far below the threshold.

**Re-arm.** The negative lobe also takes the signal below the comparator's lower trip point, which re-arms it for the next pulse. Exact-zero silence alone does not guarantee that.

**Fractional edge.** Place the rising edge at the event's fractional sample time: the first sample takes `A × (fraction of that sample after the edge)`. At 48 kHz a whole-sample step is 20.8 µs, which is audible as pitch roughness on high notes. Include this partial sample in the area balance.

**Implementation (M1).** Every sample is *area-sampled*: the mean of the continuous shape over that sample's interval. This gives the fractional first sample above and also handles the +A → −L step, which lands mid-sample too. Values are rounded to float32 (the output format), then the rounding residual is moved into the most negative sample so the samples as output sum to zero (`lib/core/render/pulse_renderer.dart`).

**Pulse fits in the gap.** `P + S ≤ minimum gap` must hold. The profile editor enforces it (`safety-engine.md` §2), and the renderer asserts it.

**Silence is exact digital zero.** No dither, no noise, no fade tails.

W is **not** the coil's on-time in fixed-burst mode. Pass-through mode (Generator only) uses the pulse width as on-time (`music-and-profiles.md` §4).

## 3a. Output polarity
Some receivers invert the signal (device test 1: a test phone + Bluetooth receiver showed the pulse going **down** first). The coil fires on **upward** crossings, so the pulse must arrive at the interrupter going **up** first.
- Setting **Output polarity: Normal / Inverted** on the player screen, default Normal, saved on the device, changeable only while not playing. Inverted negates every pulse sample; silence stays exact +0.0.
- Inverted output through an inverting receiver gives the normal pulse at the coil. A wrong setting still fires once per pulse (on the −A → +L step, W later) but with less margin against codec ringing (`testing.md` comparator tests: normal clean from T ≈ 10 % of A, inverted only from ≈ 15 %).
- Pass-through mode (M4) must not be used with the wrong polarity: the on-time would be H + R instead of W.
- Users without a scope cannot see the polarity. How to choose it without one is an open item (`STATUS.md`).

## 4. Sample rate
- Render at the device's **native output rate** (`AudioManager.getProperty(PROPERTY_OUTPUT_SAMPLE_RATE)`), so Android does not resample. Resampling a sharp edge adds ringing, including ringing *before* the edge.
- Settings → Output → Sample rate can force 44.1 or 48 kHz (a warning strip shows while forced).
- Bluetooth stacks may still resample internally (UNVERIFIED); that's covered by device test 1 (`testing.md`).

## 5. Test waveforms
Square, sawtooth, triangle and sine, **one voice only**, for comparison and troubleshooting. Since M6 they live in the **Generator** (waveform mode; the player no longer has them). They still go through the safety engine: **each cycle is one event**, and a dropped event renders that cycle as exact zero. The waveforms are symmetric around zero (no DC), except a square with a high part other than 50 % (Generator setting), which has DC like any asymmetric wave.

Expected results, to explain in the help screen:
- **Square:** works (one fast crossing per cycle).
- **Saw:** works.
- **Triangle / sine:** slow crossings; codec noise near the threshold can double-fire. The Generator shows a warning for them (Q-S5, 2026-10-19), and pass-through is refused in waveform mode (Q-S4): a pass-through interrupter would stay on for the wave's high part, not the counted on-time.

On a fixed-burst coil, all four sound the same pitch. The pulse train is the default and recommended mode.

## 6. Bluetooth and Android audio
- A2DP latency: ≈ 0.5 s measured by ear with one receiver (2026-10-18); codec and receiver dependent. Files: compensate nothing, just play. Live mode: show a note that Bluetooth adds delay; a wired path (USB-C audio adapter) is faster.
- Lossy codecs (SBC/AAC) low-pass and ring around sharp edges. Ringing that crosses the threshold **between** pulses would fire bursts. Keep W ≥ 100 µs, the amplitude moderate (default 0.8), and the pulse shape above. Test on real codecs (`testing.md`).
- Output **mono**: the same signal on both channels (some receivers only wire one channel).
- **Audio focus:** request `AUDIOFOCUS_GAIN`. On **any** focus loss, including transient and "can duck", stop and disarm. Never duck.
- Help screen tells the user to:
  - turn off equaliser / Dolby / "sound enhancement";
  - turn off absolute-volume features if pulses are unreliable;
  - close other media apps and use **Do Not Disturb**. DND silences notification sounds, but **not** other apps' media or alarms. Other apps' audio still goes to the coil and bypasses this app's limits. The app stops when it loses audio focus, but it cannot stop another app.

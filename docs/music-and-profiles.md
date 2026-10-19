# Music settings, profiles and the generator

## 1. Music settings (normal UI, saved in profiles)
- **Polyphony:** 1–4 voices or **All** (default 1). Test-waveform mode is always 1. **All** (user 2026-10-18) gives every held note a voice, capped at **16** (`MusicSettings.allVoices`) so a file with stuck or pedal-smeared notes cannot slow the renderer; the priority below only matters beyond 16 held notes. Voices are not a safety setting: Max BPS, Max duty and the gap act on the merged stream whatever the count, so more voices means more thinning, never more pulses or duty.
- **Voice priority** when more notes are held than voices:
  - highest
  - lowest
  - newest
  - outer: top note + bottom note, then newest
  - **arpeggio** (M15, 2026-10-19): the voices step through the held notes, highest first, every 30 ms (`MusicSettings.arpeggioStep`), so one coil voice suggests a chord; a lead channel keeps voice 1; with no more notes than voices it plays them all. Same 30 ms grid of playback time in files and live mode. Not a safety setting (the merged stream goes through the same limits). Tuning UNVERIFIED by ear.
- **Note range:** min/max frequency (default 60–400 Hz): what the coil plays well. The song's fit (below) shifts the whole song towards it; notes still outside play as written (fold / drop of single notes was removed in 2026-10-15 and deleted from the code in M11).
- **Fit to the note range** is one per-song choice since 2026-10-15: **As written** (no shift: notes keep their pitch; above the range the safety limit thins them), **Shift song: octaves**, **Shift song: any key** (default). **No mode moves or drops single notes** (user 2026-10-15; "Fold each note" and "Melody only" were removed): the whole song moves and notes still outside the range play as written; live mode never folds either (user 2026-10-15: "it shifts only the out-of-range notes"); high leftovers are thinned by the safety limit, low ones click. The player's display draws notes after the shift (and voiced notes at the pitch played), so a shift is visible. The paragraphs below describe the two shift modes. Originally: **Fit song to the note range** (per song, default on; added 2026-10-15 after a device test): before folding, the whole song is shifted by octaves (within ±36 semitones) so the most *played* time falls inside the range; notes are weighted by how long they actually get a voice. Folding each note on its own breaks the melody when a song is wider than the range (neighbours move by different octaves); the shift keeps the intervals and leaves folding for the few notes still outside. Added to the song's transpose. **Change key if it fits better** (per song, default on, 2026-10-15): the fit may also shift by any number of semitones, which changes the key but keeps every interval; it is used only when it keeps more than 2 % more of the played time in range than the best octave shift (user's songs on KB0032: Megalovania 8 % → 1.4 % of played time folded, Soviet March 21 % → 15 %). `lib/core/synth/range_fit.dart`.
- **Channel controls** (per song, 2026-10-15; modelled on MIDI Clef's channel list): for each channel that has notes: **Mute**, **Solo**, **Lead** (one channel at most: its highest note always gets voice 1 while it plays; the other voices follow the priority), **Octave** −3…+3 (moves that channel before the range fit), **Level** 0–100 % (share of that channel's pulses sent; a coil pulse has one size, so level is pulse density: lower levels sound thinner and rougher, not quieter; 0 % = silent; thinned before the safety engine, deterministic). `MusicSettings.leadChannel / channelOctave / channelLevel`, stored in `SongSettings`.
- **Tracks** (per song, user 2026-10-18: MIDI Clef-style mute per part): Song settings → **Tracks**, shown when at least two file tracks have notes (name, notes, range, channels used). **Mute** and **Solo** per track; solo wins over mute within the track list. A note plays only if its channel *and* its track are audible, so a part that shares a channel with others (several tracks on one channel) can be muted on its own. Files only: live MIDI has no tracks. `MusicSettings.mutedTracks / soloTracks`, `SongSettings.mutedTracks / soloTracks`, `trackSummaries` in `channel_info.dart`.
- **Melody only** (**removed from the app 2026-10-15**; kept in the core, off) (per song, default off since the user's ear test: deleting notes made the rhythm worse; 1-voice profiles only; 2026-10-15): with one voice the highest held note plays, so in a song whose melody, chords and bass share a channel every short melody rest was filled by an accompaniment note (Soviet March at 12 s: melody E4 F4 D4 G4 became E4 A3 F4 A3 D4 A3 G4 A3: a different tune). The app first works out who holds the voice over the whole song, then skips a lower note that only fills a rest **shorter than 0.3 s** and lies **at least 5 semitones below** the melody notes on both sides; the rest stays silent, as in the original. Longer rests, small steps down and the notes after the last melody note still play. On the user's songs it removes ≈ 18 s (Soviet March), 9 s (Megalovania), 1 s (Nyan Cat) of fill-ins. Thresholds tuned on these songs, UNVERIFIED as general rules. `burst_generator.dart` (melodyGapMax, melodyGapInterval).
- **Transpose:** ±36 semitones.
- **Channels:** list of MIDI channels in the song with note count and range; mute/solo per channel; channel 10 (drums) muted by default. Solo wins over mute: with any channel soloed, only soloed channels play.
- **Pitch bend:** on/off; read the RPN 0 bend range (default ±2 semitones).
- **Velocity:**
  - ignore (default);
  - density: drop a share of pulses for quiet notes (before the safety engine): a note sends velocity/127 of its bursts, always including its first. The help notes that this changes the tone.
- **Output level:** 0.05–1 (default 0.8).
- **Tempo:** playback speed 50–200 %. **Loop:** whole song or A–B.

Changing any of these during playback triggers a re-render from the current position (`architecture.md` §3).

## 2. Built-in profiles (read-only, can be duplicated)

| Name | Voices | Max BPS | Range | Note |
|---|---|---|---|---|
| Bring-up | 1 | 400 | 60–400 Hz | first runs, any coil |
| Small SSTC | 1 | 1000 | 80–1000 Hz | |
| Small DRSSTC | 2 (outer) | 700 | 60–700 Hz | thinning expected |
| Medium DRSSTC | 2 (outer) | 500 | 55–600 Hz | thinning expected |
| Chords (careful) | 3 (newest) | 800 | 70–600 Hz | dense chords get thinned by the limit |
| KB0032 DRSSTC | 1 | 400 | 65–392 Hz (MIDI 36–67, C2–G4) | the user's coil; min gap 0.5 ms; Advanced: on-time 124 µs, Max duty 5 %; RP1 knob at ½ or lower |
| KB0032 DRSSTC duet | 2 (outer) | 400, shared | 65–392 Hz | as above; dense parts thinned |
| All Voices | All (16, newest) | 1000, shared | 65–988 Hz | user 2026-10-18; the RP1-minimum limits (on-time 50 µs, Max duty 5 %, gap 0.5 ms); **only with RP1 fully down**; dense chords thinned by design |

All use the safety defaults otherwise (allowance 20 ms, minimum gap 0.6 ms), except the KB0032 profiles and All Voices (minimum gap 0.5 ms = pulse length + settle margin, still above the 250 µs maximum on-time).

**KB0032 derivation** (user, 2026-10-14; calculated, not tested on the coil): on-time is set by the interrupter's RP1 knob: max ≈ 250 µs (measured), ¾ ≈ 150–180 µs, ½ ≈ 124 µs, min ≈ 36 µs (scaled from C12; but the repair log measured the low end as set by the C8 trigger spike, 84 µs, independent of C12 (`issue-log.md` T5.4), so the real minimum is probably ≈ 84 µs, UNVERIFIED with C12 = 2.2 nF). Duty = BPS × on-time; target 5 % (same as the default of the *planned* hardware duty limiter, which is **not built yet** (PC repo `projects/drsstc-repair/docs/state.md`, 2026-10-15), so this app's limit is the coil's only duty protection in music mode) → 5 % / 124 µs ≈ 400 BPS. At RP1 ¾ the same 400 BPS gives ≈ 6–7 % duty, at max ≈ 10 %. G4 (392 Hz) on one voice stays under 400 BPS, so it is never thinned; below C2 (65 Hz) notes sound like separate clicks. The 555 is not retriggerable. Duet: the 400 BPS cap is shared, so duty stays the same and busy passages get thinned. These numbers are starting points, not tested values. "Thinning expected" profiles show the informational note from `safety-engine.md` §3 by design.

**KB0032 DRSSTC, RP1 at minimum** (2026-10-15, from the user's scope): 555 pulse width 37–47 µs at RP1 minimum, 257–258 µs at maximum (the scaled 36 µs was about right; the 84 µs floor in the repair log was with the older parts). On-time 50 µs = 47 µs worst case + up to one feedback half-cycle in the driver (≈ 2.5 µs at ≈ 200 kHz). Same 5 % duty → 5 % / 50 µs = **1000 BPS**, range **65–988 Hz** (MIDI 36–83, C2–B5): one voice is never thinned. 1 voice, allowance 20 ms, gap 0.5 ms, Max duty 5 %. **Only with RP1 fully down**: at RP1 ½ (124 µs) the same pulses are ≈ 12 % duty, at max ≈ 26 %; the app cannot see the knob. Sparks per pulse are smaller than at RP1 ½. **KB0032 DRSSTC duet, RP1 at minimum** (2026-10-15): the same limits with 2 voices (outer: top + bottom), the 1000 BPS cap shared, so duty stays 5 %. For songs whose melody, chords and bass share a channel, where one voice cannot sound like the original. On the user's songs ≈ 11 % of pulses fall within 0.5 ms of the other voice's and are dropped by the gap (two pulses that close would make one burst anyway); the BPS cap drops almost none. The same scope check showed the receiver, comparator and 555 give one clean pulse per audio pulse up to 1568 Hz at both knob ends.

Help text: start with **Bring-up** and the interrupter's on-time knob **low**; raise one setting at a time; stop if anything gets hot, smells, or the sound starts skipping.

## 3. User profiles and per-song settings
- Create, rename, duplicate, delete user profiles.
- Export/import as JSON (share sheet / file picker). The JSON has a schema version. Imports are validated and clamped to hard ranges; anything clamped is reported.
- JSON schema 1: `schema`, `name`, `note`, `music` {voices (1–16, or `"all"` = 16; written as `"all"`), priority, minHz, maxHz, pitchBend (an `outOfRange` key from older files is ignored), velocity}, `safety` {maxBps, allowanceMs, minGapMs, maxDutyPercent, onTimeUs?}, `pulse` {amplitude, widthUs, lobeRatio, rampUs}. Transpose, tempo, mutes/solos and loop are per song, not in profiles.
- Per song (keyed by file hash): profile used, channel mutes/solos, track mutes/solos, transpose, tempo, loop. Restored when the song is opened again.

## 4. Advanced settings and the Generator (M6, user 2026-10-18)
There are no hidden developer options any more: the 7-tap unlock was removed and everything is always available.

- **Profile editor → Advanced** (collapsed unless used): **On-time (µs)**, unset by default. When set: duty % shows next to BPS everywhere; the Max duty rule turns on (`safety-engine.md`) and the UI shows the effective limit. **Max duty %** 0.5–10, default 5. **Pulse shape** W, k, R (`signal-design.md` §3).
- **Settings → Output → Sample rate:** Device (default) / 44.1 kHz / 48 kHz. A forced rate shows the warning strip on every screen.
- **Generator tab** (`screens.md` §8), all through the safety engine, settings saved:
  - Pulse train: frequency 0.1–5000 Hz; gate (on/off by time, or N pulses then a pause); sweep (end, 0.1–600 s, lin/log, once/repeat); vibrato (0–24 semitones, 0.1–50 Hz); a second tone merged into the same event stream; Shot (1–100 pulses at the tone period).
  - Waveform mode: sine / square / triangle / saw, square high part 5–95 %; one cycle per accepted event, a dropped cycle is exact zero (`signal-design.md` §5 exception, one voice only).
  - Limits: Max BPS, allowance, gap, on-time, Max duty, **clamped to the hard ranges** (user answer 2026-10-18: option a); the gap rule (≥ pulse length + 50 µs) applies as in profiles. "From profile" copies a profile's limits and shape.
  - **Interrupter type pass-through** (off by default): the pulse width is the on-time = on-time × width % (20–100 %), so it needs the on-time set; it also needs "Polarity checked on the scope" (with the wrong polarity the on-time would be H + R). Warnings: use the wired output (Bluetooth smears the width), and widths below 100 µs may not pass a codec at all (`hardware.md` §B). Widths go down to 10 µs here. Pulse mode only. UNVERIFIED on hardware: needs a pass-through interrupter (M5 hardware change).
  - **Negative lobe off** (off by default): a plain +A rectangle of width W. Not DC-free: on an AC-coupled input the level drifts and the comparator may misfire. Shown as a warning while on. UNVERIFIED on hardware.
  - Presets: built-ins + the user's own.
- **Raw event log:** last 200 accepted/dropped pulses with time and reason (Generator → Log).
- The player's old test-waveform override and test-signal loading were removed (they belong in the generator now).

Example for the help text (the source project's coil, not a default): fixed-burst interrupter, on-time ≈ 150–180 µs (calculated), stable on "square-wave MIDI" for 2 min, no hardware duty limit yet.

# Music settings, profiles and developer options

## 1. Music settings (normal UI, saved in profiles)
- **Polyphony:** 1–4 voices (default 1). Test-waveform mode is always 1.
- **Voice priority** when more notes are held than voices:
  - highest
  - lowest
  - newest
  - outer: top note + bottom note, then newest
- **Note range:** min/max frequency (default 60–400 Hz). Notes outside are moved by octaves into the range (**fold**, default) or dropped.
- **Transpose:** ±36 semitones.
- **Channels:** list of MIDI channels in the song with note count and range; mute/solo per channel; channel 10 (drums) muted by default.
- **Pitch bend:** on/off; read the RPN 0 bend range (default ±2 semitones).
- **Velocity:**
  - ignore (default);
  - density: drop a share of pulses for quiet notes (before the safety engine). The help notes that this changes the tone.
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
| Square test | 1, square | 400 | 60–400 Hz | troubleshooting |

All use the safety defaults otherwise (allowance 20 ms, minimum gap 0.6 ms). These numbers are starting points, not tested values. "Thinning expected" profiles show the informational note from `safety-engine.md` §3 by design.

Help text: start with **Bring-up** and the interrupter's on-time knob **low**; raise one setting at a time; stop if anything gets hot, smells, or the sound starts skipping.

## 3. User profiles and per-song settings
- Create, rename, duplicate, delete user profiles.
- Export/import as JSON (share sheet / file picker). The JSON has a schema version. Imports are validated and clamped to hard ranges; anything clamped is reported.
- Per song (keyed by file hash): profile used, channel mutes/solos, transpose, tempo, loop. Restored when the song is opened again.

## 4. Developer options
Hidden screen, unlocked by tapping the version number 7 times (Android convention). A warning banner shows on every screen while any dev option differs from its default.

- **On-time (µs):** unset by default. When set:
  - duty % shows next to BPS everywhere;
  - the Max duty rule turns on (`safety-engine.md`), and the UI shows the effective limit;
  - velocity → on-time is allowed in pass-through mode.
- **Max duty %:** 0.5–10, default 5.
- **Interrupter type:** fixed-burst (default) / pass-through.
  - Pass-through uses the pulse width as on-time. It requires On-time to be set; On-time becomes the maximum width, with velocity scaling between 20 % and 100 % of it.
  - Warn when pass-through is used with Bluetooth output, or with an on-time below 100 µs (`hardware.md` §B).
- **Pulse shape:** W, lobe ratio k, ramp R (`signal-design.md` §3). Negative lobe on/off; "off" shows a strong warning (DC on an AC-coupled input).
- **Sample rate:** native (default) / force 44.1 kHz / force 48 kHz.
- **Test signals** (all through the safety engine):
  - single pulse every 1 s;
  - fixed-rate pulse train (rate picker);
  - tone sweep.
- **Raw event log:** last 200 accepted/dropped pulses with time and reason.

Example for the dev-options help (the source project's coil, not a default): fixed-burst interrupter, on-time ≈ 150–180 µs (calculated), stable on "square-wave MIDI" for 2 min, no hardware duty limit yet.

# App design and layout

**DRAFT (2026-10-14), not approved.** Written before the `/frontend-design` skill was available; it will be replaced by the plan made with that skill. Do not build UI from this draft.

## 1. Look: "bench instrument"
A dark, calm instrument panel that you can read from a metre away in a dim workshop. Colour is reserved for state: what is armed, what is dropped, what will stop. Everything else is neutral.

- **Ground** `#0E1014`, **surface** `#171A20`, **raised** `#20242C`, **line** `#2C313B`.
- **Text** `#ECEEF2`, **muted** `#A3ABB8` (≥ 7:1 on surface).
- **Accent (plasma)** `#9D8CFF`: selection, play-head, active controls.
- **Armed** amber `#F5A524` with near-black text `#1A1300`. Shown only when output can reach the coil.
- **Stop** red `#D13438` with white text (4.6:1). Used only for Stop and for "dropped by limit".
- **Warning** banner: `#33270C` ground, `#F5C46B` text and icon.
- **Channel colours** (piano roll): violet `#9D8CFF`, cyan `#4FC3F7`, amber `#F2B84B`, green `#6FD39A`, pink `#F07FB4`, then repeat. Muted/unallocated notes: the same colour at 30 % opacity with an outline only.
- **Type:** IBM Plex Sans (UI) and IBM Plex Mono (every number: time, Hz, BPS, counters, so digits do not jump). Both OFL, **bundled in the app** (no network). Sizes: 12 / 14 / 16 / 20 / 28; counters 20 mono; BPS meter 40 mono.
- **Shape:** 12 px radius cards, 999 px chips, 1 px lines; 8 px spacing grid; touch targets ≥ 48 px.
- **Theme:** dark only at first (workshop use). A light theme can follow; all colours are tokens.

## 2. Global layout
```
┌─────────────────────────────┐
│ Top bar: screen title · ⋮   │
│                             │
│   screen content (scrolls)  │
│                             │
├─────────────────────────────┤
│ SAFETY BAR (every screen)   │  ← Arm switch + state text · STOP
├─────────────────────────────┤
│ Player Library Live Profiles More │  ← bottom navigation
└─────────────────────────────┘
```
- **Safety bar** sits above the bottom navigation on **every** screen (rule: Stop and Arm visible wherever output is possible; it costs little to show it everywhere). Left: Arm switch with the state in words ("Disarmed: Stopped." / "ARMED"). Right: a 72 px tall red **STOP** button, always enabled. When armed, the whole bar turns amber.
- **Bottom navigation:** Player · Library · Live · Profiles · More.
- **Warnings** appear as one banner at the top of the content (volume too high, polarity hint, clamped profile), never as dialogs, except the one-time > 800 BPS warning, which is an inline notice on the profile editor.

## 3. Screens
1. **Player** (start screen)
   - Song title + file name; profile chip (tap → picker) and polarity chip ("Inverted").
   - **Note view:** piano roll, time left→right, pitch bottom→top, play-head fixed at 25 % from the left, the roll scrolls under it. Notes coloured by channel; notes that get a voice are solid, the rest faded with an outline. Pinch to zoom time.
   - **Current note** readout above the roll: note name(s) and the frequency actually played, e.g. "G4 · 392.0 Hz" (two voices: two readouts).
   - **BPS strip** under the roll, same time axis: bars per 50 ms, dashed limit line, dropped-pulse regions in red.
   - **Seek slider** with elapsed / total time (mono).
   - **Transport:** rewind to start · −10 s · Play/Pause (large, 64 px) · +10 s · Repeat (off / song / A–B).
   - **Meter row:** live BPS (big number) with a bar against the limit; counters Sent · Dropped by gap · Dropped by limit.
   - Volume warning banner when the phone volume is above the warning level.
2. **Song settings** (from the Player's ⋮, per song, saved by file hash)
   - Channels: one row per channel with colour dot, program/track name, note count, range, Mute and Solo toggles; channel 10 muted by default.
   - Transpose (−36…+36, stepper), Tempo (50–200 %, slider), Loop A–B (set from current position), Pitch bend on/off, Velocity (Ignore / Density), Note range override shown read-only from the profile.
3. **Library**
   - Open file (system picker) as the main button; Recent files (name, length, last profile); Built-in tunes (scale, melody with bass, chord progression); device-test files.
4. **Live** (M3)
   - Input device picker (USB / Bluetooth MIDI), on-screen keyboard (2 octaves, scrollable), sustain toggle, latency note for Bluetooth, the same meter row as the Player.
5. **Profiles**
   - Sections Built-in (lock icon, "Duplicate") and Yours; each row: name, voices, Max BPS, range; the active one marked. **Add profile** (starts from Bring-up), Import, Export.
6. **Profile editor**
   - Groups: Music (voices, priority, range + fold/drop), Safety (Max BPS, burst allowance, minimum gap; each shows its hard range under the field), Pulse (output level). Errors inline under the field (gap < pulse + 50 µs blocks Save). Informational thinning note; one-time notice above 800 BPS. Save / Cancel at the bottom.
7. **More**
   - Output: polarity (Normal / Inverted, with the "pulse must go up first" hint), volume warning level (slider in % of the phone's maximum, e.g. 73 % ≈ 110/150), sample rate (read-only: native).
   - Help (coil background, safety text, Bluetooth tips, first-run advice), Export WAV (M4), About (version; 7 taps → developer options, M4).

## 4. States to design for
- Disarmed (default): safety bar neutral, Play disabled with "Arm to play" under it.
- Armed, idle: amber bar. Armed + playing: amber bar, Play shows Pause, meter live.
- Stopped by an event: banner with the reason ("Stopped: the audio output device changed.") and the Arm switch back off.
- No file: Player shows an empty state with Open file and Built-in tunes.
- Errors (bad MIDI file): banner with the parser's message.

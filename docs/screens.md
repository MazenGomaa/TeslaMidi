# Features and screens

**Navigation (2026-10-15):** four tabs: Player, Library, Live, Settings. Everything for one song is in **Song settings** (from the Player); everything else (output, profiles, export, developer options, help, about) is in **Settings**. Player and Live fit one screen without scrolling.

The **Stop** button and the **Arm** state are visible on every screen that can produce output. Built as a safety rail that wraps the whole app (`AppFrame`), so it also stays on pushed pages such as Song settings while a song plays.

1. **Player**
   - Open `.mid` / `.midi` / `.rmi` via the system file picker and the "open with" intent.
   - Title, time, **seek slider** (drag to any position; user request 2026-10-14).
   - Play / Pause / Stop, **rewind to start** (and ±10 s skip), **Repeat** toggle (whole song; A–B loop in song settings), Arm switch.
   - **Note view** (user request 2026-10-14): see the MIDI notes. Proposed: a scrolling piano roll of the song with a play-head line, notes coloured by channel, notes actually sent to the coil highlighted vs. muted/dropped ones; plus the currently sounding note name and frequency. Exact form to be confirmed with the user.
   - Every seek, rewind and repeat restart follows the resume rule: 0.5 s exact zero, then the safety engine restarts with full buckets (`architecture.md` §3).
   - Output polarity: Normal / Inverted (`signal-design.md` §3a).
   - Live BPS meter and counters (`safety-engine.md` §5). Plus "Audio dropouts": times the phone ran out of audio (AudioTrack underruns), a diagnostic added 2026-10-15.
   - **Whole-song BPS graph**, computed before play from the event pass (`architecture.md` §3), with the limit line and dropped-pulse regions marked.
2. **Song settings:** profile, fit to the note range (As written / Shift song: octaves / Shift song: any key; nothing ever moves single notes), transpose, tempo, channels (Mute, Solo, Lead, Octave, Level, note count, range), sound (pitch bend, velocity), loop A–B, reset.
3. **Live** (built 2026-10-15; device behaviour UNVERIFIED)
   - On-screen keyboard: 2 octaves with piano key proportions (white key at most 5.5× as long as wide; on a tall screen one row per octave, higher octave on top), octave buttons to move it (C0–C8), multi-touch, slide between keys; keys holding a voice light up.
   - Input device picker: USB MIDI and Bluetooth LE MIDI.
   - Same profile and safety engine as the player.
   - Sustain pedal (CC64 from a device, or the on-screen Sustain button, held like a pedal).
   - Live and the player never output at the same time (starting one stops the other).
   - Note when output is Bluetooth: "Bluetooth adds delay; a wired adapter is faster."
4. **Profiles:** list, edit, duplicate, import/export (`music-and-profiles.md`).
5. **Library**
   - Recent files.
   - Built-in test tunes, generated or bundled (public domain only): a scale, a melody with bass, a chord progression.
   - Tone sweep.
6. **Help:** the coil background (`hardware.md`), signal design and safety limits in user language, Bluetooth tips and the required safety text (`signal-design.md` §6, `safety-engine.md` §7), first-run advice (`music-and-profiles.md` §2).
7. **Export:** rendered pulse audio as WAV (mono 16-bit at the output rate), for playing from any player or checking on a PC. The export uses the current profile, safety settings and polarity. Under More → Export WAV.
8. **Developer options:** hidden (`music-and-profiles.md` §4). Built: sample rate, test waveforms, test signals (loaded into the player), raw event log (player and live), on-time / Max duty / pulse shape in the profile editor, warning strip on every screen while changed. Not built: interrupter type "pass-through" (needs the M5 hardware change) and "negative lobe off" (puts DC on an AC-coupled input; left out unless the user asks).

**Background playback:** a song keeps playing with the screen off, via a foreground service with a media notification that has a Stop action.

**Out of scope until listed:** features from the user's current MIDI player app (`it.giccisw.midi`). See `STATUS.md` → Open items.

# Features and screens

The **Stop** button and the **Arm** state are visible on every screen that can produce output.

1. **Player**
   - Open `.mid` / `.midi` / `.rmi` via the system file picker and the "open with" intent.
   - Title, time, **seek slider** (drag to any position; user request 2026-10-14).
   - Play / Pause / Stop, **rewind to start** (and ±10 s skip), **Repeat** toggle (whole song; A–B loop in song settings), Arm switch.
   - **Note view** (user request 2026-10-14): see the MIDI notes. Proposed: a scrolling piano roll of the song with a play-head line, notes coloured by channel, notes actually sent to the coil highlighted vs. muted/dropped ones; plus the currently sounding note name and frequency. Exact form to be confirmed with the user.
   - Every seek, rewind and repeat restart follows the resume rule: 0.5 s exact zero, then the safety engine restarts with full buckets (`architecture.md` §3).
   - Output polarity: Normal / Inverted (`signal-design.md` §3a).
   - Live BPS meter and counters (`safety-engine.md` §5). Plus "Audio dropouts": times the phone ran out of audio (AudioTrack underruns), a diagnostic added 2026-10-15.
   - **Whole-song BPS graph**, computed before play from the event pass (`architecture.md` §3), with the limit line and dropped-pulse regions marked.
2. **Song settings:** channels (mute/solo, note count, range), transpose, tempo, loop, profile picker.
3. **Live**
   - On-screen keyboard: 2 octaves, scrollable, multi-touch.
   - Input device picker: USB MIDI and Bluetooth LE MIDI.
   - Same profile and safety engine as the player.
   - Sustain pedal (CC64).
   - Note when output is Bluetooth: "Bluetooth adds delay; a wired adapter is faster."
4. **Profiles:** list, edit, duplicate, import/export (`music-and-profiles.md`).
5. **Library**
   - Recent files.
   - Built-in test tunes, generated or bundled (public domain only): a scale, a melody with bass, a chord progression.
   - Tone sweep.
6. **Help:** the coil background (`hardware.md`), signal design and safety limits in user language, Bluetooth tips and the required safety text (`signal-design.md` §6, `safety-engine.md` §7), first-run advice (`music-and-profiles.md` §2).
7. **Export:** rendered pulse audio as WAV, for playing from any player or checking on a PC. The export uses the current profile and safety settings.
8. **Developer options:** hidden (`music-and-profiles.md` §4).

**Background playback:** a song keeps playing with the screen off, via a foreground service with a media notification that has a Stop action.

**Out of scope until listed:** features from the user's current MIDI player app (`it.giccisw.midi`). See `STATUS.md` → Open items.

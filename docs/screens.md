# Features and screens

**Navigation (2026-10-15, Generator added 2026-10-18):** five tabs: Player, Library, Live, Generator, Settings. Everything for one song is in **Song settings** (from the Player); everything else (output incl. sample rate, profiles, export, help, about) is in **Settings**. There are no hidden developer options (removed in M6, user 2026-10-18). Player and Live fit one screen without scrolling; on the Generator only the settings tabs scroll.

The **Stop** button and the **Arm** state are visible on every screen that can produce output. While armed the screen stays on; after the auto-disarm time with nothing playing (default 20 s, Settings → Output) the app disarms. Built as a safety rail that wraps the whole app (`AppFrame`), so it also stays on pushed pages such as Song settings while a song plays.

1. **Player**
   - Open `.mid` / `.midi` / `.rmi` via the system file picker and the "open with" intent.
   - Title, time, **seek slider** (drag to any position; user request 2026-10-14).
   - Play / Pause / Stop, **⏮** (back to the start if more than 3 s in, else the previous song), ±10 s skip, **⏭** (next song), **Repeat** (Off → Song → All → A–B; All plays the next song of the list at the end, a player setting), Arm switch. Six transport controls fit 360 dp.
   - **Playlist** (2026-10-18): a song opened from a list (a picked folder, Classics Coil, Classics OG, built-in tunes, test files, Recent) makes that list the playlist; ⏮ / ⏭ wrap round. A single picked file uses a snapshot of Recent.
   - **Drag the note display to seek** (2026-10-18): output stops while dragging (exact zero), the time shows at the top right, release snaps to the nearest voiced note start (within 1 s) and resumes if it was playing. A tap does nothing.
   - The note display runs ahead between position updates only once sound has started (not during the lead-in silence); the position is the presentation time (what is heard; Bluetooth part UNVERIFIED).
   - Line next to the profile chip: short fit state ("As written", "Fits, no shift", "Shift −1 oct", "Shift −3 st (new key)") plus other edits ("Transpose +2 · Tempo 90 % · 2 ch edited · Loop A–B"), up to two lines.
   - **Note view** (user request 2026-10-14, built): a scrolling piano roll of the song under a fixed play-head at 25 % width, notes coloured by part (one colour per track × channel, the same as on its card in Song settings; drum parts grey; M16, 2026-10-23), notes that get a voice drawn solid at the pitch played and the rest faded (muted ones fainter), the sounding note names and Hz at the top left, and the BPS strip with drops in red. Drag it to seek; **long-press a note** for a sheet with its part (name · track · channel) and Mute part / Solo part (2026-10-19, per part since M16), plus "Silent: another part is in Solo" when that applies.
   - Every seek, rewind and repeat restart follows the resume rule: 0.5 s exact zero, then the safety engine restarts with full buckets (`architecture.md` §3).
   - Output polarity: Normal / Inverted (`signal-design.md` §3a), with a "How to choose the polarity" button (the polarity guide, also in Help).
   - Live BPS meter and counters (`safety-engine.md` §5). Plus "Audio dropouts": times the phone ran out of audio (AudioTrack underruns), a diagnostic added 2026-10-15.
   - **Whole-song BPS graph**, computed before play from the event pass (`architecture.md` §3), with the limit line and dropped-pulse regions marked.
2. **Song settings:** profile, fit to the note range (As written / Shift song: octaves / Shift song: any key; nothing ever moves single notes), transpose, tempo, **parts** (M16: one card per track × channel with Mute, Solo per part and Lead, Octave, Level, note count, range), a header with Mute track / Solo track above a track that uses several channels (files with ≥ 2 note tracks), sound (pitch bend, velocity), loop A–B, reset.
3. **Live** (built 2026-10-15; device behaviour UNVERIFIED)
   - On-screen keyboard: 2 octaves with piano key proportions (white key at most 5.5× as long as wide; on a tall screen one row per octave, higher octave on top), octave buttons to move it (C0–C8), multi-touch, slide between keys; keys holding a voice light up.
   - Input device picker: USB MIDI and Bluetooth LE MIDI.
   - Same profile and safety engine as the player.
   - Sustain pedal (CC64 from a device, or the on-screen Sustain button, held like a pedal).
   - Live and the player never output at the same time (starting one stops the other).
   - Note when output is Bluetooth: "Bluetooth adds delay; a wired adapter is faster."
   - **Delay readout** (M6) under the counters: app buffer and, when the phone reports it, the whole path (`AudioTrack.getTimestamp`; whether Bluetooth is included is UNVERIFIED). First result (user, 2026-10-18): ≈ 0.5 s key-to-sound over Bluetooth; wired not measured yet.
   - Live, the player and the generator never output at the same time.
4. **Profiles:** list, edit, duplicate, import/export (`music-and-profiles.md`).
5. **Library**
   - **Open a folder** (2026-10-18): Android folder picker (read access to that folder only, kept across restarts; no storage permission); its MIDI files (.mid, .midi, .rmi, .kar) by name; refresh and close; a lost grant shows "Pick the folder again".
   - Recent files, with **Clear** (confirm; the open song, its restore at start and every song's settings stay).
   - Opening a song while another plays stops it and opens the new one; the Library is only blocked while a file loads.
   - **Classics** (2026-10-18): 19 bundled pieces (17 from the Mutopia Project, Public Domain / CC BY / CC BY-SA, plus own arrangements of Korobeiniki and Jingle Bells). Two buttons per row (user 2026-10-18): **Coil**, the coil version (melody + bass, 65–392 Hz, fits the KB0032 profiles), and **OG**, the original score compiled to MIDI, notes unchanged (Mutopia pieces only). The row itself is not tappable. Row: composer, length, "1 voice" when the coil version is one line, the license when it is not public domain. **Credits** opens the credits page (also in Settings → About).
   - Built-in test tunes, generated or bundled (public domain only): a scale, a melody with bass, a chord progression.
   - Tone sweep.
6. **Help:** the coil background (`hardware.md`), signal design and safety limits in user language, Bluetooth tips and the required safety text (`signal-design.md` §6, `safety-engine.md` §7), first-run advice (`music-and-profiles.md` §2).
7. **Export:** rendered pulse audio as WAV (mono 16-bit at the output rate), for playing from any player or checking on a PC. The export uses the current profile, safety settings and polarity. Under Settings → Tools → Export WAV.
8. **Generator** (M6, user 2026-10-18; `music-and-profiles.md` §4): a function generator for the bench, its own tab, every setting saved.
   - Top (never scrolls): mode Pulses / Waveform, presets; scope of the real output (1 / 5 / 20 / 100 ms, triggered on the last pulse); frequency (log slider with labels 0.1 · 1 · 10 · 100 · 1k · 5k Hz, ÷2 −10 −1 edit +1 +10 ×2); asked rate vs BPS out, counters, delay; Start/Stop, Tone on/off, Shot ×N; blockers and warnings.
   - Tabs: **Tone** (second tone, vibrato, shot count; waveform shape and square width in waveform mode), **Gate** (off / on-off by time / N pulses then pause), **Sweep** (end, time, log, repeat), **Shape** (preview, A, W, k, R, negative lobe off, pass-through with width % and the polarity check; in waveform mode only A, with a note saying why), **Limits** (Max BPS, allowance, gap, on-time, Max duty within the hard ranges, copy from a profile, limits in use), **Log** (raw event log).
   - Presets: built-ins (the old test signals: single pulse per second, fixed rate, sweep, plus bursts, two tones, vibrato, square wave) and the user's own (save / load / delete).
   - Same arm rules: needs Arm, 0.5 s of exact zero first, stops and disarms on focus loss, device change, noisy and the notification Stop.
   - Warning strip on every screen: only for settings that change music output (forced sample rate, a profile with a custom pulse shape).

**Background playback:** a song keeps playing while another app is in front, via a foreground service with a media notification ("Tesla MIDI: armed") that has a Stop action. **The screen going off (power button) stops and disarms** (user 2026-10-19); while armed the screen never times out on its own.

**Out of scope until listed:** features from the user's current MIDI player app (`it.giccisw.midi`). See `STATUS.md` → Open items.

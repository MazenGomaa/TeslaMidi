# Architecture

The agent may change this with reasons recorded in `STATUS.md` → Decisions.

## 1. MIDI parser (Dart, own code, unit-tested)
- SMF format 0 and 1; RIFF `.rmi` wrapper.
- Format 2: reject with a clear message.
- SMPTE time division: reject with a clear message.
- Running status; skip meta and sysex events (including escaped sysex).
- Tempo map → seconds.
- Note-on with velocity 0 = note-off; overlapping same-pitch notes are matched FIFO.
- CC 123 / 120 all-notes-off; CC64 sustain.
- RPN 0 bend range; pitch bend.
- First program change per channel; track names.
- Robust against truncated or malformed files: error message, never a crash.

## 2. Synth core (pure Dart, no Flutter imports)
Modules: voice allocation, per-voice phase accumulators, merger, safety engine, pulse renderer.

Layout of `lib/core/` (2026-10-19):
- `midi/`: SMF parser, song model, channel/track summaries, GM names, SMF writer.
- `profile/`: `Profile`, built-ins, JSON, `song_settings.dart` (per-song settings).
- `synth/`: music settings, voice choice, burst generator, merger, range fit (whole-song shift), note → frequency.
- `safety/`: safety settings and engine, `lead_in.dart` (exact zero before every start, 0.5–2 s).
- `render/`: pulse shape and renderer.
- `song_render.dart`: event pass, render plan, playback timeline, BPS graph (file mode).
- `live/`: live synth and MIDI byte parser. `generator/`: generator settings, synth, `waveform.dart` (single-voice test waveforms).
- `tunes/`: built-in tunes and the bundled classics catalog. `tools/`: WAV encoder.

App layer (`lib/app/`): `output/` (platform channels, `ArmController`, `OutputSession` = the one output owner, `RealtimeSource` = shared base of live mode and the generator, output options, volume guard), `player/`, `live/`, `generator/`, `storage/` (profiles, song settings, recents, library folder, serialised writes), `ui/` (pages per tab, `settings/`, `widgets/`, `format.dart`, `theme.dart`).

The **same code** serves:
- **file mode**: the two-pass render below;
- **live mode**: real-time rendering in blocks (`lib/core/live/live_synth.dart`, built 2026-10-15): notes as they arrive → the same voice choice (`synth/voice_choice.dart`, shared with the file generator), phase accumulators, same-sample merge, the same `SafetyEngine` and `PulseRenderer`, in 10 ms chunks; the first 0.5 s exact zero. Test: live output equals the file path sample for sample for the same notes (`test/core/live/live_test.dart`).

## 3. File mode: two passes
1. **Event pass (whole song, fast, no audio):** notes → voices → burst events → safety engine. Output: accepted/dropped events with reasons. This gives the BPS graph and the stats before play. It's cheap (events, not samples).
2. **PCM pass (chunked):** render accepted events into PCM **in chunks ahead of the play position** (e.g. a few seconds), not the whole song. This avoids the memory problem (5 min mono 48 kHz float ≈ 58 MB; 16-bit ≈ 29 MB).

Re-render rules:
- Seek or resume: 0.5 s exact zero, then continue from the event pass. Safety state at the new position starts with full buckets (justified by the silence, `safety-engine.md` §4).
- Changing tempo, transpose, mutes, profile, polarity or any music/safety setting during playback **applies at once, without silence** (user request 2026-10-15): rerun the event pass; the audio already handed to the output finishes (≈ 0.1–0.35 s); then output continues from the same musical position with the new settings. Safety across the change: the safety engine **hands over its state** (bucket levels refilled under the old settings up to the switch and capped at the new sizes, the last accepted pulse kept for the minimum gap; a newly enabled duty limit starts empty), so nothing resets and no burst can follow a change. The switch happens between pulses (a pulse that is sounding finishes first), so no pulse is cut or summed. Property-tested (`test/core/live_switch_test.dart`, `safety_handover_test.dart`). Implementation: `RenderPlan.continued`, `PlaybackTimeline`.
- Seek and resume still use the 0.5 s silence + full-bucket rule above (a jump, not a change).

WAV export uses the same two passes, written to a file.

## 4. Audio output
- **Files:** the rendered PCM goes to our own Kotlin `AudioTrack` stream (`PcmOutput.kt`, ≈ 0.25 s buffer) in ≈ 0.1 s chunks with back-pressure; the plan for each Play is built in an isolate.
- **Live:** the same Kotlin `AudioTrack` with `PERFORMANCE_MODE_LOW_LATENCY` (`start(rate, lowLatency: true)`), its fill level limited to ≈ 50 ms with `setBufferSizeInFrames` (the capacity is at least `getMinBufferSize`, 171 ms on a test phone, and the writer fills whatever it may; 2026-12-04). The Dart side renders 10 ms chunks on the main isolate (rendering a chunk is cheap) and writes them with back-pressure, so the fill level is the app's latency. On the test phone, 20–30 ms fill gave short underruns while touching keys (the main isolate is busy); 50 ms none. Rendering in an isolate would allow a smaller fill. Bluetooth latency dominates anyway; key-to-sound over Bluetooth and wired is still to be measured (UNVERIFIED).
- Output mono duplicated to both channels, at the device's native rate (`signal-design.md` §4).
- Audio focus, noisy intent and device-change handling live in one place on the Android side and drive the arm/stop state (`safety-engine.md` §4).

## 5. Future mode (off, documented only)
A hardware change to the interrupter (AND of the comparator output and the 555 output) would let the app's pulse width set the on-time with the knob as a ceiling. That allows real loudness per note (velocity), envelopes (attack/release on on-time), and per-note on-time scaling (shorter on-time for high notes to hold duty).

Design the event's pulse-width field so it can come from a function of (note, velocity, envelope), but expose it only through pass-through in the Generator until the hardware exists (M6 built the generator part). Milestone M5.

## 6. Android specifics
- **minSdk 26** (chosen in M1).
- **Screen off** (`OutputGuard.kt`, `ACTION_SCREEN_OFF`, registered at runtime with the noisy receiver): stop + disarm natively, then `screenOff` to Dart (user 2026-10-19).
- **Foreground service** (`PlaybackService.kt`): runs **while armed** (started on Arm, which is always done in the foreground; stopped on disarm). Before M9 it was started per play segment, which Android 12+ refuses from the background (seek, next song, Repeat with the screen off). `foregroundServiceType="mediaPlayback"`, `FOREGROUND_SERVICE_MEDIA_PLAYBACK`; notification "Tesla MIDI: armed" with a **Stop** action that silences output and disarms natively, then tells Dart ("Stopped from the notification"). A stop that comes before the service reached `startForeground` lets the service stop itself after it (avoids the "did not call startForeground" crash, UNVERIFIED). `POST_NOTIFICATIONS` is asked once, the first time the user arms (Android 13+; output works without it, the notification is then hidden). UNVERIFIED on a device.
- **One output owner** (`lib/app/output/output_session.dart`, M9): player, live mode and the generator claim the output from `ArmController.session`. A claim takes it from the previous holder synchronously, before any await; every start, write and stop carries the claim's token, so a start that is overtaken is abandoned, a stale write is refused and a source that no longer holds the output never stops another's track. Android stop events go through it too (holder stopped, then disarm). Natively, a new track also invalidates writes queued for the old one (`PcmOutput.start` bumps the write generation).
- **BLE MIDI** (`MidiInput.kt`): a 10 s scan for the BLE MIDI service UUID, then `MidiManager.openBluetoothDevice`; `BLUETOOTH_SCAN` (with `neverForLocation`) and `BLUETOOTH_CONNECT` on Android 12+, location (maxSdk 30) before; asked only when the user taps Scan. UNVERIFIED on a device.
- **USB MIDI:** via `android.media.midi` (`MidiManager`, device add/remove callbacks); raw bytes go to Dart (`MidiStreamParser`, unit-tested).
- **No `INTERNET` permission** in the release build, including plugin-merged permissions (`CLAUDE.md` rule 8).
- **"Open with":** intent filters for the MIDI MIME types (`audio/midi`, `audio/x-midi`, `audio/mid`, `audio/sp-midi`, `application/x-midi`); no file-extension filters (Android matches content URIs by MIME type).

## 7. Packages (decided)
No audio, MIDI, file or settings plugins: everything platform-side is our own small Kotlin code behind method channels (`PcmOutput.kt`, `OutputGuard.kt`, `PlaybackService.kt`, `MidiInput.kt`, `FileOpener.kt`, SharedPreferences in `MainActivity.kt`). Reasons (STATUS.md → Decisions): full control of the stop path and the arm gate, no plugin-merged permissions (rule 8), nothing unmaintained to track. Profiles and song settings are plain JSON files in app storage.

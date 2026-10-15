# Architecture (proposal)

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

The **same code** serves:
- **file mode**: the two-pass render below;
- **live mode**: real-time rendering in blocks.

## 3. File mode: two passes
1. **Event pass (whole song, fast, no audio):** notes → voices → burst events → safety engine. Output: accepted/dropped events with reasons. This gives the BPS graph and the stats before play. It's cheap (events, not samples).
2. **PCM pass (chunked):** render accepted events into PCM **in chunks ahead of the play position** (e.g. a few seconds), not the whole song. This avoids the memory problem (5 min mono 48 kHz float ≈ 58 MB; 16-bit ≈ 29 MB).

Re-render rules:
- Seek or resume: 0.5 s exact zero, then continue from the event pass. Safety state at the new position starts with full buckets (justified by the silence, `safety-engine.md` §4).
- Changing tempo, transpose, mutes, profile, polarity or any music/safety setting during playback **applies at once, without silence** (user request 2026-10-15): rerun the event pass; the audio already handed to the output finishes (≈ 0.1–0.35 s); then output continues from the same musical position with the new settings. Safety across the change: the safety engine **hands over its state** (bucket levels refilled under the old settings up to the switch and capped at the new sizes, the last accepted pulse kept for the minimum gap; a newly enabled duty limit starts empty), so nothing resets and no burst can follow a change. The switch happens between pulses (a pulse that is sounding finishes first), so no pulse is cut or summed. Property-tested (`test/core/live_switch_test.dart`, `safety_handover_test.dart`). Implementation: `RenderPlan.continued`, `PlaybackTimeline`.
- Seek and resume still use the 0.5 s silence + full-bucket rule above (a jump, not a change).

WAV export uses the same two passes, written to a file.

## 4. Audio output
- **Files:** stream the rendered PCM through a PCM player.
- **Live:** low-latency stream (AAudio/Oboe or AudioTrack, via a plugin or a small Kotlin platform channel). Render in a separate isolate with a small buffer queue to avoid UI and GC jitter. Bluetooth latency dominates anyway; measure and record.
- Output mono duplicated to both channels, at the device's native rate (`signal-design.md` §4).
- Audio focus, noisy intent and device-change handling live in one place on the Android side and drive the arm/stop state (`safety-engine.md` §4).

## 5. Future mode (off, documented only)
A hardware change to the interrupter (AND of the comparator output and the 555 output) would let the app's pulse width set the on-time with the knob as a ceiling. That allows real loudness per note (velocity), envelopes (attack/release on on-time), and per-note on-time scaling (shorter on-time for high notes to hold duty).

Design the event's pulse-width field so it can come from a function of (note, velocity, envelope), but expose it only through pass-through in developer options until the hardware exists. Milestone M5.

## 6. Android specifics
- **minSdk:** choose and record (≥ 23 for `android.media.midi`; ≥ 26/27 if AAudio is used directly). UNVERIFIED until the packages are chosen.
- **Foreground service** for background playback: `foregroundServiceType="mediaPlayback"` and the `FOREGROUND_SERVICE_MEDIA_PLAYBACK` permission (Android 14+).
- **BLE MIDI:** `BLUETOOTH_SCAN` (with `neverForLocation`) and `BLUETOOTH_CONNECT` on Android 12+; location permission on older versions. Ask only when the user opens the device picker.
- **USB MIDI:** via `android.media.midi`.
- **No `INTERNET` permission** in the release build, including plugin-merged permissions (`CLAUDE.md` rule 8).
- **"Open with":** intent filters for `audio/midi`, `audio/x-midi` and the file extensions.

## 7. Packages to evaluate
`flutter_pcm_sound`, `just_audio` (WAV playback), `audio_service` (background), `flutter_midi_command` (USB + BLE MIDI in), `file_picker`, `shared_preferences` or plain files for profiles.

For each: check maintenance status, Android support, and which permissions it adds to the merged manifest. Pick versions and record the choice and reason in `STATUS.md`. Prefer a small Kotlin platform channel over a heavy or unmaintained plugin.

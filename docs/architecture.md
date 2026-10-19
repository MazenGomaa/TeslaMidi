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
- **Files:** stream the rendered PCM through a PCM player.
- **Live:** the same Kotlin `AudioTrack` with a ≈ 20 ms buffer and `PERFORMANCE_MODE_LOW_LATENCY` (`start(rate, lowLatency: true)`); the Dart side renders 10 ms chunks on the main isolate (rendering a chunk is cheap) and writes them with back-pressure. A separate isolate was not needed for the tests; if the device test shows dropouts while live, move rendering to an isolate. Bluetooth latency dominates anyway; latency is measured in the live device test and recorded (UNVERIFIED until then).
- Output mono duplicated to both channels, at the device's native rate (`signal-design.md` §4).
- Audio focus, noisy intent and device-change handling live in one place on the Android side and drive the arm/stop state (`safety-engine.md` §4).

## 5. Future mode (off, documented only)
A hardware change to the interrupter (AND of the comparator output and the 555 output) would let the app's pulse width set the on-time with the knob as a ceiling. That allows real loudness per note (velocity), envelopes (attack/release on on-time), and per-note on-time scaling (shorter on-time for high notes to hold duty).

Design the event's pulse-width field so it can come from a function of (note, velocity, envelope), but expose it only through pass-through in the Generator until the hardware exists (M6 built the generator part). Milestone M5.

## 6. Android specifics
- **minSdk 26** (chosen in M1).
- **Foreground service** (`PlaybackService.kt`): runs **while armed** (started on Arm, which is always done in the foreground; stopped on disarm). Before M9 it was started per play segment, which Android 12+ refuses from the background (seek, next song, Repeat with the screen off). `foregroundServiceType="mediaPlayback"`, `FOREGROUND_SERVICE_MEDIA_PLAYBACK`; notification "Tesla MIDI: armed" with a **Stop** action that silences output and disarms natively, then tells Dart ("Stopped from the notification"). A stop that comes before the service reached `startForeground` lets the service stop itself after it (avoids the "did not call startForeground" crash, UNVERIFIED). `POST_NOTIFICATIONS` is asked once, the first time the user arms (Android 13+; output works without it, the notification is then hidden). UNVERIFIED on a device.
- **One output owner** (`lib/app/output/output_session.dart`, M9): player, live mode and the generator claim the output from `ArmController.session`. A claim takes it from the previous holder synchronously, before any await; every start, write and stop carries the claim's token, so a start that is overtaken is abandoned, a stale write is refused and a source that no longer holds the output never stops another's track. Android stop events go through it too (holder stopped, then disarm). Natively, a new track also invalidates writes queued for the old one (`PcmOutput.start` bumps the write generation).
- **BLE MIDI** (`MidiInput.kt`): a 10 s scan for the BLE MIDI service UUID, then `MidiManager.openBluetoothDevice`; `BLUETOOTH_SCAN` (with `neverForLocation`) and `BLUETOOTH_CONNECT` on Android 12+, location (maxSdk 30) before; asked only when the user taps Scan. UNVERIFIED on a device.
- **USB MIDI:** via `android.media.midi` (`MidiManager`, device add/remove callbacks); raw bytes go to Dart (`MidiStreamParser`, unit-tested).
- **No `INTERNET` permission** in the release build, including plugin-merged permissions (`CLAUDE.md` rule 8).
- **"Open with":** intent filters for `audio/midi`, `audio/x-midi` and the file extensions.

## 7. Packages to evaluate
`flutter_pcm_sound`, `just_audio` (WAV playback), `audio_service` (background), `flutter_midi_command` (USB + BLE MIDI in), `file_picker`, `shared_preferences` or plain files for profiles.

For each: check maintenance status, Android support, and which permissions it adds to the merged manifest. Pick versions and record the choice and reason in `STATUS.md`. Prefer a small Kotlin platform channel over a heavy or unmaintained plugin.

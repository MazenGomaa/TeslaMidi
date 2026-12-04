> **Note:** This project was built by Claude (Anthropic's Claude Code), working iteratively with the project owner across design, implementation, review, and fixes, feel free to add your own tests and verification.

# Tesla MIDI

An Android app that plays MIDI files and live MIDI input on a **musical Tesla coil** (DRSSTC / SSTC) through the interrupter's **audio input**, over a Bluetooth audio receiver or a cable.

Ordinary music players send mixed instrument waveforms, so the interrupter fires at the wrong times: you get wrong notes and uncontrolled extra bursts that can overheat the coil's power stage. Tesla MIDI sends short, clean pulses instead. Every note becomes a list of burst times, and all notes are merged into **one pulse stream** that goes through a **safety engine**. The safety engine limits bursts per second, duty and minimum gap. Bursts that would break a limit are dropped, never delayed.

## Features

- **Player:** opens MIDI files and folders (playlist with previous / next), with Repeat Off / Song / All / A–B. A scope-style note display shows the bursts per second and any dropped bursts; drag it to seek.
- **Song settings, remembered per song:** fit the song to the coil's range (shift by octaves or by any key), transpose, tempo, pitch bend and velocity handling. **Parts** (one per track and channel) have Mute, Solo, Lead, Octave and Level.
- **Live:** USB and Bluetooth LE MIDI keyboards, plus an on-screen 2-octave multi-touch keyboard with Sustain. Same safety engine as the player; about 50 ms app buffer.
- **Generator:** pulse train (frequency, gate, sweep, vibrato, second tone, single shots) or single-voice test waveforms, with a scope of the real output.
- **Profiles:** one per coil. Each sets the maximum bursts per second, the note range, on-time, maximum duty, how many voices and which notes win when there are more notes than voices (including auto-arpeggio). Profiles can be exported and imported as JSON.
- **Library:** 19 bundled classical / traditional pieces (coil arrangement + original), built-in tunes and bench test files.
- **Safety:** starts disarmed, with an Arm switch and Stop button on every screen. Output stops on audio-focus loss, when the output device changes, when headphones or Bluetooth disconnect, when the screen goes off, and after a short idle time (auto-disarm). Silence is exact digital zero, and output is mono.
- **Privacy:** no `INTERNET` permission in the release build. No ads, no analytics, no network code.

## ⚠️ Safety

Tesla coils are lethal high-voltage devices. This app limits what it sends, but it **cannot see your coil**. It does not know your real on-time knob setting, your bridge's limits or your cooling. Set every profile to your own hardware's limits, test at low power first, and keep a hardware off switch within reach. Use at your own risk (see [LICENSE](LICENSE)).

## Requirements

- Android **8.0 (API 26) or newer**. Built for Android 16 (API 36).
- A Tesla coil with an **audio-input interrupter**. The default assumption is a fixed-burst interrupter: a comparator triggers a 555 one-shot that sets the on-time (`docs/hardware.md`).
- A Bluetooth A2DP audio receiver or a wired USB-C audio adapter connected to the interrupter's input.

## Install

Download `app-arm64-v8a-release.apk` from [Releases](../../releases) and install it (allow installing from unknown sources). Use `app-armeabi-v7a-release.apk` only on old 32-bit phones.

## Build from source

1. Install the [Flutter SDK](https://docs.flutter.dev/get-started/install) (developed with Flutter 3.47) and the Android SDK; make sure `flutter doctor` is clean.
2. Build:

```sh
flutter pub get
flutter analyze
flutter test
flutter build apk --release --split-per-abi
```

The APKs are written to `build/app/outputs/flutter-apk/`.

**Signing:** release builds use `android/key.properties` if it exists:

```properties
storeFile=/absolute/path/to/your-release.jks
storePassword=...
keyAlias=...
keyPassword=...
```

Without that file the release build is signed with the debug key, and Gradle prints a warning. Never commit the keystore or `key.properties`. A build signed with your own key will not install over an APK signed with a different key: uninstall the old app first.

**Check permissions:** `tool/check_release_permissions.sh` builds the release APK and checks that it does not request `INTERNET`.

## Project layout

| Path | What |
|---|---|
| `lib/core/` | Pure Dart synth core, with no Flutter imports: MIDI parser, voices, merger, safety engine, renderer, generator, profiles. Runs in tests and isolates. |
| `lib/app/` | Flutter app: UI, player, live input, generator, audio output, storage. |
| `android/` | Android host: AudioTrack output, MIDI, foreground service. |
| `test/` | Unit, golden and architecture tests (for example, that the core never imports Flutter). |
| `tool/` | Library build scripts, device test helpers, icon, permission check. |
| `docs/` | Design and specs: start with `hardware.md`, `signal-design.md`, `safety-engine.md`, `architecture.md`, `testing.md`. |

Rules the project was built by, worth keeping if you change the audio path:

1. Never sum waveforms. Every note produces burst *times*; all notes merge into one pulse stream, then the safety engine, then one pulse shape per accepted burst.
2. Every sample the app outputs goes through the safety engine (player, live and generator), with no way around it.
3. The safety engine drops pulses, it never delays them.
4. Silence is exact digital zero; output is mono.
5. The app starts disarmed and stops on audio-focus loss, output-device change and "audio becoming noisy".
6. No `INTERNET` permission in the release build.
7. The synth core (`lib/core/`) is pure Dart with no Flutter imports.

## Contributing

Anyone is free to use, change, copy and rebuild this app. Forks, issues and pull requests are welcome. Changes to the safety engine or renderer should come with tests.

## License

The app's code is released under the [MIT License](LICENSE).

Bundled third-party files keep their own licences:

- **Library music** (`assets/library/`): from the [Mutopia Project](https://www.mutopiaproject.org), public domain, CC BY 3.0 or CC BY-SA 4.0 per piece. Each piece's licence, source and typesetter are listed in `lib/core/tunes/classics.dart` and on the app's Credits page. The Korobeiniki and Jingle Bells arrangements are the project's own (public domain melodies).
- **Fonts** (`assets/fonts/`): Barlow, SIL Open Font License 1.1 (`assets/fonts/OFL.txt`).
- **Test MIDI files** (`test/fixtures/real/`): from music21, BSD-3-Clause (`test/fixtures/real/LICENSE-music21.txt`).

# Device test 2 (agent over adb, 2026-12-04)

Helpers used for the agent-run device test on a test phone (see `docs/STATUS.md` → Device test results, 2026-12-04). The phone speaker only; never with the coil connected unless the user says so.

- `mkmid.py <outdir>`: writes `dt_parts.mid` (Parts test: a named track, an unnamed track with 3 channels (bass, strings, brass), drums on ch 10, and a second track on ch 1 that shares the channel) and `dt_chords.mid` (held triads + a 4-note chord, for the arpeggio). No dependencies.
- `wavstat.py <wav>...`: pulse statistics of a Settings → Export WAV file: pulse count, width, peak, max pulses in any 1 s, minimum gap, most common pulse rates.
- `arpstat.py <wav>`: arpeggio check: the shortest pulse spacing (must be the period of the highest note: no extra burst at a note change) and the length of each note's turn (30 ms grid).
- `ui.ps1`: tap / long-press by label, list labels, screenshot (`$env:TM_DEVICE` = adb serial).

Useful adb checks:
- Screen timeout for testing: `adb shell settings put system screen_off_timeout 1800000` (put back afterwards; the test phone had 600000).
- Where the audio goes: `adb shell dumpsys audio | findstr "Devices:"` (speaker only = no receiver or cable).
- Live / generator track and underruns: `adb shell dumpsys media.audio_flinger`, the app's line in the fast-track table: `FrmCnt` (fill level; `960r` etc.) and `Underruns` (frames).
- A pushed file shows in the system picker only after a media scan: `adb shell am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE -d file:///sdcard/Download/x.mid`.
- `input text` cannot type a space (use `%s`), and some phone keyboards may mangle edits: delete the field fully with repeated `keyevent 67`, then type.

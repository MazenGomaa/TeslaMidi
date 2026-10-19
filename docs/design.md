# App design and layout

Planned with the `frontend-design` skill (`.claude/skills/frontend-design/`), 2026-10-14. **Status: approved with changes (user, 2026-10-15): dark panel; single Arm switch (no guarded two-step); every setting editable while playing, applying at once.** The Flutter UI is built from this file; change this file first.

## 1. Brief
- **Subject:** a controller for a musical Tesla coil. It turns MIDI into interrupter pulses that switch kilowatts at high voltage.
- **Audience:** coil builders (first user: the owner of a KB0032 DRSSTC). They are technical, own a scope, and stand a metre or two from the phone in a workshop, sometimes in the dark while the coil plays.
- **Primary job:** play music safely. Arm on purpose, stop instantly, and see exactly what is being sent and what the limits are doing.
- **Vernacular to draw from:** bench instruments (the owner's UNI-T scope: yellow channel 1, cyan channel 2 on a dark graticule), front panels with printed legends, guarded toggle switches on high-voltage gear, interrupter knobs, safety orange.

## 2. First pass (rejected), and why
The first draft was a dark UI everywhere with one violet accent, monospace numbers, and every meta line joined by middle dots (a short "Transpose +2 · Tempo 90 %" summary line is fine and is used in the Player). Reviewed against the skill's list of generic defaults, it matches two of them: near-black ground with one bright accent, and template chrome (mono data labels, "A · B · C" strings). It could belong to any audio app. Revised below:
- The display is the **darkest** area, framed like the scope's screen, set in a dark instrument-grey front panel. (The first revision used a light panel; the user chose dark, 2026-10-15, which suits dim rooms with the coil running. The panel stays grey, not near-black, and colour still only reports state.)
- **Signal colours come from the owner's scope:** channel-1 yellow for what is sent, channel-2 cyan for the play-head and the second voice. What the app shows matches what the scope shows.
- **Monospace dropped.** Numbers use tabular figures of the UI face, so they do not jump.
- **No middle-dot strings and no all-caps labels.** Legends are sentence case, like a modern front panel.

## 3. Tokens
**Colour** (each has one job):
| Name | Hex | Job |
|---|---|---|
| Panel | `#23292E` | the app's ground: dark instrument grey (**dark is the default**, user 2026-10-15) |
| Legend | `#E4E7EA` | text and icons on the panel (11.9:1); secondary text `#9AA3AB` (5.7:1) |
| Display | `#0C1013` | the note view / scope area only, framed by a 1 px `#3A4249` line (the panel and display are close in lightness) |
| Trace yellow | `#F2D43D` | sent notes and pulses (scope channel 1; 13.0:1 on Display) |
| Trace cyan | `#45CFE0` | play-head, second voice, and readouts on the display (scope channel 2; 10.2:1 on Display) |
| Hazard orange | `#F76707` | **armed**: output can reach the coil (text on it `#14181B`: 5.9:1; 4.8:1 against the panel) |
| Stop red | `#D63333` | Stop button and "dropped by limit" only (white text 4.8:1; 3.1:1 against the panel) |

**Day panel** (optional, later; the first plan): Panel `#D6D9DC`, Legend `#23282C` (10.5:1), Stop red `#C92A2A`, same display and traces. Not built until asked for.

Supporting: graticule lines `#252D33` on Display (deliberately faint, never carries information); faded notes = their trace colour at 35 % with a 1 px outline; panel dividers `#3A4249`. Colour means state; nothing is coloured for decoration.

**Type:** one family, **Barlow** (OFL, bundled in the app, no network). Its DIN-like industrial lettering fits panel legends.
- Barlow Semi Condensed 500 for legends and labels (13/16 px), Barlow 400/600 for body and values, Barlow 700 for the two words that matter: Arm and Stop.
- Scale, compact since 2026-10-15 so Player and Live fit one screen: 12 · 14 · 15 · 18 · 22 · 30 (`theme.dart`). The BPS readout and the Generator frequency are 30 with tabular figures; time and counters 13–14 with tabular figures.
- Sentence case everywhere. No eyebrows above headings.

**Shape:** controls 8 px radius; the display 4 px (a screen, not a card); the Arm cover and Stop are physical-looking and larger (16 px). No drop shadows except under the Arm cover when lifted. 8 px spacing grid; touch targets ≥ 40 px (compact density, 2026-10-15), Arm and Stop larger for use at arm's length.

## 4. Layout
Left-aligned legends, right-aligned numbers. Every screen has the same skeleton:
```
┌──────────────────────────────┐
│ Screen title             ⋮   │  panel
│                              │
│  content                     │
│                              │
├──────────────────────────────┤
│ ┌─────────────┐ ┌──────────┐ │  SAFETY RAIL (every screen)
│ │▲ Arm        │ │   Stop   │ │  guarded Arm switch · big Stop
│ └─────────────┘ └──────────┘ │
├──────────────────────────────┤
│ Player Library Live Generator Settings │  navigation
└──────────────────────────────┘
```

**Player** (start screen):
```
┌──────────────────────────────┐
│ Eine kleine Nachtmusik    ⋮  │
│ KB0032 DRSSTC ▾   Inverted ▾ │  profile + polarity selectors
│ ┌──────────────────────────┐ │
│ │ G4 392.0 Hz        ▲ BPS │ │  display: readouts like scope
│ │ ┊··········┊·········    │ │  graticule; piano roll scrolls
│ │ ┊ ▬▬  ▬▬▬ ┊   ▬▬         │ │  under a fixed cyan play-head
│ │ ┊   ▬▬    ┊ ▬     ▬▬▬    │ │  at 25 % width
│ │ ┊▁▂▅▇▅▂▁▂▅┊▇▅▂  limit--- │ │  BPS strip: yellow bars, red
│ └──────────────────────────┘ │  where pulses were dropped
│ 1:24 ━━━━━━━●──────── 4:10   │  seek
│  ⏮   −10   ( ▶ )   +10   ⟳   │  transport, Play 64 px
│ 392 BPS   of 400             │  live meter (tabular)
│ Sent 1 204   Gap 0   Limit 12│  counters
├──────────────────────────────┤
│ safety rail                  │
```
- The display is the one place with motion: the roll scrolls with playback, and nothing else animates.
- The current note readout (top left of the display) shows the note name and the frequency actually played after transpose and the song's fit; two voices give two lines, yellow and cyan.
- Warnings (volume above the warning level, stopped-by-event reasons, file errors) appear as one panel-coloured banner with a hazard-orange left icon above the profile row. They say what happened and what to do: "Phone volume is above 73 %. Lower it to avoid extra bursts."

**Other screens** (same skeleton):
- **Song settings** (Player ⋮): channel rows (trace-coloured swatch, track/instrument name, note count, range, Mute and Solo switches; channel 10 muted by default), then Transpose (stepper), Tempo (slider 50–200 %), Loop A–B (set from the play-head), Pitch bend, Velocity (Ignore / Density). Saved per song.
- **Library:** "Open a MIDI file" as the main button; recent files (name, length, last profile); built-in tunes; device-test files.
- **Live (M3):** input device picker, 2-octave scrollable keyboard drawn like keys on a panel, Sustain, the same display and meter as the Player, and a note that Bluetooth adds delay.
- **Profiles:** two groups, Built-in (read-only, "Duplicate") and Yours ("Edit", "Delete"); each row shows voices, Max BPS and note range in plain words ("1 voice, 400 BPS, 65–392 Hz"). "Add profile", "Import", "Export".
- **Profile editor:** fields grouped as Music, Safety, and a collapsed **Advanced** section (on-time, Max duty, pulse shape; open when the profile uses them). Each safety field shows its hard range under it. Errors sit under their field and block Save ("Minimum gap must be at least 0.5 ms for this pulse."). Informational thinning note; one-time notice above 800 BPS. Buttons: "Save profile", "Cancel".
- **Settings:** Output (polarity with the rule "the pulse must reach the interrupter going up first", volume warning level as % of the phone's maximum, sample rate Device / 44.1 / 48 kHz), Profiles, Help, Export WAV, About (version). No hidden options (M6).
- **Generator (M6):** the same scope look on top (real output samples, triggered), a big frequency readout, step buttons, Start/Stop + Tone + Shot, then the settings in tabs (`screens.md` §8).

## 5. The one bold thing: the display
The scope-style display (piano roll, current note, BPS strip) is where the design spends its boldness; everything around it stays quiet.

The safety rail is drawn around the navigator (`lib/app/ui/app_shell.dart`, `AppFrame`), so pushed pages keep it too; on every page it sits under the content and the navigation bar.

**Arm** is a single switch in the safety rail (user, 2026-10-15: no guarded two-step arm). Disarmed: grey, with the reason in plain words ("Stopped", "Output device changed"). Armed: the rail turns hazard orange and reads "Armed: output can reach the coil". Disarming is one tap (switch or Stop).

## 6. Principles
1. **Colour is state.** Orange = can reach the coil, red = stop / dropped, yellow and cyan = signal. If a colour has no state to report, the element is grey.
2. **The display is the scope.** Same colours and graticule feel as the bench instrument, so a builder can compare the phone with the scope at a glance.
3. **Readable at arm's length.** Primary controls 64–72 px, numbers 20–39 px, high contrast. Nothing important is only in a tooltip or a long-press.
4. **Words say what happens.** "Arm", "Play", "Stop", "Save profile"; errors say what went wrong and how to fix it.
5. **Restraint.** No gradients, no shadows on cards, no decorative icons. If an element does not report state or take an action, remove it.

## 7. States to design
Disarmed (default) · armed idle · armed playing · paused (still armed) · stopped by Stop (disarmed, reason shown) · stopped by an event (reason banner) · no file (empty state: "Open a MIDI file" and the built-in tunes) · bad file (the parser's message and "Open another file") · volume warning.

## 8. Open points for the user
- ~~Night panel~~: decided, dark is the default (2026-10-15).
- ~~Two-step guarded Arm~~: not wanted (2026-10-15); a single switch.

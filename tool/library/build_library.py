"""Builds the Library's bundled classics (docs/STATUS.md → Decisions,
2026-10-18): public-domain / Creative Commons pieces from the Mutopia
Project, plus a few arrangements of our own.

For every Mutopia piece:
  1. the LilyPond source is read from a pinned commit of
     github.com/MutopiaProject/MutopiaProject (not mutopiaproject.org);
  2. its license header must be Public Domain, CC BY or CC BY-SA, else the
     build stops;
  3. LilyPond (pip package `lilypond`) compiles it to MIDI after
     `convert-ly`: that file is the **Original** (unchanged notes);
  4. the **Coil** version keeps one melody line (the highest note at each
     onset) and one bass line (the lowest), both monophonic, shifts the
     melody by whole octaves so it fits 65–392 Hz (KB0032), folds the bass
     into the octaves below it, drops grace notes shorter than 35 ms and
     trims very long works (Toccata: without the fugue).

Outputs (committed): assets/library/*.mid and lib/core/tunes/classics.dart
(run `dart format lib/core/tunes/classics.dart` after a rebuild).

Usage (from the repo root):
  python3 -m venv /tmp/lv && /tmp/lv/bin/pip install lilypond mido
  /tmp/lv/bin/python tool/library/build_library.py [--mutopia <clone dir>]
The clone is made with a blob filter if it is missing (git, network to
github.com).
"""
import argparse
import os
import re
import shutil
import subprocess
import sys
import tempfile

import mido

MUTOPIA_REPO = 'https://github.com/MutopiaProject/MutopiaProject'
MUTOPIA_COMMIT = '2144afd6f52d56c5b6995b8b589ef1268b3139f0'

# KB0032 note range (65–392 Hz): C2..G4.
LOW, HIGH = 36, 67
MIN_NOTE = 0.035  # s; shorter notes (grace notes) are dropped
OUT_TPQ = 480
OUT_TEMPO = 500000  # µs per beat: 1 beat = 0.5 s, 960 ticks per second

# id, title, composer, Mutopia path (.ly), options
PIECES = [
    ('fur_elise', 'Für Elise', 'Ludwig van Beethoven',
     'BeethovenLv/WoO59/fur_Elise_WoO59/fur_Elise_WoO59.ly', {}),
    ('mountain_king', 'In the Hall of the Mountain King', 'Edvard Grieg',
     'GriegE/O46/Dans_l_antre_du_roi_de_la_montagne/'
     'Dans_l_antre_du_roi_de_la_montagne.ly', {}),
    ('ode_to_joy', 'Ode to Joy', 'Ludwig van Beethoven',
     'BeethovenLv/ode/ode.ly', {}),
    ('entertainer', 'The Entertainer', 'Scott Joplin',
     'JoplinS/entertainer/entertainer.ly', {}),
    ('toccata', 'Toccata in D minor (BWV 565)', 'Johann Sebastian Bach',
     'BachJS/BWV565/ToccataFugue/ToccataFugue.ly',
     {'trim': 118.0, 'coil_title': 'Toccata in D minor (BWV 565), toccata only'}),
    ('canon_in_d', 'Canon in D', 'Johann Pachelbel',
     'PachelbelJ/CanonInD/CanonInD.ly', {}),
    ('wedding_march', 'Wedding March', 'Felix Mendelssohn',
     'Mendelssohn-BartholdyF/O61/Sommernachtstraum-wedding-march/'
     'Sommernachtstraum-wedding-march.ly', {}),
    ('silent_night', 'Silent Night', 'Franz Xaver Gruber',
     'GruberFX/stille_nacht/stille_nacht.ly', {}),
    ('air', 'Air on the G String', 'Johann Sebastian Bach',
     'BachJS/BWV1068/bach_air_bmv_1068/bach_air_bmv_1068.ly',
     {'melody_tracks': ['flute']}),
    ('greensleeves', 'Greensleeves', 'Traditional',
     'Traditional/greensleeves/greensleeves.ly', {}),
    ('lullaby', 'Lullaby (Wiegenlied)', 'Johannes Brahms',
     'BrahmsJ/O49/Wiegenlied/Wiegenlied-lys/Wiegenlied.ly',
     {'melody_tracks': ['mel']}),
    ('amazing_grace', 'Amazing Grace', 'Traditional',
     'Traditional/amazing-mutopia/amazing-mutopia.ly', {}),
    ('prelude_c', 'Prelude in C major (BWV 846)', 'Johann Sebastian Bach',
     'BachJS/BWV846/wtk1-prelude1/wtk1-prelude1.ly', {}),
    ('nocturne', 'Nocturne in E-flat, Op. 9 No. 2', 'Frédéric Chopin',
     'ChopinFF/O9/chopin_nocturne_op9_n2/chopin_nocturne_op9_n2.ly', {}),
    ('clair_de_lune', 'Clair de Lune', 'Claude Debussy',
     'DebussyC/L75/debussy_Ste_Bergamesq_Clair/debussy_Ste_Bergamesq_Clair.ly',
     {}),
    ('minuet_g', 'Minuet in G', 'J. S. Bach (attr. C. Petzold)',
     'BachJS/BWVAnh114/anna-magdalena-04/anna-magdalena-04.ly', {}),
    ('first_noel', 'The First Noel', 'Traditional',
     'Traditional/first_noel/first_noel.ly', {}),
]

LICENSES = {
    'public domain': ('Public Domain', None),
    'creative commons attribution 3.0':
        ('CC BY 3.0', 'https://creativecommons.org/licenses/by/3.0/'),
    'creative commons attribution 4.0':
        ('CC BY 4.0', 'https://creativecommons.org/licenses/by/4.0/'),
    'creative commons attribution-sharealike 3.0':
        ('CC BY-SA 3.0', 'https://creativecommons.org/licenses/by-sa/3.0/'),
    'creative commons attribution-sharealike 4.0':
        ('CC BY-SA 4.0', 'https://creativecommons.org/licenses/by-sa/4.0/'),
}


def header(ly, key):
    m = re.search(r'\b' + key + r'\s*=\s*"([^"]*)"', ly)
    return m.group(1).strip() if m else None


def license_of(ly):
    raw = (header(ly, 'license') or header(ly, 'copyright')
           or header(ly, 'mutopiacopyright'))
    if raw is None:
        sys.exit('no license header')
    key = re.sub(r'\s+', ' ', raw).strip().lower()
    if key not in LICENSES:
        sys.exit(f'license not allowed: {raw!r}')
    return LICENSES[key]


# ---------------------------------------------------------------- MIDI

def notes_of(path):
    """(start s, end s, pitch, track name) of every note."""
    mid = mido.MidiFile(path)
    tempo_changes = []
    for tr in mid.tracks:
        tick = 0
        for msg in tr:
            tick += msg.time
            if msg.type == 'set_tempo':
                tempo_changes.append((tick, msg.tempo))
    tempo_changes.sort()

    def seconds(tick):
        t, last_tick, tempo = 0.0, 0, 500000
        for ct, ctempo in tempo_changes:
            if ct >= tick:
                break
            t += (ct - last_tick) * tempo / 1e6 / mid.ticks_per_beat
            last_tick, tempo = ct, ctempo
        return t + (tick - last_tick) * tempo / 1e6 / mid.ticks_per_beat

    out = []
    for tr in mid.tracks:
        tick = 0
        open_ = {}
        for msg in tr:
            tick += msg.time
            if msg.type == 'note_on' and msg.velocity > 0:
                open_.setdefault((msg.channel, msg.note), []).append(tick)
            elif msg.type in ('note_off', 'note_on'):
                starts = open_.get((msg.channel, msg.note))
                if starts:
                    s = starts.pop(0)
                    out.append((seconds(s), seconds(tick), msg.note, tr.name))
    return sorted(out)


def mono_line(notes, top):
    """Highest (or lowest) note at each onset, cut at the next onset."""
    by_onset = {}
    for s, e, p, _ in notes:
        k = round(s, 3)
        cur = by_onset.get(k)
        if cur is None or (p > cur[2] if top else p < cur[2]):
            by_onset[k] = (s, e, p)
    line = [by_onset[k] for k in sorted(by_onset)]
    out = []
    for i, (s, e, p) in enumerate(line):
        if i + 1 < len(line):
            e = min(e, line[i + 1][0])
        if e - s >= MIN_NOTE:
            out.append((s, e, p))
    return out


MAX_FOLDED = 0.03  # share of melody notes that may be folded


def best_shift(pitches):
    """The highest whole-octave shift that leaves at most [MAX_FOLDED] of
    the notes outside LOW..HIGH (they are folded by [fold]); if none does,
    the shift with the fewest outside. A melody sounds better an octave up
    with a few folded notes than an octave down with none."""
    def outside(k):
        return sum(1 for p in pitches if not LOW <= p + 12 * k <= HIGH)
    ok = [k for k in range(-6, 5) if outside(k) <= MAX_FOLDED * len(pitches)]
    k = max(ok) if ok else min(range(-6, 5), key=lambda k: (outside(k), -k))
    return 12 * k


def fold(p):
    while p < LOW:
        p += 12
    while p > HIGH:
        p -= 12
    return p


def coil_version(notes, opts):
    trim = opts.get('trim')
    if trim:
        notes = [(s, min(e, trim), p, t) for s, e, p, t in notes if s < trim]
    mel_src = notes
    if 'melody_tracks' in opts:
        mel_src = [n for n in notes
                   if any(n[3].startswith(t) for t in opts['melody_tracks'])]
    melody = mono_line(mel_src, top=True)
    shift = best_shift([p for _, _, p in melody])
    melody = [(s, e, fold(p + shift)) for s, e, p in melody]

    # Bass: the lowest note at each onset, only where it is a separate,
    # lower note than the melody in the score (not the melody itself).
    raw_melody = mono_line(mel_src, top=True)

    def melody_at(t):
        for s, e, p in raw_melody:
            if s <= t < e:
                return p
        return None

    mel_low = min(p for _, _, p in melody)
    top = max(LOW + 11, min(mel_low - 1, LOW + 16))
    bass = []
    for s, e, p in mono_line(notes, top=False):
        m = melody_at(s)
        if m is not None and p >= m - 2:
            continue
        q = p + shift
        while q < LOW:
            q += 12
        while q > top:
            q -= 12
        if m is not None and q >= fold(m + shift):
            q -= 12  # keep the bass under the (folded) melody
            if q < LOW:
                continue
        bass.append((s, e, q))
    # A "bass" that is mostly the melody (single-line pieces): drop it.
    if len(bass) < 0.15 * len(melody):
        bass = []
    return melody, bass, shift


def write_midi(path, voices, text):
    mid = mido.MidiFile(ticks_per_beat=OUT_TPQ)
    meta = mido.MidiTrack()
    meta.append(mido.MetaMessage('set_tempo', tempo=OUT_TEMPO, time=0))
    # MIDI text is Latin-1; names in other scripts become '?' here (the
    # app's credits page keeps them).
    text = text.encode('latin-1', 'replace').decode('latin-1')
    meta.append(mido.MetaMessage('copyright', text=text[:120], time=0))
    mid.tracks.append(meta)
    for ch, (name, notes) in enumerate(voices):
        if not notes:
            continue
        tr = mido.MidiTrack()
        tr.append(mido.MetaMessage('track_name', name=name, time=0))
        events = []
        for s, e, p in notes:
            a, b = round(s * 960), round(e * 960)
            if b <= a:
                b = a + 1
            events.append((a, 1, p))  # on after off at the same tick
            events.append((b, 0, p))
        events.sort()
        last = 0
        for tick, kind, p in events:
            msg = 'note_on' if kind else 'note_off'
            tr.append(mido.Message(msg, channel=ch, note=p,
                                   velocity=100 if kind else 0,
                                   time=tick - last))
            last = tick
        mid.tracks.append(tr)
    mid.save(path)


# ---------------------------------------------------------------- own tunes

NOTE = {'C': 0, 'D': 2, 'E': 4, 'F': 5, 'G': 7, 'A': 9, 'B': 11}


def pitch(name):
    """'C#5' → 73 (C4 = 60)."""
    m = re.fullmatch(r'([A-G])([#b]?)(-?\d)', name)
    n = NOTE[m.group(1)] + {'#': 1, 'b': -1, '': 0}[m.group(2)]
    return n + 12 * (int(m.group(3)) + 1)


def line_from(spec, beat_s):
    """'E5:1 B4:.5 r:.5' → notes (start, end, pitch); 0.92 legato."""
    out, t = [], 0.0
    for tok in spec.split():
        name, beats = tok.split(':')
        d = float(beats) * beat_s
        if name != 'r':
            out.append((t, t + d * 0.92, pitch(name)))
        t += d
    return out


def korobeiniki():
    beat = 60 / 144
    a = ('E5:1 B4:.5 C5:.5 D5:1 C5:.5 B4:.5 '
         'A4:1 A4:.5 C5:.5 E5:1 D5:.5 C5:.5 '
         'B4:1.5 C5:.5 D5:1 E5:1 '
         'C5:1 A4:1 A4:2 '
         'r:.5 D5:1 F5:.5 A5:1 G5:.5 F5:.5 '
         'E5:1.5 C5:.5 E5:1 D5:.5 C5:.5 '
         'B4:1 B4:.5 C5:.5 D5:1 E5:1 '
         'C5:1 A4:1 A4:1 r:1 ')
    # Root-fifth bass, one chord per bar: Am Am E Am | Dm C E Am.
    bars = [('A2', 'E3'), ('A2', 'E3'), ('E2', 'B2'), ('A2', 'E3'),
            ('D3', 'A2'), ('C3', 'G2'), ('E2', 'B2'), ('A2', 'E3')]
    b = ' '.join(f'{r}:1 {f}:1 {r}:1 {f}:1' for r, f in bars) + ' '
    return line_from(a * 3, beat), line_from(b * 3, beat)


def jingle_bells():
    beat = 60 / 160
    verse = ('G4:1 E5:1 D5:1 C5:1 G4:3 G4:.5 G4:.5 '
             'G4:1 E5:1 D5:1 C5:1 A4:4 '
             'A4:1 F5:1 E5:1 D5:1 B4:4 '
             'G5:1 G5:1 F5:1 D5:1 E5:4 '
             'G4:1 E5:1 D5:1 C5:1 G4:4 '
             'G4:1 E5:1 D5:1 C5:1 A4:3 A4:1 '
             'A4:1 F5:1 E5:1 D5:1 G5:1 G5:1 G5:1 G5:1 '
             'A5:1 G5:1 F5:1 D5:1 C5:2 G5:2 ')
    chorus = ('E5:1 E5:1 E5:2 E5:1 E5:1 E5:2 '
              'E5:1 G5:1 C5:1.5 D5:.5 E5:4 '
              'F5:1 F5:1 F5:1.5 F5:.5 F5:1 E5:1 E5:1 E5:.5 E5:.5 '
              'E5:1 D5:1 D5:1 E5:1 D5:2 G5:2 '
              'E5:1 E5:1 E5:2 E5:1 E5:1 E5:2 '
              'E5:1 G5:1 C5:1.5 D5:.5 E5:4 '
              'F5:1 F5:1 F5:1.5 F5:.5 F5:1 E5:1 E5:1 E5:.5 E5:.5 '
              'G5:1 G5:1 F5:1 D5:1 C5:4 ')
    # Bass: one root per half bar.
    vb = 'C3 C3 C3 C3 C3 C3 F2 F2 F2 F2 G2 G2 G2 G2 C3 C3 ' \
         'C3 C3 C3 C3 C3 C3 F2 F2 F2 F2 G2 G2 G2 G2 C3 G2 '
    cb = 'C3 C3 C3 C3 C3 C3 C3 C3 F2 F2 C3 C3 D3 D3 G2 G2 ' \
         'C3 C3 C3 C3 C3 C3 C3 C3 F2 F2 C3 C3 G2 G2 C3 C3 '
    bass = ' '.join(f'{n}:2' for n in (vb + cb).split()) + ' '
    return line_from(verse + chorus, beat), line_from(bass, beat)


OWN = [
    ('korobeiniki', 'Korobeiniki ("Tetris" melody)', 'Russian folk song',
     korobeiniki),
    ('jingle_bells', 'Jingle Bells', 'James Lord Pierpont', jingle_bells),
]


# ---------------------------------------------------------------- main

def fit(notes):
    """Whole-song octave shift into LOW..HIGH (own tunes)."""
    mel, bass = notes
    shift = best_shift([p for _, _, p in mel])
    mel = [(s, e, fold(p + shift)) for s, e, p in mel]
    out_bass = []
    for s, e, p in bass:
        q = p + shift
        while q < LOW:
            q += 12
        out_bass.append((s, e, q))
    return mel, out_bass


def dart_str(s):
    return "'" + s.replace('\\', '\\\\').replace("'", "\\'") + "'"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--mutopia', default='/tmp/mutopia-clone')
    ap.add_argument('--root', default=os.getcwd())
    args = ap.parse_args()
    root = args.root
    assets = os.path.join(root, 'assets', 'library')
    os.makedirs(assets, exist_ok=True)
    if not os.path.isdir(os.path.join(args.mutopia, '.git')):
        subprocess.run(['git', 'clone', '-q', '--filter=blob:none',
                        '--no-checkout', MUTOPIA_REPO, args.mutopia],
                       check=True)
    import lilypond
    lpbin = os.path.dirname(lilypond.executable())

    entries = []
    work = tempfile.mkdtemp()
    for pid, title, composer, path, opts in PIECES:
        ly = subprocess.run(
            ['git', '-C', args.mutopia, 'show',
             f'{MUTOPIA_COMMIT}:ftp/{path}'],
            check=True, capture_output=True).stdout.decode('utf-8', 'replace')
        lic, url = license_of(ly)
        footer = header(ly, 'footer') or ''
        maint = header(ly, 'maintainer') or 'Mutopia contributor'
        src = os.path.join(work, pid + '.ly')
        open(src, 'w', encoding='utf-8').write(ly)
        subprocess.run([os.path.join(lpbin, 'convert-ly'), '-e', src],
                       check=True, capture_output=True)
        # LilyPond can exit non-zero for warnings in old scores and still
        # write the MIDI; the file is what counts.
        r = subprocess.run([os.path.join(lpbin, 'lilypond'),
                            '-dno-print-pages', '-dmidi-extension=mid',
                            '--loglevel=ERROR', '-o', os.path.join(work, pid),
                            src], capture_output=True)
        if not os.path.exists(os.path.join(work, pid + '.mid')):
            sys.exit(f'{pid}: LilyPond failed: {r.stderr.decode()[-800:]}')
        original = os.path.join(assets, f'{pid}.original.mid')
        shutil.copy(os.path.join(work, pid + '.mid'), original)
        notes = notes_of(original)
        mel, bass, _ = coil_version(notes, opts)
        credit = (f'{title}, {composer}. Typeset by {maint} for the Mutopia '
                  f'Project ({footer}), {lic}.')
        write_midi(os.path.join(assets, f'{pid}.coil.mid'),
                   [('Melody', mel), ('Bass', bass)],
                   credit + ' Coil arrangement: melody and bass, '
                   'transposed (Tesla MIDI).')
        entries.append(dict(id=pid, title=opts.get('coil_title', title),
                            composer=composer, license=lic, url=url or '',
                            source=f'Mutopia Project, {footer}',
                            typesetter=maint, original=True,
                            voices=2 if bass else 1,
                            seconds=round(max(e for _, e, _ in mel))))
        print(f'{pid:15} {lic:13} melody {len(mel):4} '
              f'[{min(p for *_, p in mel)}..{max(p for *_, p in mel)}] '
              f'bass {len(bass):4} '
              f'[{min((p for *_, p in bass), default=0)}..'
              f'{max((p for *_, p in bass), default=0)}]')

    for pid, title, composer, fn in OWN:
        mel, bass = fit(fn())
        write_midi(os.path.join(assets, f'{pid}.coil.mid'),
                   [('Melody', mel), ('Bass', bass)],
                   f'{title}, {composer} (public domain). Arrangement: '
                   'Tesla MIDI.')
        entries.append(dict(id=pid, title=title, composer=composer,
                            license='Public Domain', url='',
                            source='Own arrangement (Tesla MIDI)',
                            typesetter='', original=False,
                            voices=2 if bass else 1,
                            seconds=round(max(e for _, e, _ in mel))))
        print(f'{pid:15} own           melody {len(mel):4} bass {len(bass):4}')
    shutil.rmtree(work)

    lines = [
        '// GENERATED by tool/library/build_library.py — do not edit.',
        '/// Bundled classics (Library → Classics): public-domain and',
        '/// Creative Commons pieces from the Mutopia Project (pinned commit',
        f'/// {MUTOPIA_COMMIT[:12]}) and own arrangements. Each has a',
        '/// coil version (melody + bass, 65–392 Hz) and, for Mutopia pieces,',
        '/// the original MIDI compiled from the score, notes unchanged.',
        'library;',
        '',
        'class Classic {',
        '  final String id;',
        '  final String title;',
        '  final String composer;',
        '  final String license;',
        '  final String licenseUrl;',
        '  final String source;',
        '  final String typesetter;',
        '  final bool hasOriginal;',
        '  final int coilVoices;',
        '  final int seconds;',
        '  const Classic(this.id, this.title, this.composer, this.license,',
        '      this.licenseUrl, this.source, this.typesetter,',
        '      this.hasOriginal, this.coilVoices, this.seconds);',
        '',
        "  String get coilAsset => 'assets/library/$id.coil.mid';",
        "  String get originalAsset => 'assets/library/$id.original.mid';",
        '',
        '  /// Credit is required for CC BY / CC BY-SA, and given for all.',
        "  bool get needsCredit => license != 'Public Domain';",
        '}',
        '',
        'const List<Classic> classics = [',
    ]
    for e in entries:
        lines.append(
            f"  Classic({dart_str(e['id'])}, {dart_str(e['title'])}, "
            f"{dart_str(e['composer'])}, {dart_str(e['license'])}, "
            f"{dart_str(e['url'])}, {dart_str(e['source'])}, "
            f"{dart_str(e['typesetter'])}, {str(e['original']).lower()}, "
            f"{e['voices']}, {e['seconds']}),")
    lines.append('];')
    open(os.path.join(root, 'lib', 'core', 'tunes', 'classics.dart'), 'w',
         encoding='utf-8').write('\n'.join(lines) + '\n')


if __name__ == '__main__':
    main()

"""Write device-test MIDI files without mido (format 1, 480 tpq, 120 bpm)."""
import struct, sys, os

TPQ = 480

def vlq(n):
    out = [n & 0x7F]
    n >>= 7
    while n:
        out.append((n & 0x7F) | 0x80)
        n >>= 7
    return bytes(reversed(out))

def track(events, name=None):
    """events: list of (tick, bytes) absolute; returns MTrk chunk."""
    evs = []
    if name:
        nb = name.encode()
        evs.append((0, b'\xff\x03' + vlq(len(nb)) + nb))
    evs += events
    evs.sort(key=lambda e: (e[0], 0 if e[1][0] & 0xF0 == 0x80 else 1))
    data = b''
    t = 0
    for tick, ev in evs:
        data += vlq(tick - t) + ev
        t = tick
    data += b'\x00\xff\x2f\x00'
    return b'MTrk' + struct.pack('>I', len(data)) + data

def notes(ch, seq, start=0, dur=TPQ, vel=90, program=None):
    """seq: list of note numbers or tuples (chords); one per beat."""
    ev = []
    if program is not None:
        ev.append((0, bytes([0xC0 | ch, program])))
    t = start
    for item in seq:
        chord = item if isinstance(item, tuple) else (item,)
        for n in chord:
            if n is None:
                continue
            ev.append((t, bytes([0x90 | ch, n, vel])))
            ev.append((t + dur - 10, bytes([0x80 | ch, n, 0])))
        t += dur
    return ev

def write(path, tracks):
    tempo = track([(0, b'\xff\x51\x03' + (500000).to_bytes(3, 'big'))], name='Tempo')
    chunks = [tempo] + tracks
    with open(path, 'wb') as f:
        f.write(b'MThd' + struct.pack('>IHHH', 6, 1, len(chunks), TPQ))
        for c in chunks:
            f.write(c)

out = sys.argv[1]
os.makedirs(out, exist_ok=True)

# --- M16 parts test ------------------------------------------------------
bars = 8
melody = [72, 74, 76, 77, 79, 77, 76, 74] * bars           # ch0, track "Melody"
melody2 = [None, 67, None, 69, None, 71, None, 72] * bars  # ch0 again, track "Melody 2"
bass = [36, 36, 43, 43] * (2 * bars)                       # ch1 program 33
strings = [(60, 64)] * 8 * bars                            # ch2 program 48
brass = [None, None, 55, None] * (2 * bars)                # ch3 program 61
drums = [36, 42, 38, 42] * (2 * bars)                      # ch9
write(os.path.join(out, 'dt_parts.mid'), [
    track(notes(0, melody, program=0), name='Melody'),
    track(notes(1, bass, program=33) + notes(2, strings, program=48)
          + notes(3, brass, program=61)),                  # no name, 3 channels
    track(notes(9, drums), name='Drums'),
    track(notes(0, melody2), name='Melody 2'),             # shares ch0
])

# --- arpeggio test (part J) ----------------------------------------------
# Held triads, 2 beats each, plus a sustained 4-note chord; single channel.
chords = [(48, 52, 55), (53, 57, 60), (55, 59, 62), (48, 52, 55, 60)] * 4
write(os.path.join(out, 'dt_chords.mid'), [
    track(notes(0, chords, dur=2 * TPQ, program=0), name='Chords'),
])
print('ok')

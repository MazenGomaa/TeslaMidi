"""Pulse statistics of an exported Tesla MIDI WAV (16-bit mono).

Pulse = run of non-zero samples. Prints count, width, max BPS in 1 s windows,
min gap, and, if asked, pulse start times in a window.
"""
import sys, wave, struct
from collections import Counter

def pulses(path):
    w = wave.open(path)
    rate, n = w.getframerate(), w.getnframes()
    data = struct.unpack('<%dh' % n, w.readframes(n))
    starts, widths = [], []
    i = 0
    while i < n:
        if data[i] != 0:
            j = i
            while j < n and data[j] != 0:
                j += 1
            starts.append(i)
            widths.append(j - i)
            i = j
        else:
            i += 1
    return rate, n, data, starts, widths

for path in sys.argv[1:]:
    rate, n, data, st, wd = pulses(path)
    t = [s / rate for s in st]
    bps = Counter(int(x) for x in t)
    gaps = [(st[k + 1] - st[k] - wd[k]) / rate * 1e3 for k in range(len(st) - 1)]
    print(f'{path.split(chr(92))[-1]}: {n/rate:.1f} s, rate {rate}, pulses {len(st)}, '
          f'width {min(wd)}-{max(wd)} samples, peak |x| {max(abs(v) for v in data)}, '
          f'max BPS {max(bps.values()) if bps else 0}, min gap {min(gaps) if gaps else 0:.2f} ms')
    # rough pitch content: histogram of intervals between consecutive pulses
    iv = Counter(round(rate / (st[k + 1] - st[k])) for k in range(len(st) - 1))
    print('  top rates (Hz):', ', '.join(f'{f}:{c}' for f, c in iv.most_common(8)))

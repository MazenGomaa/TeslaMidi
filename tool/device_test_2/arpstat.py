"""Arpeggio check: runs of equal pulse spacing = one note's turn.
Reports the shortest spacing vs the highest note in the file, and run lengths.
"""
import sys, wave, struct, statistics
w = wave.open(sys.argv[1]); rate = w.getframerate(); n = w.getnframes()
d = struct.unpack('<%dh' % n, w.readframes(n))
st = [i for i in range(1, n) if d[i] != 0 and d[i - 1] == 0]
iv = [st[k + 1] - st[k] for k in range(len(st) - 1)]
print('pulses', len(st), 'min spacing', min(iv), 'samples =', round(rate / min(iv), 1), 'Hz')
# runs of near-equal spacing (+-1 sample); ignore long silences (> 20 ms)
runs, cur, start = [], [iv[0]], st[0]
for k in range(1, len(iv)):
    if abs(iv[k] - cur[-1]) <= 1 and iv[k] < rate * 0.02:
        cur.append(iv[k])
    else:
        runs.append((start, len(cur), statistics.mean(cur)))
        cur, start = [iv[k]], st[k]
runs.append((start, len(cur), statistics.mean(cur)))
lens = [cnt * m / rate * 1000 for _, cnt, m in runs if m < rate * 0.02]
print('note turns:', len(lens), 'median %.1f ms' % statistics.median(lens),
      'min %.1f ms' % min(lens), 'max %.1f ms' % max(lens))
print('first turns (t ms, Hz, pulses):')
for s, cnt, m in runs[:12]:
    print('  %7.1f  %6.1f  %d' % (s / rate * 1000, rate / m, cnt))

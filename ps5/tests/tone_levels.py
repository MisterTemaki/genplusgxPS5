#!/usr/bin/env python3
"""The level of given tones in a raw stereo s16 sound dump (the host's GENPLUS_HOST_CORE_AUDIO or
GENPLUS_HOST_AUDIO_DUMP), left channel, over half a second from a given time: one amplitude per frequency (a single
DFT bin each), so a mix of tones (the PSG's and the YM2612's) can be checked one by one.

  tone_levels.py <dump> <rate> <start_s> <hz> [<hz>...]     prints "<hz>=<amplitude>" for each
  tone_levels.py <dump> <rate> <start_s> --edges <samples>   from start_s (up to 3 s), the sample-to-sample steps' RMS
                                                            next to a frame's edge (every <samples>: 735 at 44.1 kHz
                                                            and 60 Hz) and elsewhere: "edge=<rms> other=<rms>" (a
                                                            click at every frame's edge makes the first larger)

Pure Python: no numpy needed.
"""
import math
import sys
from array import array

path, rate, start = sys.argv[1], float(sys.argv[2]), float(sys.argv[3])
samples = array("h")
with open(path, "rb") as f:
    samples.frombytes(f.read())
left = samples[0::2]
first = int(rate * start)
if sys.argv[4:5] == ["--edges"]:
    period = int(sys.argv[5])
    x = left[first:first + int(rate * 3)]
    edge, other = [], []
    for i in range(1, len(x)):
        step = (x[i] - x[i - 1]) ** 2
        if (first + i) % period in (0, 1, 2, period - 1, period - 2):
            edge.append(step)
        else:
            other.append(step)
    if not edge or not other:
        print("too short")
        sys.exit(1)
    print("edge=%d other=%d" % (round((sum(edge) / len(edge)) ** 0.5), round((sum(other) / len(other)) ** 0.5)))
    sys.exit(0)
x = left[first:first + int(rate * 0.5)]
if len(x) < rate * 0.25:
    print("too short: %d samples from %.2f s" % (len(x), start))
    sys.exit(1)
out = []
for hz in map(float, sys.argv[4:]):
    w = 2 * math.pi * hz / rate
    c = s = 0.0
    for i, v in enumerate(x):
        c += v * math.cos(w * i)
        s += v * math.sin(w * i)
    out.append("%g=%d" % (hz, round(2 * math.hypot(c, s) / len(x))))
print(" ".join(out))

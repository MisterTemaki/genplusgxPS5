#!/usr/bin/env python3
"""Checks PicoDrive's relocatable object (pico32x/picodrive.mk): the only global symbols it defines are the renamed
libretro API (pd_retro_*), so none of its names can clash with Genesis Plus GX's or the app's.

  check_pd_symbols.py <nm> <picodrive.o>
"""
import subprocess
import sys

nm, obj = sys.argv[1], sys.argv[2]
out = subprocess.run([nm, "--defined-only", "-g", obj], capture_output=True, text=True, check=True).stdout
bad, api = [], 0
for line in out.splitlines():
    parts = line.split()
    if len(parts) < 3:
        continue
    name = parts[2]
    if name.startswith("pd_retro_"):
        api += 1
    else:
        bad.append(line)
if bad or api < 20:
    print("picodrive.o: %d pd_retro_ symbol(s); other globals: %s" % (api, bad[:20]))
    sys.exit(1)
print("picodrive.o: %d libretro functions global (pd_retro_*), every other symbol local" % api)

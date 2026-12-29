#!/usr/bin/env python3
"""Checks PicoDrive's relocatable object (pico32x/picodrive.mk): the only global symbols it defines are the renamed
libretro API (pd_retro_*) and pico32x/pd_mix.c's three (pd_sound_state_*, 2.6.0), so none of its names can clash with
Genesis Plus GX's or the app's.

  check_pd_symbols.py <nm> <picodrive.o>
"""
import subprocess
import sys

nm, obj = sys.argv[1], sys.argv[2]
out = subprocess.run([nm, "--defined-only", "-g", obj], capture_output=True, text=True, check=True).stdout
OWN = {"pd_sound_state_size", "pd_sound_state_save", "pd_sound_state_load"}
bad, api, own = [], 0, set()
for line in out.splitlines():
    parts = line.split()
    if len(parts) < 3:
        continue
    name = parts[2]
    if name.startswith("pd_retro_"):
        api += 1
    elif name in OWN:
        own.add(name)
    else:
        bad.append(line)
if bad or api < 20 or own != OWN:
    print("picodrive.o: %d pd_retro_ symbol(s), %s of pd_mix.c's; other globals: %s" % (api, sorted(own), bad[:20]))
    sys.exit(1)
print("picodrive.o: %d libretro functions global (pd_retro_*) and pd_mix.c's 3, every other symbol local" % api)

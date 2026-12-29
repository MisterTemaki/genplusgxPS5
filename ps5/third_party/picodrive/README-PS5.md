# PicoDrive in Genesis Plus GX PS5 (2.5.0)

The app's second core, for 32X games (genplusgxPS5#5). Genesis Plus GX doesn't emulate the 32X; PicoDrive does, and it is
the core RetroArch runs the 32X with.

- **Source:** https://github.com/libretro/picodrive at `dbdec263599e9aed2a845899ee7e2c32ee74ef0c` (2026-12-16,
  "libretro: memory map for Master System and Game Gear"), PicoDrive 2.05 as RetroArch builds it. Its submodule
  `pico/sound/emu2413` at `a2dfc20ff507e4fd075cd325620bcea655e2c1f7` (digital-sound-antiques/emu2413).
- **Files taken:** the core (`pico/`, without its ARM/MIPS assembly and the SVP recompiler), the C CPU cores (`cpu/fame`,
  `cpu/cz80`, `cpu/sh2` without the SH-2 recompiler `compiler.c`, `cpu/drc/cmn.c`), the libretro glue
  (`platform/libretro/libretro.c`, its core options and the libretro-common files it uses, the PNG reader among them),
  from `platform/common/` the files the libretro build compiles (`mp3.c`, `mp3_sync.c`, `mp3_dummy.c`, `upscale.c`) and
  the headers they need (`emu.h`, `upscale.h`, ...), `unzip/`, and `COPYING`, `AUTHORS`, `README.md`, `ChangeLog`. From
  the libpicofe submodule (notaz/libpicofe at `9ed5822`) only `plat.h`, a header `emu.h` includes, and its `README` (the
  licence). Nothing else of the repository (the standalone frontends, the rest of libpicofe, Cyclone, DrZ80, libchdr,
  Tremor) is used. zlib, which the libretro build needs, is the copy Genesis Plus GX already carries
  (`core/cd_hw/libchdr/deps/zlib-1.3.1`, the zlib licence).
- **Changed:** nothing; every file is as in that commit. What the app adds is outside this folder: `ps5/pico32x/` (the
  build, pico32x/picodrive.mk; empty Ogg Vorbis functions, pd_stubs.c, since Sega CD games go to Genesis Plus GX; and,
  since 2.6.0, pd_mix.c and pd_pwm.c, which compile `pico/sound/mix.c` and `pico/32x/pwm.c` in their place, unchanged,
  #included, and add the functions that read and set the mixer filters' and the PWM's state for run-ahead) and the
  frontend's core table (frontend/fe_core.cpp).
- **Built as:** the flags of its libretro build for x86-64 (`-DEMU_F68K -D_USE_CZ80 -DFAMEC_NO_GOTOS -D__LIBRETRO__
  -DUSE_LIBRETRO_VFS`), without the SH-2 recompiler (it needs executable memory): the 32X's two SH-2s run on PicoDrive's
  interpreter (MAME's SH-2 core). Its objects are linked into one object whose only global names are the libretro API,
  renamed `pd_retro_*`, and (2.6.0) pd_mix.c's `pd_sound_state_size`, `pd_sound_state_save` and `pd_sound_state_load`.

## Licences

- PicoDrive: its own licence, in `COPYING` (the MAME licence): non-commercial, the source of modified versions to be
  published, the notice kept. Genesis Plus GX's licence has the same terms, and this port and its builds are
  non-commercial.
- The parts PicoDrive takes in, each under its own terms (their notices are in the files): the SH-2 core
  (`cpu/sh2/mame`, Juergen Buchmueller, freeware for non-commercial use), FAME (`cpu/fame`, Chui, after C68K by Stephane
  Dallongeville), CZ80 (`cpu/cz80`, Stephane Dallongeville, modified by NJ), the YM2612 and SN76496 from MAME
  (Jarek Burczynski, Tatsuyuki Satoh, MAME development), the Sega CD's CD controller and graphics from Genesis Plus GX
  (Eke-Eke), unzip from MAME; emu2413 (Mitsutaka Okazaki): MIT (`pico/sound/emu2413/LICENSE`); the resampler
  (`pico/sound/resampler.c`) and the upscalers (`platform/common/upscale.c`/`.h`), irixxxx: GPL-2.0-or-later **or** the
  MAME licence, used here under the MAME licence;
  libretro-common and libretro.h: MIT.
- No GPL-only file is compiled in: the two files offered under the GPL **or** the MAME licence (`pico/sound/resampler.c`,
  `platform/common/upscale.c`) are used under the MAME licence, and libpicofe's `plat.h` (GPL-2.0-or-later, LGPL-2.1-or-later
  or the MAME licence, its `README`) under the MAME licence too.

Authors: notaz, irixxxx, fDave, Chui, Stephane Dallongeville, NJ, Reesy & FluBBa, and the others in `AUTHORS`.

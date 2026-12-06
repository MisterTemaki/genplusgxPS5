// Genesis Plus GX PS5 frontend (2.4.0): what RetroAchievements identifies the running game by, from the core's own
// records (fe_racore.c, a C bridge built with the core's headers as fe_netid.c is).
// SPDX-License-Identifier: MIT
#pragma once

#ifdef __cplusplus
extern "C" {
#endif

// 1 when the core booted a Sega CD disc (not a cartridge, nor a cartridge with the CD hardware: those are identified by
// their ROM file), with *sector0 at the first bytes of the disc's sector 0 as the core read them when it opened the disc
// and *size their count (0x210); 0 otherwise.
// Those bytes are copied as the core reads them: the link wraps cdd_load (cd_hw/cdd.c: it reads them into the buffer it
// is given, the cartridge area when loadrom.c's load_rom opens the game), because the core then reuses that area for
// the RAM cartridge (cd_cart.c clears it) before the game's first frame.
int fe_racore_disc(const unsigned char** sector0, unsigned* size);

#ifdef __cplusplus
}
#endif

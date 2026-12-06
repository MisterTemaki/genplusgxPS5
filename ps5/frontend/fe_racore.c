// Genesis Plus GX PS5 frontend (2.4.0): what RetroAchievements identifies the running game by (fe_racore.h).
// SPDX-License-Identifier: MIT

#include "fe_racore.h"

#include "shared.h"

#include <string.h>

// the first bytes of sector 0 of the disc load_rom opened last (cdd_load's copy), and whether it opened one
static unsigned char s_sector0[0x210];
static int s_have = 0;

int __real_cdd_load(char* filename, char* header);

// The link's --wrap=cdd_load sends loadrom.c's calls here. Only the one that opens the game itself is looked at (its
// buffer is the cartridge area); the others read a disc for a cartridge with the CD hardware (into cdc.ram), or swap
// discs (libretro.c's disk control, which this app doesn't use).
int __wrap_cdd_load(char* filename, char* header)
{
	const int is_game = header == (char*)cart.rom;
	const int r = __real_cdd_load(filename, header);
	if (is_game)
	{
		s_have = r > 0;
		if (s_have)
			memcpy(s_sector0, header, sizeof(s_sector0));
	}
	return r;
}

int fe_racore_disc(const unsigned char** sector0, unsigned* size)
{
	*sector0 = 0;
	*size = 0;
	// booted from the disc (boot 0x00); a cartridge with the CD hardware boots from the cartridge (0x40)
	if (system_hw != SYSTEM_MCD || scd.cartridge.boot != 0x00 || !cdd.loaded || !s_have)
		return 0;
	*sector0 = s_sector0;
	*size = sizeof(s_sector0);
	return 1;
}

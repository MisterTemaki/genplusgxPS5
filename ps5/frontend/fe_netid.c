// Genesis Plus GX PS5 frontend (2.3.0): what identifies the running game for netplay (fe_netid.h).
// SPDX-License-Identifier: MIT

#include "fe_netid.h"

#include "shared.h"

#include <stdio.h>
#include <string.h>
#include <zlib.h>

static const char* SystemKey(void)
{
	if (system_hw == SYSTEM_MCD)
		return "segacd";
	if (system_hw == SYSTEM_PICO)
		return "pico";
	if (system_hw < SYSTEM_MARKIII)
		return "sg1000";
	if (system_hw < SYSTEM_GG)
		return "mastersystem";
	if (system_hw < SYSTEM_MD)
		return "gamegear";
	return "megadrive"; // the model's own number follows (a Master System game on the Mega Drive: 81)
}

void fe_netid_game(char* out, unsigned long size)
{
	if (!out || !size)
		return;
	unsigned long used = 0;
	out[0] = 0;
#define ADD(...)                                                                                                      \
	do                                                                                                                \
	{                                                                                                                 \
		if (used < size)                                                                                              \
		{                                                                                                             \
			const int n = snprintf(out + used, size - used, __VA_ARGS__);                                             \
			used = n < 0 ? size : used + (unsigned long)n;                                                            \
		}                                                                                                             \
	} while (0)
	ADD("system=%s/%02x\n", SystemKey(), (unsigned)system_hw);
	if (cart.romsize)
		ADD("rom=%08lx:%lu\n", (unsigned long)crc32(0L, cart.rom, cart.romsize), (unsigned long)cart.romsize);
	if (system_hw == SYSTEM_MCD)
	{
		uLong toc = crc32(0L, Z_NULL, 0);
		int t;
		for (t = 0; t < cdd.toc.last && t < 100; t++)
		{
			const int v[3] = {cdd.toc.tracks[t].start, cdd.toc.tracks[t].end, cdd.toc.tracks[t].type};
			toc = crc32(toc, (const Bytef*)v, sizeof(v));
		}
		ADD("bios=%08lx\n", (unsigned long)crc32(0L, scd.bootrom, sizeof(scd.bootrom)));
		ADD("disc=%08lx:%d tracks:%d\n", (unsigned long)toc, cdd.toc.last, cdd.toc.end);
		ADD("header=%.14s/%.48s/%04x\n", rominfo.product, rominfo.international, (unsigned)rominfo.checksum);
		ADD("ramcart=%lu\n", scd.cartridge.id ? (unsigned long)scd.cartridge.mask + 1 : 0UL);
	}
	ADD("region=%02x/%d\n", (unsigned)region_code, (int)vdp_pal);
	ADD("battery=%lu\n", fe_netid_battery_size());
#undef ADD
	if (used >= size)
		out[size - 1] = 0;
}

unsigned long fe_netid_battery_size(void)
{
	unsigned long n = sram.on ? sizeof(sram.sram) : 0;
	if (system_hw == SYSTEM_MCD)
	{
		n += sizeof(scd.bram);
		if (scd.cartridge.id)
			n += (unsigned long)scd.cartridge.mask + 1;
	}
	return n;
}

void fe_netid_battery_save(unsigned char* out)
{
	if (sram.on)
	{
		memcpy(out, sram.sram, sizeof(sram.sram));
		out += sizeof(sram.sram);
	}
	if (system_hw == SYSTEM_MCD)
	{
		memcpy(out, scd.bram, sizeof(scd.bram));
		out += sizeof(scd.bram);
		if (scd.cartridge.id)
			memcpy(out, scd.cartridge.area, (size_t)scd.cartridge.mask + 1);
	}
}

void fe_netid_battery_load(const unsigned char* in)
{
	if (sram.on)
	{
		memcpy(sram.sram, in, sizeof(sram.sram));
		in += sizeof(sram.sram);
	}
	if (system_hw == SYSTEM_MCD)
	{
		memcpy(scd.bram, in, sizeof(scd.bram));
		in += sizeof(scd.bram);
		if (scd.cartridge.id)
			memcpy(scd.cartridge.area, in, (size_t)scd.cartridge.mask + 1);
	}
}

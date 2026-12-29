// Genesis Plus GX PS5 frontend (2.3.0): what identifies the running game for netplay (fe_netid.h).
// SPDX-License-Identifier: MIT

#include "fe_netid.h"

#include "shared.h"
#include "blip_buf.h"
#include "gamepad.h"
#include "teamplayer.h"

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
		{
			// the BIOS's bytes, but its H-INT vector at $70-$73, which the game and a reset write (mem68k.c, scd.c)
			static const Bytef zero[4] = {0, 0, 0, 0};
			uLong bios = crc32(0L, scd.bootrom, 0x70);
			bios = crc32(bios, zero, sizeof(zero));
			bios = crc32(bios, scd.bootrom + 0x74, sizeof(scd.bootrom) - 0x74);
			ADD("bios=%08lx\n", (unsigned long)bios);
		}
		ADD("disc=%08lx:%d tracks:%d\n", (unsigned long)toc, cdd.toc.last, cdd.toc.end);
		ADD("header=%.14s/%.48s/%04x\n", rominfo.product, rominfo.international, (unsigned)rominfo.checksum);
		ADD("ramcart=%lu\n", scd.cartridge.id ? (unsigned long)scd.cartridge.mask + 1 : 0UL);
	}
	// the add-on the game runs with (the setting applies when a game loads): the Sega CD under a cartridge (MSU-MD), MD+
	ADD("add_on=%s\n", system_hw == SYSTEM_MCD ? (scd.cartridge.boot ? "sega cd (cartridge)" : "sega cd") :
		(cart.special & HW_MEGASD) ? "md+ (megasd)" : "none");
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

// What the core keeps between frames and its states leave out (fe_netid.h): fixed-size fields, in this order.
enum
{
	kBlips = 4,
	kHiddenFixed = 4 + 4 + 4 + 4 + 8 + kBlips * 8 // refresh, prefetch address and data, the YM2612's busy flag, 5 flags
												// and 3 zeros, the sound buffers' time offsets
};

unsigned long fe_netid_hidden_size(void)
{
	return kHiddenFixed + gamepad_context_size() + teamplayer_context_size();
}

static unsigned char* Put32(unsigned char* out, uint32 v)
{
	memcpy(out, &v, 4);
	return out + 4;
}

static const unsigned char* Get32(const unsigned char* in, uint32* v)
{
	memcpy(v, in, 4);
	return in + 4;
}

void fe_netid_hidden_save(unsigned char* out)
{
	out = Put32(out, (uint32)m68k.refresh_cycles); // when the 68000's next bus refresh delay comes (a load sets it anew)
	out = Put32(out, m68k.pref_addr);              // its prefetch
	out = Put32(out, m68k.pref_data);
	out = Put32(out, (uint32)sound_fm_busy_get());
	out[0] = odd_frame; // the interlaced field (a load starts on the even one, and the mode is found again next frame)
	out[1] = interlaced;
	out[2] = im2_flag;
	out[3] = z80_last_fetch;
	out[4] = system_pause_get(); // the Master System's PAUSE (its NMI comes on a press)
	out[5] = out[6] = out[7] = 0;
	out += 8;
	for (int i = 0; i < kBlips; i++) // the Mega CD's PCM and CD audio are clocked from them (audio_reset clears them)
	{
		const unsigned long long offset = snd.blips[i] ? blip_get_offset(snd.blips[i]) : 0;
		memcpy(out, &offset, 8);
		out += 8;
	}
	gamepad_context_save(out);
	teamplayer_context_save(out + gamepad_context_size());
}

void fe_netid_hidden_load(const unsigned char* in)
{
	uint32 v;
	in = Get32(in, &v);
	m68k.refresh_cycles = (sint)v;
	in = Get32(in, &v);
	m68k.pref_addr = v;
	in = Get32(in, &v);
	m68k.pref_data = v;
	in = Get32(in, &v);
	sound_fm_busy_set((int)v);
	odd_frame = in[0];
	interlaced = in[1];
	im2_flag = in[2];
	z80_last_fetch = in[3];
	if (interlaced != ((reg[12] & 0x02) >> 1))
		bitmap.viewport.changed |= 2; // the mode changed in the last frame: the next one's start finds it (system.c)
	system_pause_set(in[4]);
	in += 8;
	for (int i = 0; i < kBlips; i++)
	{
		unsigned long long offset;
		memcpy(&offset, in, 8);
		in += 8;
		if (snd.blips[i])
			blip_set_offset(snd.blips[i], offset);
	}
	if (im2_flag && (reg[1] & 0x04))
	{
		// double resolution (interlace mode 2): its drawing, as the frame that finds the mode sets it (system.c)
		parse_satb = parse_satb_m5_im2;
		render_bg = (reg[11] & 0x04) ? render_bg_m5_im2_vs : render_bg_m5_im2;
		render_obj = (reg[12] & 0x08) ? render_obj_m5_im2_ste : render_obj_m5_im2;
	}
	gamepad_context_load(in);
	teamplayer_context_load(in + gamepad_context_size());
}

// ---- 2.6.0: run-ahead: the sound path between two frames -----------------------------------------------------------------
// Each sound buffer the game has (blip_state_*: its rate, timing, integrators and the samples not read yet), the
// YM2612's last output, and the low-pass filter's and equalizer's state.

unsigned long fe_netid_sound_size(void)
{
	unsigned long size = 2 * 4 + audio_filters_size();
	for (int i = 0; i < kBlips; i++)
		if (snd.blips[i])
			size += blip_state_size(snd.blips[i]);
	return size;
}

void fe_netid_sound_save(unsigned char* out)
{
	int fm[2];
	sound_fm_last_get(fm);
	memcpy(out, fm, sizeof(fm));
	out += sizeof(fm);
	audio_filters_save(out);
	out += audio_filters_size();
	for (int i = 0; i < kBlips; i++)
		if (snd.blips[i])
		{
			blip_state_save(snd.blips[i], out);
			out += blip_state_size(snd.blips[i]);
		}
}

void fe_netid_sound_load(const unsigned char* in)
{
	int fm[2];
	memcpy(fm, in, sizeof(fm));
	sound_fm_last_set(fm);
	in += sizeof(fm);
	audio_filters_load(in);
	in += audio_filters_size();
	for (int i = 0; i < kBlips; i++)
		if (snd.blips[i])
		{
			blip_state_load(snd.blips[i], in);
			in += blip_state_size(snd.blips[i]);
		}
}

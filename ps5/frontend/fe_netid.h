// Genesis Plus GX PS5 frontend (2.3.0): what identifies the running game for netplay, from the core's own records
// (fe_netid.c reads them, as fe_bram.c does the backup RAM).
// SPDX-License-Identifier: MIT
#pragma once

#ifdef __cplusplus
extern "C" {
#endif

// "key=value" lines (fe_netplay.h's identity): the system; a cartridge's bytes (CRC-32 and size); for a Sega CD game, its
// BIOS's bytes and its disc's table of contents (each track's start, end and kind: the same disc as a .chd or a .cue
// gives the same lines) and the header the core read from it. Written into out (size bytes, always ended).
void fe_netid_game(char* out, unsigned long size);

// The battery RAM the core's state leaves out (the cartridge's save RAM, the Sega CD's backup RAM and RAM cartridge),
// which netplay sends with the state so every console plays with the host's: its size, and a copy out of / back into
// the core.
unsigned long fe_netid_battery_size(void);
void fe_netid_battery_save(unsigned char* out);
void fe_netid_battery_load(const unsigned char* in);

// What the core keeps from one frame to the next and its state leaves out (a load resets it): the 68000's bus refresh
// timing and prefetch, the YM2612's busy flag, the interlaced field, the pads' and the 4-player adapter's own state.
// Netplay sends it with the state too, so a console that loads one to run frames again goes on exactly as the others.
unsigned long fe_netid_hidden_size(void);
void fe_netid_hidden_save(unsigned char* out);
void fe_netid_hidden_load(const unsigned char* in);

#ifdef __cplusplus
}
#endif

// Genesis Plus GX PS5 (2.4.0): a game's RetroAchievements hash (fe_ra.h identifies the game by it).
//
// RetroAchievements identifies the games of these systems as rcheevos's rc_hash does (rhash/hash.c, hash_disc.c):
//   - a cartridge (Mega Drive / Genesis, Master System, Game Gear, SG-1000): the MD5 of its ROM file, the whole file as
//     it is (rc_hash_generate_from_buffer: no header is taken off). What is hashed is the file's bytes, whatever holds
//     them: a .zip or a .7z gives the entry the app plays (fe_games.h, ReadFromArchive: the bytes the core got), anything
//     else is the file itself. Never the core's copy in memory: Genesis Plus GX takes copier headers off, de-interleaves
//     .smd dumps and swaps the bytes of Mega Drive ROMs.
//   - a Sega CD disc (.cue, .chd, .iso): the MD5 of the first 512 bytes of the first data track's sector 0 (the volume
//     and ROM headers; rc_hash_sega_cd), which must start with "SEGADISCSYSTEM  ". The core reads exactly those bytes
//     when it opens the disc (cd_hw/cdd.c, cdd_load: the sector's first 0x210 bytes of user data, after a raw sector's
//     16-byte header); fe_racore.h hands them over, so the disc is not opened a second time.
// Files on a network share are read through netfs like any file.
//
// SPDX-License-Identifier: MIT
#pragma once

#include <cstddef>
#include <cstdint>
#include <string>

namespace fe::rahash
{
// The biggest ROM file this reads: the core's own limit (MAXROMSIZE, 32 MiB).
constexpr size_t kMaxRom = 32u << 20;
// The bytes of a Sega CD disc's sector 0 that RetroAchievements hashes.
constexpr size_t kDiscHeader = 512;

// The RetroAchievements hash of the cartridge in the file at `path` (32 lowercase hex digits). false with the reason.
bool HashFile(const std::string& path, std::string* hash, std::string* why);

// The same for a cartridge's bytes already in memory (a ROM taken out of an archive).
std::string HashBytes(const uint8_t* data, size_t size);

// A Sega CD disc's, from its sector 0's first bytes (at least kDiscHeader). false with the reason ("not a Sega CD disc").
bool HashDisc(const uint8_t* sector0, size_t size, std::string* hash, std::string* why);
} // namespace fe::rahash

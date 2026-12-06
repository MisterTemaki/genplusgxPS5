// Genesis Plus GX PS5 (2.4.0): a game's RetroAchievements hash (fe_rahash.h).
// SPDX-License-Identifier: MIT

#include "fe_rahash.h"

#include "rc_consoles.h"
#include "rc_hash.h"

#include <cstdio>
#include <cstring>
#include <vector>

namespace fe::rahash
{
std::string HashBytes(const uint8_t* data, size_t size)
{
	// the cartridge systems all hash the whole buffer (rhash/hash.c); the console only picks that rule
	char hash[33] = "";
	if (!data || size == 0 || !rc_hash_generate_from_buffer(hash, RC_CONSOLE_MEGA_DRIVE, data, size))
		return "";
	return hash;
}

bool HashFile(const std::string& path, std::string* hash, std::string* why)
{
	FILE* f = fopen(path.c_str(), "rb");
	if (!f)
	{
		*why = "the file could not be opened";
		return false;
	}
	std::vector<uint8_t> rom;
	uint8_t buf[65536];
	size_t n;
	bool too_big = false;
	while ((n = fread(buf, 1, sizeof(buf), f)) > 0)
	{
		if (rom.size() + n > kMaxRom)
		{
			too_big = true;
			break;
		}
		rom.insert(rom.end(), buf, buf + n);
	}
	const bool error = ferror(f) != 0;
	fclose(f);
	if (too_big || error || rom.empty())
	{
		*why = too_big ? "over 32 MiB" : error ? "the file could not be read" : "the file is empty";
		return false;
	}
	*hash = HashBytes(rom.data(), rom.size());
	if (hash->size() != 32)
	{
		*why = "rcheevos gave no hash";
		return false;
	}
	return true;
}

bool HashDisc(const uint8_t* sector0, size_t size, std::string* hash, std::string* why)
{
	if (!sector0 || size < kDiscHeader || memcmp(sector0, "SEGADISCSYSTEM  ", 16) != 0)
	{
		*why = "not a Sega CD disc (its sector 0 doesn't start with SEGADISCSYSTEM)";
		return false;
	}
	// rc_hash_sega_cd's hash is the plain MD5 of these 512 bytes (rhash/hash_disc.c): rcheevos's buffer hash computes it
	*hash = HashBytes(sector0, kDiscHeader);
	if (hash->size() != 32)
	{
		*why = "rcheevos gave no hash";
		return false;
	}
	return true;
}
} // namespace fe::rahash

// Genesis Plus GX PS5 frontend: the game library -- every ROM under the ROM folders, with its system and official name.
//
// The system comes from the file extension (inside a .zip or a .7z, from the ROM in it). A game is then named the way
// libretro names it:
//   1. its file name, when it is already a No-Intro name ("Super Mario Bros. (World).nes");
//   2. otherwise the CRC32 of the ROM (the whole file, then without a 512-byte copier header), looked up in the
//      table built into the app (data/nointro.tsv: No-Intro for the cartridge systems, Redump names for Sega CD;
//      tools/make_gamedb.py makes it);
//   3. otherwise the file name, loosely: "super mario world.smc" -> the best entry with that title (USA first,
//      then World, Europe, Japan).
// A ROM none of that names (a fan translation, a hack) keeps its file name as the title. For the cover and border
// lookup it also carries what its CRC is called in the extra table (data/extra-crc.tsv) and the title in its own header
// (fe_romheader.h, fe_artmatch.h), as Snes9x PS5 2.7 does (pull request #3 by thatboialex).
// The Master System and the SG-1000 are searched together (and a .sms file may be a Game Gear dump); the table
// that knows the game decides its system, and so where its cover comes from.
//
// SPDX-License-Identifier: MIT
#pragma once

#include <atomic>
#include "fe_romheader.h"

#include <cstdint>
#include <functional>
#include <memory>
#include <string>
#include <vector>

namespace fe
{
enum class System : uint8_t
{
	Md, // Mega Drive / Genesis
	SegaCd, // Mega-CD / Sega CD
	Sms, // Master System / Mark III
	Gg, // Game Gear
	Sg, // SG-1000
	S32x, // 32X (2.5.0: run by PicoDrive, the app's second core)
	Count
};

// The shelf's tabs: systems grouped the way players think of them.
enum class Family : uint8_t
{
	All,
	Md,
	SegaCd,
	Sms, // Master System, SG-1000
	Gg,
	S32x, // 2.5.0 (last: the shelf's tab is kept by number)
	Count
};

struct SystemInfo
{
	const char* id; // "md": the table's and the cover cache's tag
	const char* name; // "Mega Drive"
	const char* thumbs; // the libretro-thumbnails repository
	Family family;
	const char* folder; // "MegaDrive": its folder in roms/ and in covers/
};
const SystemInfo& Info(System s);
const char* FamilyName(Family f); // "All games", "Mega Drive", "Sega CD"...

// Creates roms/<folder>, covers/<folder> and borders/<folder> for every system (MegaDrive, SegaCD, MasterSystem, GameGear, SG1000,
// 32X)
// and moves covers cached by an older build ("md - <name>.png" in covers/) into their system's folder.
void PrepareFolders();

// ".md" -> System::Md; false for anything that isn't a game we list.
bool SystemForExt(const std::string& ext, System* out);

struct GameInfo
{
	std::string path; // full path
	std::string file_base; // file name without extension
	std::string ext; // ".md", ".zip", ".7z"... lower case
	System system = System::Md;
	std::string nointro; // official name, "" until known (or unknown)
	std::string title; // what the shelf shows
	std::string region; // "USA", "Europe"... from the name's tags
	bool on_usb = false;
	bool on_network = false; // on a share (/smb/..., /nfs/...): named without reading the ROM (netfs)
	bool name_by_crc = false; // the name came from the CRC (not the file name)
	bool crc_pending = false; // on a share, named from its file name only so far: NetNaming reads its CRC
	uint32_t crc = 0; // the ROM's CRC32 (without a copier header) when the scan took it; 0 if not
	std::string crc_name; // the name the ROM's CRC has in the extra table (a translation, a hack), "" if none
	std::string header_title; // the ROM header's title, only for a ROM no name identified; "" otherwise
	bool header_japan = false; // that header says Japan only
	bool header_mars = false; // 2.5.0: that header is a 32X game's (fe_romheader.h): a .bin/.md 32X ROM no name identified
};

// The table built into the app.
namespace gamedb
{
size_t Count();
// "" when unknown. *found_in: the system whose table knew it (one of `s`'s family).
std::string ByCrc(System s, uint32_t crc, System* found_in);
// Exact No-Intro name ("Sonic The Hedgehog (USA, Europe)") -> itself, or "".
std::string Exact(System s, const std::string& name, System* found_in);
// Loose: title without tags, any case ("sonic the hedgehog") -> best regional entry, or "".
std::string Loose(System s, const std::string& file_base, System* found_in);
// "Sonic The Hedgehog (USA, Europe)" -> "Sonic The Hedgehog"; "Ooze, The (...)" -> "The Ooze"
std::string Title(const std::string& nointro);
std::string Region(const std::string& nointro);
// The name of a dump No-Intro does not list (data/extra-crc.tsv: fan translations, hacks, homebrew, other dump sets),
// in s's family, or "". Not a No-Intro name: only the cover and border lookup reads it.
std::string ByExtraCrc(System s, uint32_t crc);
// Where an online database has the cover of a game libretro-thumbnails lacks (data/db-art.tsv, fe_dbart.h): addresses,
// tab-separated, found by the ROM's CRC or by the words of its name; "" when no row of its system fits.
std::string DatabaseCoverUrls(const GameInfo& game);
} // namespace gamedb

// The GameInfo of a ROM that is being loaded, named exactly as ScanGames names it (the border picks its picture by it).
// system: the one the loader already knows (a zip's, from the ROM inside), so a zip is not opened again; null: from the
// path (a zip's directory is read).
GameInfo DescribeGame(const std::string& path, const System* system = nullptr);

// The internal header of a Mega Drive ROM or a Sega CD disc (a .zip or .7z is read through, a .cue's first track); false if
// there is none to find (the other systems' headers have no title).
bool ReadRomHeader(const std::string& path, System system, romheader::Info* info);

// The ROM's CRC32s: of the whole file, and without its header (= whole when it has none). For a .zip, of the ROM
// inside (a .7z too); *inner_ext gets that ROM's extension. False if it can't be read (a disc image: named by file name).
// cancel (when given): stops the read when it turns true (false is returned).
bool RomCrc32(const std::string& path, uint32_t* whole, uint32_t* body, std::string* inner_ext = nullptr,
	const std::atomic<bool>* cancel = nullptr);

// RomCrc32 through the CRC cache the scan keeps (crc-cache.txt): the ROM is read only when the cache has no CRC for
// the file as it is now (and never when read is false: a ROM on a share). For the cheats' lookup at a game's start.
bool CachedRomCrc32(const std::string& path, uint32_t* whole, uint32_t* body, bool read);

// The folders to look for games in: OrbisRomRoots() plus the network shares that are connected (in memory, no I/O).
std::vector<std::string> RomRoots();

// Names the games on shares by their ROM's CRC, in the background (Snes9x PS5's design, by thatboialex). A scan does
// not read network ROMs (it would make a big library crawl); this does, one at a time, only for the games with
// crc_pending (a zip or 7z: its directory, which also gives its system), and remembers each CRC in crc-cache.txt, so the
// next ScanGames names them. Add() starts or extends the pass; it stops by itself when a game starts
// (netfs_realtime) and when Stop() or the destructor is called (leaving the shelf).
class NetNaming
{
public:
	NetNaming();
	~NetNaming();
	void Add(const std::vector<GameInfo>& games);
	void Stop();
	int Resolved() const; // ROMs read so far (named or not)
	bool Busy() const;

private:
	struct Impl;
	std::unique_ptr<Impl> m_i;
};

// ".zip" and ".7z" (2.2): archives that hold a cartridge ROM (any case; ext as ExtOf gives it, with its dot).
bool IsArchiveExt(const std::string& ext);

// Why a ROM could not be taken out of an archive (the loader's message says it).
enum class ArchiveError
{
	None,
	NoGame, // no ROM inside that Genesis Plus GX PS5 knows (or a zip that can't be read)
	Disc, // a .7z that holds a disc image (.cue, .chd, .iso): Sega CD games are not read from inside a .7z
	Damaged, // a .7z that is broken or cut short, or not a 7z at all
	Unsupported, // a .7z packed with a method the decoder lacks (BZip2, Deflate...)
	Encrypted, // a password-protected .7z
	TooBig, // the ROM is over kMaxArchiveRom, or the .7z needs more memory than allowed
	BlockTooBig, // the .7z's solid block holding the ROM is over kMax7zBlock
	ReadError, // the file could not be read (a share that dropped)
};
// The largest ROM taken out of an archive (the core takes 10 MiB at most), and the largest solid block of a .7z that
// is decoded to get it (a solid block is decoded whole, in memory).
constexpr uint64_t kMaxArchiveRom = 16ull << 20;
constexpr uint64_t kMax7zBlock = 64ull << 20;

// The system of a .zip or .7z: the extension of the first ROM inside (archive order). False if none; a .7z that holds a
// disc image has none.
bool ArchiveSystem(const std::string& path, System* out);
// The first ROM inside a .zip or .7z (its name in the archive) and its bytes. False if none can be read; *why says why.
// cancel (when given): a .7z's read stops when it turns true.
bool ReadFromArchive(const std::string& path, std::string* inner, std::vector<uint8_t>* data, ArchiveError* why = nullptr,
	const std::atomic<bool>* cancel = nullptr);

// Every ROM under the ROM folders (sub-folders included, 4 levels), sorted by title. Names that need a
// CRC are resolved here too, with a cache (/data/genplus/covers/crc-cache.txt) so each ROM is read once.
// progress (when given) is told how far the scan is: stage 0 while the folders are listed (done = games found
// so far, total = 0), stage 1 while each game is identified (done of total). It is called often: it decides itself
// how often to draw.
using ScanProgress = std::function<void(int stage, size_t done, size_t total)>;
std::vector<GameInfo> ScanGames(const ScanProgress& progress = nullptr);
} // namespace fe

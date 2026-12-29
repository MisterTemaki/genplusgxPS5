// Genesis Plus GX PS5 frontend: the Genesis Plus GX core behind a small API.
//
// The core is driven through its libretro interface (libretro/libretro.c, the most complete of its ports): the
// frontend is the libretro "frontend" -- it answers the core's environment calls (folders, options, log), gets
// each frame (RGB565) and its sound (44.1 kHz) through callbacks, and reports the pads. One retro_run() is one
// frame, called from the frontend's thread, as Snes9x PS5 runs Snes9x.
//
// SPDX-License-Identifier: MIT
#pragma once

#include "fe_netplay.h"

#include <cstddef>
#include <cstdint>
#include <string>

struct retro_memory_map;

namespace core
{
struct Api;
}

namespace emu
{
// The choices the settings menu offers.
struct Choice
{
	const char* name;
	const char* value; // the core option's value ("" where the frontend handles it)
};
extern const Choice kAspects[]; // the core's TV aspect, square pixels, 4:3, 16:9
extern const int kAspectCount;
extern const Choice kNtscFilters[]; // genesis_plus_gx_blargg_ntsc_filter
extern const int kNtscFilterCount;
extern const Choice kBorders[]; // genesis_plus_gx_overscan
extern const int kBorderCount;
extern const Choice kFmChips[]; // genesis_plus_gx_ym2612
extern const int kFmChipCount;
extern const Choice kRegions[]; // genesis_plus_gx_region_detect
extern const int kRegionCount;
extern const Choice kAddOns[]; // genesis_plus_gx_add_on: auto, MegaSD (MD+), Sega CD (MSU-MD), none
extern const int kAddOnCount;
extern const Choice kPadTypes[]; // Mega Drive / Sega CD pad: auto (the game's header), 3 buttons, 6 buttons
extern const int kPadTypeCount;
extern const Choice kMultitaps[]; // off, EA 4-Way Play, Sega Team Player
extern const int kMultitapCount;

// The buttons of the console's pad the player can move, and the PS5 buttons they can go to.
struct PadButton
{
	const char* name; // "Square"
	unsigned bit; // SCE_PAD_BUTTON_*; 0 = not assigned
};
extern const PadButton kPs5Buttons[]; // Cross, Circle, Square, Triangle, L1, R1, OPTIONS, touchpad, (none)
extern const int kPs5ButtonCount;
struct ConsoleButton
{
	const char* name; // "A", "B (Master System 1)"...
	const char* key; // its key in genplus-ps5.ini: "btn_a"
	unsigned retro_id; // the RetroPad button Genesis Plus GX reads for it
	int default_ps5; // index in kPs5Buttons
};
constexpr int kConsoleButtonCount = 8; // A, B, C, X, Y, Z, Start, Mode
extern const ConsoleButton kConsoleButtons[kConsoleButtonCount];

bool InitCore();
void DeinitCore();

// Starts the game. On failure, *error says why (a missing Sega CD BIOS names the files and where they go).
bool LoadGame(const std::string& path, std::string* error);
void CloseGame(); // writes the battery save and ends the game
bool GameLoaded();
std::string GameName(); // the file name without its extension
std::string SystemName(); // "Mega Drive", "Sega CD"... of the running game
// 2.5.0: the running game is a Sega CD one, and the core it runs on (fe_core.h; Genesis Plus GX when no game runs)
bool GameIsSegaCd();
const core::Api& Core();

// Settings from fe::Config() -> the core's options and the frontend's picture/sound settings.
void ApplySettings();

enum class FrameResult
{
	Continue,
	OpenMenu, // L3 + R3 pressed together
	Stopped, // no game
};
// One frame: the pads and hot keys, retro_run(), the picture (and the messages) on the screen, the sound to
// the audio ring, paced by the display (60 Hz games) or by the sound (50 Hz games). Hot keys: L2 + Up / Down =
// save / load the state slot, L2 + Left / Right = change the slot, R2 held = fast forward, L2 + R2 held =
// rewind.
FrameResult RunFrame();

void Pause(); // nothing runs between frames; kept for the menus' symmetry
void Resume();

bool SaveState(int slot); // 1..10, /data/genplus/states/<game>.state<slot>
bool LoadState(int slot);
bool StateExists(int slot);
// The state the slot held before its last save (<state>.prev), kept when a state is written over another.
bool LoadPreviousState(int slot);
bool PreviousStateExists(int slot);
void Reset();
void PowerCycle(); // the game loaded again, as switching the console off and on
void Osd(const std::string& text); // a message over the game for a few seconds
void OsdShown(const std::string& text); // 2.4.0: the same for a message already in the interface's language

// Redraws the last frame into the surface (the pause menu draws over it).
void RedrawLastFrame();

// 2.3.0: netplay (fe_netplay.h): host a session or join one (the pause menu's Netplay screen), up to four players on up
// to four consoles. During a session the cheats, fast forward and rewind are off, only the host loads states or resets,
// and the host's pad type and 4-player adapter apply on every console.
bool NetplayHost(uint16_t port, int players);
bool NetplayJoin(const std::string& address, uint16_t port, int players);
void NetplayStop();
bool NetplayActive();
bool NetplayIsHost();
// 2.6.0: the most frames the running game runs ahead (Settings' Run-ahead): fe::Settings::kRunAheadMax but for a game it
// was lowered for (too heavy, AheadGuard) or whose state can't be kept (0); kRunAheadMax with no game
int RunAheadLimit();
const netplay::Status& NetplayStatus();
std::string NetplayError();   // why the last session stopped or couldn't start, translated ("" if nothing to say)
std::string NetplayRefusal(); // why a session can't start now (English, for fe::T), "" when it can
void NetplayPoll();           // the menus, every frame: the other consoles keep being answered
std::string NetplayLocalAddress(); // this console's IPv4 address on its network ("" when unknown)

// 2.4.0: RetroAchievements (fe_ra.h)
// Hardcore mode started or stopped applying (fe_ra.h calls it): the cheats, rewind and the region follow it.
void HardcoreChanged();
// Why hardcore mode can't be turned on now (English, for fe::T), "" when it can: a netplay session, or a running game whose
// region is forced to Europe (PAL), which RetroAchievements forbids in hardcore.
std::string HardcoreRefusal();
// The running game's region setting is Europe (PAL) but the core runs it as Auto: the game started with hardcore mode
// on (or it was turned on in it), and RetroAchievements forbids that region in hardcore.
bool RegionPalRefused();
// The memory map the core gave for the running game (RETRO_ENVIRONMENT_SET_MEMORY_MAPS: the Sega CD's), null when none.
const retro_memory_map* MemoryMap();
// The core's memory of a kind (RETRO_MEMORY_SYSTEM_RAM, RETRO_MEMORY_SAVE_RAM: the battery RAM's full size, not only up to
// its last byte written), for RetroAchievements; null and 0 when the game has none.
void CoreMemory(unsigned id, uint8_t** data, size_t* size);
// The pause was refused (hardcore mode: too soon): the game goes on, and L3 + R3 must be let go before it opens again.
void PauseRefused();
} // namespace emu

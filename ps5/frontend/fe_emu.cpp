// Genesis Plus GX PS5 frontend: the core and its libretro callbacks (fe_emu.h).
//
// Frame pacing, as in Snes9x PS5:
//   - 60 Hz games (NTSC, 59.92 Hz): Present waits for the flip, so the console's vsync paces the emulation, and
//     the resampler (44.1 -> 48 kHz) stretches the sound by up to 0.5% to keep about 60 ms queued.
//   - 50 Hz games (PAL): the audio clock paces instead (wait while more than 60 ms is queued); the flips don't
//     wait (each frame still waits, before writing, for the buffer it last flipped).
//   - In any case, if more than 120 ms is queued (vsync not blocking for some reason), wait on audio.
//   - Fast forward (hold R2): several frames per flip, no sound.
//
// SPDX-License-Identifier: MIT

#include "fe_emu.h"

#include "fe_bram.h"
#include "fe_cheats.h"
#include "fe_core.h"
#include "fe_border.h"
#include "ProsperoNotify.h"
#include "fe_games.h"
#include "fe_i18n.h"
#include "fe_netid.h"
#include "fe_netplay.h"
#include "fe_ra.h"
#include "fe_settings.h"
#include "fe_text.h"

#include "OrbisPaths.h"
#include "ProsperoAudio.h"
#include "ProsperoCrash.h"
#include "ProsperoCrt.h"
#include "ProsperoInput.h"
#include "ProsperoSce.h"
#include "ProsperoVideo.h"

#include "libretro.h"
#include "netfs.h"

#include <arpa/inet.h>
#include <netinet/in.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <unistd.h>

#include <algorithm>
#include <cctype>
#include <cerrno>
#include <cmath>
#include <cstdarg>
#include <cstdio>
#include <cstring>
#include <ctime>
#include <deque>
#include <map>
#include <vector>

#include <zlib.h>

namespace emu
{
const Choice kAspects[] = {
	{"TV (the core's)", ""},
	{"Square pixels", ""},
	{"4:3", ""},
	{"16:9", ""},
};
const int kAspectCount = int(sizeof(kAspects) / sizeof(kAspects[0]));

const Choice kNtscFilters[] = {
	{"Off", "disabled"},
	{"Composite", "composite"},
	{"S-Video", "svideo"},
	{"RGB", "rgb"},
	{"Monochrome", "monochrome"},
};
const int kNtscFilterCount = int(sizeof(kNtscFilters) / sizeof(kNtscFilters[0]));

const Choice kBorders[] = {
	{"Off", "disabled"},
	{"Top and bottom", "top/bottom"},
	{"Left and right", "left/right"},
	{"All", "full"},
};
const int kBorderCount = int(sizeof(kBorders) / sizeof(kBorders[0]));

const Choice kFmChips[] = {
	{"MAME YM2612", "mame (ym2612)"},
	{"MAME YM3438", "mame (asic ym3438)"},
	{"Nuked YM2612 (accurate)", "nuked (ym2612)"},
	{"Nuked YM3438 (accurate)", "nuked (ym3438)"},
};
const int kFmChipCount = int(sizeof(kFmChips) / sizeof(kFmChips[0]));

const Choice kRegions[] = {
	{"Auto", "auto"},
	{"USA (NTSC)", "ntsc-u"},
	{"Europe (PAL)", "pal"},
	{"Japan (NTSC)", "ntsc-j"},
};
const int kRegionCount = int(sizeof(kRegions) / sizeof(kRegions[0]));

const Choice kAddOns[] = {
	{"Auto", "auto"},
	{"MegaSD (MD+)", "megasd"},
	{"Sega CD (MSU-MD)", "sega/mega cd"},
	{"None", "none"},
};
const int kAddOnCount = int(sizeof(kAddOns) / sizeof(kAddOns[0]));

const Choice kPadTypes[] = {
	{"Auto (the game's)", ""},
	{"3 buttons", ""},
	{"6 buttons", ""},
};
const int kPadTypeCount = int(sizeof(kPadTypes) / sizeof(kPadTypes[0]));

const Choice kMultitaps[] = {
	{"Off", ""},
	{"4 Way Play (EA)", ""},
	{"Team Player (Sega)", ""},
};
const int kMultitapCount = int(sizeof(kMultitaps) / sizeof(kMultitaps[0]));

const PadButton kPs5Buttons[] = {
	{"Cross", SCE_PAD_BUTTON_CROSS},
	{"Circle", SCE_PAD_BUTTON_CIRCLE},
	{"Square", SCE_PAD_BUTTON_SQUARE},
	{"Triangle", SCE_PAD_BUTTON_TRIANGLE},
	{"L1", SCE_PAD_BUTTON_L1},
	{"R1", SCE_PAD_BUTTON_R1},
	{"OPTIONS", SCE_PAD_BUTTON_OPTIONS},
	{"Touchpad", SCE_PAD_BUTTON_TOUCH_PAD},
	{"None", 0},
};
const int kPs5ButtonCount = int(sizeof(kPs5Buttons) / sizeof(kPs5Buttons[0]));

// Genesis Plus GX's RetroPad layout (libretro.c): B/A/Y = Mega Drive B/C/A, L/X/R = X/Y/Z, Select = Mode;
// Master System 1/2 = B/A, Start = Pause.
const ConsoleButton kConsoleButtons[kConsoleButtonCount] = {
	{"A", "btn_a", RETRO_DEVICE_ID_JOYPAD_Y, 2},
	{"B  (Master System 1)", "btn_b", RETRO_DEVICE_ID_JOYPAD_B, 0},
	{"C  (Master System 2)", "btn_c", RETRO_DEVICE_ID_JOYPAD_A, 1},
	{"X", "btn_x", RETRO_DEVICE_ID_JOYPAD_L, 4},
	{"Y", "btn_y", RETRO_DEVICE_ID_JOYPAD_X, 3},
	{"Z", "btn_z", RETRO_DEVICE_ID_JOYPAD_R, 5},
	{"Start  (Pause)", "btn_start", RETRO_DEVICE_ID_JOYPAD_START, 6},
	{"Mode", "btn_mode", RETRO_DEVICE_ID_JOYPAD_SELECT, 7},
};
void Osd(const std::string& text);
void ApplyControllers();
} // namespace emu

namespace
{
using fe::T;

// printf into a std::string (the translated formats)
std::string Fmt(const char* fmt, ...) __attribute__((format(printf, 1, 2)));
std::string Fmt(const char* fmt, ...)
{
	char buf[1024];
	va_list ap;
	va_start(ap, fmt);
	vsnprintf(buf, sizeof(buf), fmt, ap);
	va_end(ap);
	return buf;
}
constexpr int kTargetQueued = ps5audio::kRate * 60 / 1000; // 60 ms of sound
constexpr int kRewindEvery = 3; // frames between rewind snapshots
constexpr size_t kRewindBytes = 192u * 1024 * 1024;

double Now()
{
	timespec ts = {};
	clock_gettime(CLOCK_MONOTONIC, &ts);
	return ts.tv_sec + ts.tv_nsec / 1e9;
}

std::string Lower(std::string s)
{
	for (char& c : s)
		c = char(tolower(uint8_t(c)));
	return s;
}

std::string ExtOf(const std::string& p)
{
	const size_t dot = p.find_last_of('.');
	const size_t slash = p.find_last_of('/');
	if (dot == std::string::npos || (slash != std::string::npos && dot < slash))
		return "";
	return Lower(p.substr(dot));
}

bool FileExists(const std::string& p)
{
	struct stat st = {};
	return stat(p.c_str(), &st) == 0 && S_ISREG(st.st_mode);
}

bool ReadFile(const std::string& path, std::vector<uint8_t>& out)
{
	FILE* f = fopen(path.c_str(), "rb");
	if (!f)
		return false;
	out.clear();
	uint8_t buf[65536];
	size_t n;
	while ((n = fread(buf, 1, sizeof(buf), f)) > 0)
		out.insert(out.end(), buf, buf + n);
	fclose(f);
	return true;
}

// data -> path.part, flushed to the disk (fsync) and closed without error, read back and compared, then renamed
// over path: the old file or the whole new one, never a cut or wrong one (a full disk or an I/O error shows up at
// fflush / fsync / fclose; a write the storage got wrong, in the comparison).
bool WriteFileAtomic(const std::string& path, const void* data, size_t size)
{
	const std::string tmp = path + ".part";
	FILE* f = fopen(tmp.c_str(), "wb");
	if (!f)
		return false;
	bool ok = fwrite(data, 1, size, f) == size;
	ok = fflush(f) == 0 && ok;
	ok = fsync(fileno(f)) == 0 && ok;
	ok = fclose(f) == 0 && ok;
	if (ok)
	{
		std::vector<uint8_t> back;
		ok = ReadFile(tmp, back) && back.size() == size && (size == 0 || memcmp(back.data(), data, size) == 0);
		if (!ok)
			OrbisLog("[emu] %s: what was written doesn't read back the same: not used", tmp.c_str());
	}
	if (!ok || rename(tmp.c_str(), path.c_str()) != 0)
	{
		remove(tmp.c_str());
		return false;
	}
	return true;
}

uint64_t Fnv(const uint8_t* p, size_t n)
{
	uint64_t h = 1469598103934665603ull;
	for (size_t i = 0; i < n; i++)
		h = (h ^ p[i]) * 1099511628211ull;
	return h;
}

struct State
{
	bool inited = false;
	bool loaded = false;
	std::string path, name, dir, ext; // the game; ext without the dot
	fe::System system = fe::System::Md;
	std::vector<uint8_t> rom; // a ROM read from a .zip or .7z
	retro_game_info_ext info_ext = {};
	std::string sys_dir, save_dir;

	// the core's options, as libretro variables
	std::map<std::string, std::string> opts;
	bool opts_changed = false;
	std::map<std::string, std::string> opts_core; // 2.3.0: the options as the core read them last (at load, at an update)

	// video
	unsigned pixel_format = RETRO_PIXEL_FORMAT_0RGB1555;
	std::vector<uint32_t> frame;
	int fw = 0, fh = 0;
	int av_w = 0, av_h = 0; // the core's picture size when the game was loaded (before the first frame gives fw, fh)
	bool new_frame = false;
	double fps = 60.0, core_aspect = 4.0 / 3.0;
	double sample_rate = 44100.0;

	// sound: the core's samples of this frame, and the resampler's state
	std::vector<int16_t> in;
	bool mute = false; // fast forward, rewind: drop the sound
	double frac = 0;
	int16_t hist[3][2] = {}; // the three frames before this call's first one (the cubic filter reads 4)
	// the rate control and the ring, measured between two log lines
	double adj_sum = 0, adj_min = 2, adj_max = 0;
	uint64_t adj_n = 0;
	int queued_min = 1 << 30, queued_max = 0;
	std::vector<int16_t> out;
	std::vector<int16_t> silence; // the zeros that refill a dry ring
	int pads_applied = -1; // the pad type / adapter last given to the core

	// pads
	ps5input::PadState pads[ps5input::kMaxPads];
	uint32_t prev_p1 = 0;
	bool wait_release = true;

	// fast forward, rewind
	bool turbo = false, rewinding = false;
	std::deque<std::vector<uint8_t>> rewind;
	size_t rewind_bytes = 0;
	int rewind_tick = 0;

	// saves
	uint64_t sram_hash = 0;
	size_t sram_size = 0; // the battery RAM's full size, taken before the core runs (then it reports a trimmed size)
	double next_sram_check = 0;

	// messages and the FPS counter
	std::string osd;
	double osd_until = 0;
	bool overlay_was_drawn = false;
	int fps_frames = 0;
	double fps_since = 0, fps_shown = 0;
	uint64_t frames = 0;
	double next_stats = 0;
	int stats_reports = 0;
	// the shader's cost, measured every 2 s; a warning once per game when it can't keep up
	double next_shader_check = 0;
	double shader_ms_sum = 0;
	int shader_ms_n = 0;
	bool shader_warned = false;
	// 2.2.2: the GPU shader that could not be built (the plain picture is shown, so its time isn't the shader's), until
	// another one is picked
	int shader_failed = -1, shader_seen = -1;
	// saves: the backup copy of the battery save is made once per game, before its first write
	bool sram_backed_up = false;
	bool sram_backup_warned = false;
	double last_shader_ms = 0;
	bool bram_backup_warned = false;
	// 2.4.0: RetroAchievements: the memory map the core gave for the game (its descriptors copied: they point into the
	// core's own arrays), and whether Europe (PAL) is kept from the core for this game (hardcore: RegionPalRefused)
	std::vector<retro_memory_descriptor> mmap_desc;
	retro_memory_map mmap = {};
	bool no_pal = false;
	bool rewound = false; // a rewind went back at least one snapshot (RewindSettle: RetroAchievements starts over)
	// 2.5.0 (genplusgxPS5#5): the core the game runs on (fe_core.h): Genesis Plus GX, or PicoDrive for a 32X game;
	// PicoDrive is started at the first 32X game
	const core::Api* core = &core::Genplus();
	bool pd_inited = false;
	// 2.6.0: run-ahead (RunAhead): the picture of a frame run before the one shown is not kept; the state the real frame
	// left, where the next frame starts again; PicoDrive's state size, taken once a game (its retro_serialize_size counts
	// a whole state); a game whose state can't be kept runs without it
	bool hide_picture = false;
	bool ahead_running = false; // 2.6.0: the frames run ahead (RunAhead)
	std::vector<uint8_t> ahead;
	std::vector<uint8_t> ahead_sound; // the core's sound path (core::Api's sound_state_save)
	size_t pd_state_size = 0;
	bool ahead_failed = false;
	int ahead_logged = -1;
	// the frames run ahead this frame; the most this game gets (lowered when they don't fit in a frame's time: AheadGuard)
	// and the time measured toward that
	int ahead_now = 0;
	int ahead_cap = fe::Settings::kRunAheadMax;
	double guard_busy = 0, guard_ahead_ms = 0, guard_tot_busy = 0, guard_tot_ahead_ms = 0;
	int guard_frames = 0, guard_over = 0, guard_ahead = 0;
	double ahead_ms_now = 0; // the frames ahead's time this frame
};
State g;

const core::Api& C()
{
	return *g.core;
}

// the game runs on Genesis Plus GX: what the frontend reads of its insides (the Sega CD's backup RAM, its CD activity,
// netplay's identity and hidden state) is the game's
bool Gx()
{
	return g.core->id == core::Id::Genplus;
}

// ---- 2.3.0: netplay (fe_netplay.h) ---------------------------------------------------------------------------------
struct NetState
{
	bool armed = false;  // a session: hosting or joined
	bool host = false;
	bool replay = false; // a frame being run again: no picture, no sound (Video, the mute flag)
	netplay::Pads pads = {}; // the frame's pads, every player's (InputState)
	int local = 1;       // this console's players
	// a console that joined: its game as it was before the session (its battery RAM included), put back after
	std::vector<uint8_t> offline;
	bool restore_failed = false; // ... and that failed: no battery save is written until the game is opened again
	int pad_type = -1, multitap = -1; // the host's pad type and adapter, for the session (ApplyControllers)
	bool told_tap = false;            // "players 3 and 4 need the adapter": said once a session
	std::string error, error_arg;     // why the last session stopped or couldn't start (English, as fe_netplay.h says)
	uint32_t event = 0;               // the session's last event shown
	netplay::Phase phase = netplay::Phase::Off;
	double wait_since = 0;  // nothing has run since (the last picture is shown again)
	bool wait_logged = false;
	uint64_t waits = 0;     // frames shown again (a pad late, someone paused, the state on its way)
};
NetState g_net;

// ---- libretro callbacks -------------------------------------------------------------------------------------
void CoreLog(enum retro_log_level level, const char* fmt, ...)
{
	char buf[1024];
	va_list ap;
	va_start(ap, fmt);
	vsnprintf(buf, sizeof(buf), fmt, ap);
	va_end(ap);
	size_t n = strlen(buf);
	while (n > 0 && (buf[n - 1] == '\n' || buf[n - 1] == '\r'))
		buf[--n] = 0;
	static const char* const kLevel[] = {"debug", "info", "warn", "error"};
	if (level == RETRO_LOG_DEBUG)
		return;
	OrbisLog("[core] %s%s%s", level == RETRO_LOG_INFO ? "" : kLevel[level < 4 ? level : 3],
		level == RETRO_LOG_INFO ? "" : ": ", buf);
}

bool Environment(unsigned cmd, void* data)
{
	switch (cmd)
	{
		case RETRO_ENVIRONMENT_GET_SYSTEM_DIRECTORY:
			*static_cast<const char**>(data) = g.sys_dir.c_str();
			return true;
		case RETRO_ENVIRONMENT_GET_SAVE_DIRECTORY:
			*static_cast<const char**>(data) = g.save_dir.c_str();
			return true;
		case RETRO_ENVIRONMENT_SET_PIXEL_FORMAT:
		{
			const unsigned f = *static_cast<const unsigned*>(data);
			if (f != RETRO_PIXEL_FORMAT_RGB565 && f != RETRO_PIXEL_FORMAT_0RGB1555 && f != RETRO_PIXEL_FORMAT_XRGB8888)
				return false;
			g.pixel_format = f;
			return true;
		}
		case RETRO_ENVIRONMENT_GET_LOG_INTERFACE:
			static_cast<retro_log_callback*>(data)->log = CoreLog;
			return true;
		case RETRO_ENVIRONMENT_GET_VARIABLE:
		{
			retro_variable* v = static_cast<retro_variable*>(data);
			auto it = v->key ? g.opts.find(v->key) : g.opts.end();
			if (it == g.opts.end())
			{
				v->value = nullptr;
				return false;
			}
			v->value = it->second.c_str();
			return true;
		}
		case RETRO_ENVIRONMENT_GET_VARIABLE_UPDATE:
			if (g.opts_changed)
				g.opts_core = g.opts; // the core reads them all now (check_variables)
			*static_cast<bool*>(data) = g.opts_changed;
			g.opts_changed = false;
			return true;
		case RETRO_ENVIRONMENT_GET_CORE_OPTIONS_VERSION:
			*static_cast<unsigned*>(data) = 0; // the core then uses SET_VARIABLES (accepted below)
			return true;
		case RETRO_ENVIRONMENT_GET_CAN_DUPE:
			*static_cast<bool*>(data) = true;
			return true;
		case RETRO_ENVIRONMENT_GET_INPUT_BITMASKS:
			return true;
		case RETRO_ENVIRONMENT_GET_GAME_INFO_EXT:
			if (!g.loaded && g.path.empty())
				return false;
			*static_cast<const retro_game_info_ext**>(data) = &g.info_ext;
			return true;
		case RETRO_ENVIRONMENT_SET_GEOMETRY:
		{
			const retro_game_geometry* geo = static_cast<const retro_game_geometry*>(data);
			if (geo->aspect_ratio > 0.1f)
				g.core_aspect = geo->aspect_ratio;
			return true;
		}
		case RETRO_ENVIRONMENT_SET_SYSTEM_AV_INFO:
		{
			const retro_system_av_info* av = static_cast<const retro_system_av_info*>(data);
			if (av->geometry.aspect_ratio > 0.1f)
				g.core_aspect = av->geometry.aspect_ratio;
			if (av->timing.fps > 1)
				g.fps = av->timing.fps;
			if (av->timing.sample_rate > 1000)
				g.sample_rate = av->timing.sample_rate;
			OrbisLog("[emu] av info: %.3f fps, %.0f Hz", g.fps, g.sample_rate);
			return true;
		}
		case RETRO_ENVIRONMENT_SET_MEMORY_MAPS:
		{
			// 2.4.0: kept for RetroAchievements (fe_ra.cpp reads the game's memory through it, as RetroArch does)
			const retro_memory_map* m = static_cast<const retro_memory_map*>(data);
			g.mmap_desc.clear();
			if (m && m->descriptors)
				g.mmap_desc.assign(m->descriptors, m->descriptors + m->num_descriptors);
			g.mmap.descriptors = g.mmap_desc.data();
			g.mmap.num_descriptors = unsigned(g.mmap_desc.size());
			OrbisLog("[emu] memory map: %u descriptor(s)", g.mmap.num_descriptors);
			return true;
		}
		case RETRO_ENVIRONMENT_SET_MESSAGE:
		{
			const retro_message* m = static_cast<const retro_message*>(data);
			if (m && m->msg)
				emu::Osd(m->msg);
			return true;
		}
		// accepted and ignored
		case RETRO_ENVIRONMENT_SET_VARIABLES:
		case RETRO_ENVIRONMENT_SET_INPUT_DESCRIPTORS:
		case RETRO_ENVIRONMENT_SET_CONTROLLER_INFO:
		case RETRO_ENVIRONMENT_SET_PERFORMANCE_LEVEL:
		case RETRO_ENVIRONMENT_SET_SERIALIZATION_QUIRKS:
		case RETRO_ENVIRONMENT_SET_SUBSYSTEM_INFO:
		case RETRO_ENVIRONMENT_SET_CONTENT_INFO_OVERRIDE:
		case RETRO_ENVIRONMENT_SET_SUPPORT_ACHIEVEMENTS:
		case RETRO_ENVIRONMENT_SET_MINIMUM_AUDIO_LATENCY:
		case RETRO_ENVIRONMENT_SET_CORE_OPTIONS_DISPLAY:
			return true;
		default:
			return false;
	}
}

inline uint32_t Expand565(uint16_t c)
{
	const uint32_t r = (c >> 11) & 31, gg = (c >> 5) & 63, b = c & 31;
	return 0xff000000u | (((r << 3) | (r >> 2)) << 16) | (((gg << 2) | (gg >> 4)) << 8) | ((b << 3) | (b >> 2));
}

inline uint32_t Expand555(uint16_t c)
{
	const uint32_t r = (c >> 10) & 31, gg = (c >> 5) & 31, b = c & 31;
	return 0xff000000u | (((r << 3) | (r >> 2)) << 16) | (((gg << 3) | (gg >> 2)) << 8) | ((b << 3) | (b >> 2));
}

void Video(const void* data, unsigned w, unsigned h, size_t pitch)
{
	if (g_net.replay || g.hide_picture)
		return; // 2.3.0: a frame netplay runs again: not shown (the last one shown stays); 2.6.0: nor run-ahead's real frame
	if (!data || w == 0 || h == 0)
		return; // a duplicated frame: keep the last one
	g.fw = int(w);
	g.fh = int(h);
	g.frame.resize(size_t(w) * h);
	const uint8_t* src = static_cast<const uint8_t*>(data);
	for (unsigned y = 0; y < h; y++)
	{
		uint32_t* out = g.frame.data() + size_t(y) * w;
		if (g.pixel_format == RETRO_PIXEL_FORMAT_XRGB8888)
		{
			const uint32_t* in = reinterpret_cast<const uint32_t*>(src + y * pitch);
			for (unsigned x = 0; x < w; x++)
				out[x] = in[x] | 0xff000000u;
		}
		else
		{
			const uint16_t* in = reinterpret_cast<const uint16_t*>(src + y * pitch);
			if (g.pixel_format == RETRO_PIXEL_FORMAT_RGB565)
				for (unsigned x = 0; x < w; x++)
					out[x] = Expand565(in[x]);
			else
				for (unsigned x = 0; x < w; x++)
					out[x] = Expand555(in[x]);
		}
	}
	g.new_frame = true;
}

void AudioSample(int16_t l, int16_t r)
{
	if (g.mute)
		return;
	g.in.push_back(l);
	g.in.push_back(r);
}

size_t AudioBatch(const int16_t* data, size_t frames)
{
	if (!g.mute)
		g.in.insert(g.in.end(), data, data + frames * 2);
	return frames;
}

void InputPoll()
{
	if (g_net.armed)
		return; // 2.3.0: netplay gives every player's pad for the frame (InputState): nothing read here
	if (g.ahead_running)
		return; // 2.6.0: the frames run ahead see the pads the real frame read (as if held on)
	ps5input::Poll();
	for (int p = 0; p < ps5input::kMaxPads; p++)
		g.pads[p] = ps5input::Snapshot(p);
}

// The RetroPad Genesis Plus GX reads, from the player's button layout (Settings, CONTROLS; by position by
// default: Square/Cross/Circle = A/B/C, L1/Triangle/R1 = X/Y/Z, OPTIONS = Start, touchpad = Mode).
uint16_t RetroPadBits(const ps5input::PadState& p, bool dpad_off)
{
	if (!p.connected)
		return 0;
	const fe::Settings& cfg = fe::Config();
	uint16_t bits = 0;
	for (int i = 0; i < emu::kConsoleButtonCount; i++)
	{
		const int b = cfg.buttons[i];
		const unsigned bit = b >= 0 && b < emu::kPs5ButtonCount ? emu::kPs5Buttons[b].bit : 0;
		if (bit && (p.raw_buttons & bit))
			bits |= uint16_t(1u << emu::kConsoleButtons[i].retro_id);
	}
	struct Dir
	{
		unsigned id;
		uint32_t bit;
	};
	static const Dir kDirs[] = {
		{RETRO_DEVICE_ID_JOYPAD_UP, SCE_PAD_BUTTON_UP},
		{RETRO_DEVICE_ID_JOYPAD_DOWN, SCE_PAD_BUTTON_DOWN},
		{RETRO_DEVICE_ID_JOYPAD_LEFT, SCE_PAD_BUTTON_LEFT},
		{RETRO_DEVICE_ID_JOYPAD_RIGHT, SCE_PAD_BUTTON_RIGHT},
	};
	if (!dpad_off)
		for (const Dir& d : kDirs)
			if (p.buttons & d.bit) // the D-pad includes the left stick
				bits |= uint16_t(1u << d.id);
	return bits;
}

int16_t InputState(unsigned port, unsigned device, unsigned index, unsigned id)
{
	if (port >= unsigned(ps5input::kMaxPads) || (device & RETRO_DEVICE_MASK) != RETRO_DEVICE_JOYPAD || index != 0)
		return 0;
	if (g_net.armed)
	{
		// 2.3.0: netplay: player port+1's buttons for this frame, the same on every console
		const uint16_t bits = port < unsigned(netplay::kMaxPlayers) ? g_net.pads[port] : 0;
		if (id == RETRO_DEVICE_ID_JOYPAD_MASK)
			return int16_t(bits);
		return id < 16 ? int16_t((bits >> id) & 1) : 0;
	}
	// L2 is the hot-key modifier for player 1: the D-pad stays with the hot keys while it is held.
	// While the buttons that closed a menu (Cross, Circle) or opened it (L3 + R3) are still held, player 1's pad
	// is not passed on: Resume with Cross must not press B in the game.
	if (port == 0 && g.wait_release)
		return 0;
	const bool l2 = port == 0 && (g.pads[0].raw_buttons & SCE_PAD_BUTTON_L2) != 0;
	const uint16_t bits = RetroPadBits(g.pads[port], l2);
	if (id == RETRO_DEVICE_ID_JOYPAD_MASK)
		return int16_t(bits);
	return id < 16 ? int16_t((bits >> id) & 1) : 0;
}

// ---- sound: the core's 44.1 kHz -> 48 kHz, the rate steered by the ring's fill ---------------------------------
// ---- the performance log (Settings, SYSTEM, Performance log): logs/perf-<system>-<game>.csv, a row a second -----
// What a real game does to the frame budget, for checking Sega CD FMV, CD audio and long sessions on the console:
// the core's time per frame (average and worst), the presentation's (the shader on the CPU, or the hand-over to
// the GPU), the GPU shader's own time, the frames that came late, the sound queued and the underruns, the rate
// control, the CD drive (CD audio playing, data being read) and the PCM chip, and the drift between the sound
// the core made and the frames it ran (it should stay flat over hours: a growing one is sound running ahead of,
// or behind, the picture).
struct Perf
{
	FILE* f = nullptr;
	double start = 0, next = 0, last_frame = 0;
	uint64_t frames = 0, rows = 0;
	double core_sum = 0, core_max = 0, present_sum = 0, frame_max = 0;
	int late = 0, cdda = 0, cdread = 0, pcm = 0;
	uint64_t underruns0 = 0;
	// over the whole session
	double audio_frames = 0, emu_frames = 0;
	double total_core = 0, worst_core = 0;
	uint64_t total_frames = 0, total_late = 0;
	double drift_min = 1e9, drift_max = -1e9;
};
Perf g_perf;

double PerfDrift()
{
	return g.sample_rate > 0 && g.fps > 0 ? (g_perf.audio_frames / g.sample_rate - g_perf.emu_frames / g.fps) * 1000.0 : 0;
}

void PerfStart()
{
	g_perf = Perf();
	if (!fe::Config().perf_log)
		return;
	std::string name = fe::Info(g.system).folder + std::string("-") + g.name;
	for (char& c : name)
		if (c == '/' || c == '\\' || c == ':' || uint8_t(c) < 32)
			c = '_';
	const std::string path = OrbisDir("logs") + "/perf-" + name + ".csv";
	g_perf.f = fopen(path.c_str(), "w");
	if (!g_perf.f)
	{
		OrbisLog("[perf] can't write %s", path.c_str());
		return;
	}
	fprintf(g_perf.f, "# Genesis Plus GX PS5 %s performance log: %s (%s), %.3f fps, renderer %s, shader %s\n",
		GENPLUS_PS5_VERSION, g.name.c_str(), emu::SystemName().c_str(), g.fps, ps5video::GpuActive() ? "GPU" : "CPU",
		ps5video::ShaderName(fe::Config().shader));
	fprintf(g_perf.f, "time_s,frames,fps,core_ms_avg,core_ms_max,present_ms_avg,frame_ms_max,late_frames,shader_ms,"
					  "audio_queued_ms,underruns,rate,cd_audio_pct,cd_read_pct,pcm_pct,av_drift_ms\n");
	fflush(g_perf.f);
	g_perf.start = g_perf.next = g_perf.last_frame = Now();
	g_perf.next += 1.0;
	g_perf.underruns0 = ps5audio::Underruns();
	OrbisLog("[perf] logging to %s", path.c_str());
}

void PerfFrame(double core_ms, double present_ms, double shader_ms)
{
	if (!g_perf.f)
		return;
	const double now = Now();
	const double frame_ms = (now - g_perf.last_frame) * 1000.0;
	g_perf.last_frame = now;
	g_perf.frames++;
	g_perf.core_sum += core_ms;
	g_perf.core_max = std::max(g_perf.core_max, core_ms);
	g_perf.present_sum += present_ms;
	g_perf.frame_max = std::max(g_perf.frame_max, frame_ms);
	if (!g.turbo && !g.rewinding && frame_ms > 1500.0 / std::max(1.0, g.fps))
		g_perf.late++;
	const int cd = Gx() ? fe_cd_activity() : 0;
	g_perf.cdda += (cd & 1) != 0;
	g_perf.pcm += (cd & 2) != 0;
	g_perf.cdread += (cd & 4) != 0;
	g_perf.total_core += core_ms;
	g_perf.worst_core = std::max(g_perf.worst_core, core_ms);
	g_perf.total_frames++;
	if (now < g_perf.next)
		return;
	const double span = now - (g_perf.next - 1.0);
	const double n = double(std::max<uint64_t>(1, g_perf.frames));
	const uint64_t under = ps5audio::Underruns();
	const double drift = PerfDrift();
	g_perf.drift_min = std::min(g_perf.drift_min, drift);
	g_perf.drift_max = std::max(g_perf.drift_max, drift);
	g_perf.total_late += uint64_t(g_perf.late);
	fprintf(g_perf.f, "%.1f,%llu,%.2f,%.3f,%.3f,%.3f,%.2f,%d,%.3f,%.1f,%llu,%.4f,%.0f,%.0f,%.0f,%.2f\n",
		now - g_perf.start, (unsigned long long)g_perf.frames, g_perf.frames / std::max(1e-3, span), g_perf.core_sum / n,
		g_perf.core_max, g_perf.present_sum / n, g_perf.frame_max, g_perf.late, shader_ms,
		ps5audio::Queued() * 1000.0 / ps5audio::kRate, (unsigned long long)(under - g_perf.underruns0),
		g.adj_n ? g.adj_sum / double(g.adj_n) : 1.0, g_perf.cdda * 100.0 / n, g_perf.cdread * 100.0 / n,
		g_perf.pcm * 100.0 / n, drift);
	fflush(g_perf.f);
	g_perf.rows++;
	g_perf.underruns0 = under;
	g_perf.frames = 0;
	g_perf.core_sum = g_perf.core_max = g_perf.present_sum = g_perf.frame_max = 0;
	g_perf.late = g_perf.cdda = g_perf.cdread = g_perf.pcm = 0;
	g_perf.next = now + 1.0;
}

extern "C" void fe_chdcache_take(unsigned long long* hits, unsigned long long* misses);

void PerfStop()
{
	if (!g_perf.f)
		return;
	unsigned long long hits = 0, misses = 0;
	fe_chdcache_take(&hits, &misses);
	if (hits + misses)
		OrbisLog("[perf] CHD: %llu hunk(s) read, %llu decompressed ahead on the worker, %llu on the emulation thread",
			hits + misses, hits, misses);
	const double secs = Now() - g_perf.start;
	OrbisLog("[perf] %.0f s, %llu frames: core %.2f ms a frame on average, %.2f ms at worst; %llu late frames; "
			 "sound/picture drift %.1f to %.1f ms",
		secs, (unsigned long long)g_perf.total_frames,
		g_perf.total_frames ? g_perf.total_core / double(g_perf.total_frames) : 0.0, g_perf.worst_core,
		(unsigned long long)g_perf.total_late, g_perf.rows ? g_perf.drift_min : 0.0, g_perf.rows ? g_perf.drift_max : 0.0);
	fclose(g_perf.f);
	g_perf.f = nullptr;
}

void FlushAudio()
{
	const size_t frames = g.in.size() / 2;
	if (frames == 0)
		return;
#ifndef __PROSPERO__
	// the host tests (2.6.0): GENPLUS_HOST_CORE_AUDIO=<file>: the sound the core made, before the rate control, as raw
	// stereo s16 at the core's rate (the same game and pads give the same bytes, with run-ahead or without)
	static FILE* core_dump = getenv("GENPLUS_HOST_CORE_AUDIO") ? fopen(getenv("GENPLUS_HOST_CORE_AUDIO"), "wb") : nullptr;
	if (core_dump)
	{
		fwrite(g.in.data(), sizeof(int16_t), g.in.size(), core_dump);
		fflush(core_dump);
	}
#endif
	if (!g.turbo && !g.rewinding)
		g_perf.audio_frames += double(frames); // what the core made, for the sound/picture drift
	const fe::Settings& cfg = fe::Config();
	if (!cfg.audio || g.mute || !ps5audio::Available())
	{
		g.in.clear();
		return;
	}
	int queued = ps5audio::Queued();
	if (queued < kTargetQueued / 4)
	{
		// the ring ran (nearly) dry: a game just started, or came back from a menu, or the frame was late. Fill
		// it with silence up to the target at once; the rate control alone (0.5%) would take ~10 s to get there,
		// and play crackling meanwhile.
		g.silence.assign(size_t(kTargetQueued - queued) * 2, 0);
		ps5audio::Push(g.silence.data(), kTargetQueued - queued);
		queued = kTargetQueued;
	}
	double adj = double(kTargetQueued - queued) / kTargetQueued;
	adj = 1.0 + std::max(-1.0, std::min(1.0, adj)) * 0.005;
	const double step = g.sample_rate / (ps5audio::kRate * adj); // input frames per output frame
	g.adj_sum += adj;
	g.adj_n++;
	g.adj_min = std::min(g.adj_min, adj);
	g.adj_max = std::max(g.adj_max, adj);
	g.queued_min = std::min(g.queued_min, queued);
	g.queued_max = std::max(g.queued_max, queued);
	const double vol = cfg.volume / 100.0;
	g.out.clear();
	// 4-point, 3rd-order Hermite interpolation (Catmull-Rom) between the frames around each output frame: flat to
	// well above 10 kHz and with little aliasing, where linear interpolation dulled the treble and an 8-bit
	// fraction added noise. The frames before this call's first one are kept in g.hist.
	auto at = [&](long k, int c) -> float {
		return k < 0 ? float(g.hist[3 + k][c]) : float(g.in[size_t(k) * 2 + c]);
	};
	double pos = g.frac; // the output frame lies between input frames (pos - 2) and (pos - 1): see below
	while (pos < double(frames))
	{
		const long i = long(pos); // between frames i - 2 and i - 1 (both already here), with i, i - 3 around
		const float t = float(pos - double(i));
		for (int c = 0; c < 2; c++)
		{
			const float y0 = at(i - 3, c), y1 = at(i - 2, c), y2 = at(i - 1, c), y3 = at(i, c);
			const float c1 = 0.5f * (y2 - y0);
			const float c2 = y0 - 2.5f * y1 + 2.0f * y2 - 0.5f * y3;
			const float c3 = 0.5f * (y3 - y0) + 1.5f * (y1 - y2);
			const float v = float((((c3 * t + c2) * t + c1) * t + y1) * vol);
			g.out.push_back(int16_t(std::max(-32768.0f, std::min(32767.0f, std::nearbyint(v)))));
		}
		pos += step;
	}
	g.frac = pos - double(frames);
	// the last three frames, for the next call (read before g.hist is written: a short call reads g.hist too)
	int16_t last[3][2];
	for (int k = 0; k < 3; k++)
		for (int c = 0; c < 2; c++)
			last[k][c] = int16_t(at(long(frames) - 3 + k, c));
	memcpy(g.hist, last, sizeof(last));
	g.in.clear();
	ps5audio::Push(g.out.data(), int(g.out.size() / 2));
}

// ---- saves ------------------------------------------------------------------------------------------------
// Saves are kept per system (saves/MegaDrive/<game>.srm, states/MasterSystem/<game>.state3...): No-Intro gives the
// same name to games of different systems ("Sonic The Hedgehog (USA, Europe)" is a Mega Drive and a Master System
// game), and one game must never load the other's battery RAM or state.
std::string SaveDir(const char* kind)
{
	return OrbisDir(kind) + "/" + fe::Info(g.system).folder;
}

std::string SramPath()
{
	return SaveDir("saves") + "/" + g.name + ".srm";
}

// The game's own settings, when it has them: games/<system>/<game>.ini
std::string GameIniPath()
{
	return OrbisDir("games") + "/" + fe::Info(g.system).folder + "/" + g.name + ".ini";
}

std::string StatePath(int slot)
{
	return SaveDir("states") + "/" + g.name + ".state" + std::to_string(slot);
}

// Saves made by 1.0's first builds sit directly in saves/ and states/: the first game of that name to start takes
// them into its system's folder (as before, when that game was the one using them).
void MigrateSaves()
{
	OrbisMkdirs(SaveDir("saves"));
	OrbisMkdirs(SaveDir("states"));
	auto move = [](const std::string& from, const std::string& to) {
		if (FileExists(from) && !FileExists(to))
		{
			const bool ok = rename(from.c_str(), to.c_str()) == 0;
			OrbisLog("[emu] moved %s -> %s (%s)", from.c_str(), to.c_str(), ok ? "ok" : "failed");
		}
	};
	move(OrbisDir("saves") + "/" + g.name + ".srm", SramPath());
	for (int slot = 1; slot <= 10; slot++)
		move(OrbisDir("states") + "/" + g.name + ".state" + std::to_string(slot), StatePath(slot));
}

void LoadSram()
{
	uint8_t* mem = static_cast<uint8_t*>(C().get_memory_data(RETRO_MEMORY_SAVE_RAM));
	// before the first retro_run the core reports the full size (0x10000); once running, only up to the last byte
	// that isn't 0xFF -- 0 for a save the game erased, which would then never be written. Keep the full size.
	const size_t size = C().get_memory_size(RETRO_MEMORY_SAVE_RAM);
	g.sram_size = mem ? size : 0;
	g.sram_hash = mem && size ? Fnv(mem, size) : 0;
	if (!mem || !size)
		return;
	std::vector<uint8_t> data;
	if (ReadFile(SramPath(), data) && !data.empty())
	{
		memcpy(mem, data.data(), std::min(size, data.size()));
		g.sram_hash = Fnv(mem, size);
		OrbisLog("[emu] battery save loaded: %s (%zu bytes)", SramPath().c_str(), data.size());
	}
}

// Before a save file is written for the first time while a game runs, the file as it was when the game started is
// kept beside it as <file>.bak (replacing the last one): a game that wrecks its own save, or a bad write, can be
// undone from there.
bool CopyFile(const std::string& from, const std::string& to)
{
	std::vector<uint8_t> data;
	return ReadFile(from, data) && WriteFileAtomic(to, data.data(), data.size());
}

// *done is set only once the copy is really there (or there was nothing to copy): a failed copy is tried again at
// the next write, and said on the screen once. Returns whether the file may be written over: false while the copy
// of it couldn't be made (the caller then writes beside it, never over it).
bool BackupOnce(const std::string& path, bool* done)
{
	if (*done)
		return true;
	if (!FileExists(path))
	{
		*done = true;
		return true;
	}
	const bool ok = CopyFile(path, path + ".bak");
	OrbisLog("[emu] kept the save as it was: %s.bak (%s)", path.c_str(), ok ? "ok" : "failed");
	if (ok)
		*done = true;
	else if (!g.sram_backup_warned)
	{
		g.sram_backup_warned = true;
		emu::Osd("Could not back up the save: the new one is kept beside it (.srm.new)");
	}
	return ok;
}

// Writes the battery save when it changed (or when `force`).
// 2.3.0: a console that joined a netplay session plays the host's battery RAM: its own save is left alone (and after a
// session whose end couldn't put its game back, until the game is opened again)
bool BatteryLeftAlone()
{
	return (g_net.armed && !g_net.host) || g_net.restore_failed;
}

void SaveSram(bool force)
{
	if (BatteryLeftAlone())
		return;
	uint8_t* mem = static_cast<uint8_t*>(C().get_memory_data(RETRO_MEMORY_SAVE_RAM));
	const size_t size = g.sram_size;
	if (!mem || !size)
		return;
	const uint64_t h = Fnv(mem, size);
	if (h == g.sram_hash && !force)
		return;
	if (h == g.sram_hash && !FileExists(SramPath()))
	{
		// nothing written by the game yet: don't create a file of zeros
		bool blank = true;
		for (size_t i = 0; i < size && blank; i++)
			blank = mem[i] == 0x00 || mem[i] == 0xff;
		if (blank)
			return;
	}
	// over the file only once its backup is there; otherwise beside it, the file left as it was
	const std::string target = BackupOnce(SramPath(), &g.sram_backed_up) ? SramPath() : SramPath() + ".new";
	const bool ok = WriteFileAtomic(target, mem, size);
	if (ok)
		g.sram_hash = h; // a failed write is tried again 3 s later and when the game closes
	OrbisLog("[emu] battery save -> %s (%s)", target.c_str(), ok ? "ok" : "failed");
}

// The Sega CD's backup RAM and RAM cartridge, every 3 s when they changed (the core writes them only on unload).
void SaveBram()
{
	if (!Gx() || BatteryLeftAlone())
		return; // (2.5.0: a PicoDrive game has no Sega CD in Genesis Plus GX)
	const int r = fe_bram_flush();
	if (r)
		OrbisLog("[emu] Sega CD backup RAM -> %s%s%s%s", (r & 1) ? "internal " : "", (r & 2) ? "cartridge " : "",
			(r & 4) ? "(a write failed)" : "(ok)", (r & 8) ? ", beside the file (.new): its backup failed" : "");
	if ((r & 8) && !g.bram_backup_warned)
	{
		g.bram_backup_warned = true;
		emu::Osd("Could not back up the Sega CD saves: the new ones are kept beside them (.brm.new)");
	}
}

// The Sega CD BIOS, checked before loading a disc (Genesis Plus GX picks the one of the disc's region).
std::string MissingCdBios()
{
	static const char* const kNames[] = {"bios_CD_U.bin", "bios_CD_E.bin", "bios_CD_J.bin"};
	for (const char* n : kNames)
		if (FileExists(g.sys_dir + "/" + n))
			return "";
	return "bios_CD_U.bin (USA), bios_CD_E.bin (Europe) or bios_CD_J.bin (Japan)";
}

void ShowOverlays(ps5video::Rect* damage)
{
	const fe::Settings& cfg = fe::Config();
	const double now = Now();
	bool drawn = false;
	// 2.4.0: RetroAchievements' notifications and indicators, inside the picture (the next frame draws over them), above
	// the line of the messages below and under the FPS counter
	{
		const ps5video::Rect pic = ps5video::LastFrameRect();
		const int top = cfg.show_fps ? std::max(pic.y, 80) : pic.y;
		const int bottom = std::min(pic.y + pic.h, ps5video::kHeight - 110);
		if (pic.w > 0 && bottom > top)
			ra::DrawOverlay(ps5video::Rect{pic.x, top, pic.w, bottom - top});
	}
	if (cfg.show_fps)
	{
		char buf[32];
		snprintf(buf, sizeof(buf), "%.1f fps", g.fps_shown);
		const int w = fe::TextWidth(buf, 3);
		ps5video::FillRect(ps5video::kWidth - w - 60, 20, w + 40, 50, ps5video::Rgb(0, 0, 0));
		fe::DrawText(ps5video::kWidth - w - 40, 28, buf, 3, ps5video::Rgb(255, 255, 255));
		drawn = true;
	}
	if (!g.osd.empty() && now < g.osd_until)
	{
		const std::string text = fe::FitText(g.osd, 3, ps5video::kWidth - 160);
		const int w = fe::TextWidth(text.c_str(), 3);
		ps5video::DarkenRect(40, ps5video::kHeight - 100, w + 40, 60);
		fe::DrawText(60, ps5video::kHeight - 90, text.c_str(), 3, ps5video::Rgb(255, 255, 255));
		drawn = true;
	}
	if (drawn || g.overlay_was_drawn)
		*damage = ps5video::Rect{0, 0, ps5video::kWidth, ps5video::kHeight};
	if (!drawn && g.overlay_was_drawn)
		ps5video::InvalidateFrame(); // clear what the overlay left outside the picture
	g.overlay_was_drawn = drawn;
}

// The picture's shape the game has (Settings, Aspect ratio on its first choice): the one Genesis Plus GX gives. For
// PicoDrive (2.5.0) Genesis Plus GX's own formula (libretro.c, calculate_display_aspect_ratio: a TV's sample rate over
// the VDP's dot rate, NTSC or PAL; the same for 256 and 320 pixels), so that a 32X game has a Mega Drive game's shape
// in either region: PicoDrive's own choices are square pixels (PAR) or one shape for both regions (CRT).
double CoreAspect()
{
	if (Gx())
		return g.core_aspect;
	const int h = g.fh > 0 ? g.fh : g.av_h;
	const int lines = h > 300 ? h / 2 : h;
	if (lines <= 0)
		return 4.0 / 3.0;
	const bool pal = g.fps > 0 && g.fps < 55.0;
	const double clock = pal ? 53203424.0 : 53693175.0, sample_rate = pal ? 14750000.0 : 135000000.0 / 11.0;
	return sample_rate / (clock / 8.0) * 320.0 / (2.0 * lines);
}

double FrameAspect()
{
	const fe::Settings& cfg = fe::Config();
	switch (cfg.aspect)
	{
		case 1: return g.fh > 0 ? double(g.fw) / (g.fh > 300 ? g.fh / 2 : g.fh) : 4.0 / 3.0;
		case 2: return 4.0 / 3.0;
		case 3: return 16.0 / 9.0;
		default: return CoreAspect();
	}
}

// The picture the border's window is fitted to (fe_border.h): FrameAspect's ratio and the line grid DrawLast uses, from the
// last frame, or before the first one from the size the core gave at load.
fe::border::Shape BorderShape()
{
	const fe::Settings& cfg = fe::Config();
	fe::border::Shape shape;
	shape.valid = true;
	const int w = g.fw > 0 ? g.fw : g.av_w, h = g.fh > 0 ? g.fh : g.av_h;
	const int lines = h > 300 ? h / 2 : h;
	shape.base_h = lines > 0 ? lines : 224;
	switch (cfg.aspect)
	{
		case 1: shape.aspect = w > 0 && lines > 0 ? double(w) / lines : 4.0 / 3.0; break;
		case 2: shape.aspect = 4.0 / 3.0; break;
		case 3: shape.aspect = 16.0 / 9.0; break;
		default: shape.aspect = CoreAspect(); break;
	}
	shape.scale = ps5video::Scale(cfg.scale);
	return shape;
}

ps5video::Rect DrawLast()
{
	if (g.frame.empty())
		return ps5video::Rect{0, 0, 0, 0};
	const fe::Settings& cfg = fe::Config();
	const int base_h = g.fh > 300 ? g.fh / 2 : g.fh; // interlaced (double field) pictures: the 224-line grid
	return ps5video::DrawFrame(g.frame.data(), g.fw, g.fh, base_h, FrameAspect(), ps5video::Scale(cfg.scale), cfg.smooth,
		cfg.scanlines, cfg.shader);
}

void RewindPush()
{
	const size_t size = C().serialize_size();
	if (size == 0)
		return;
	std::vector<uint8_t> s(size);
	if (!C().serialize(s.data(), size))
		return;
	g.rewind_bytes += size;
	g.rewind.push_back(std::move(s));
	while (g.rewind_bytes > kRewindBytes && !g.rewind.empty())
	{
		g.rewind_bytes -= g.rewind.front().size();
		g.rewind.pop_front();
	}
}

void RewindClear()
{
	g.rewind.clear();
	g.rewind_bytes = 0;
	g.rewind_tick = 0;
}

// 2.4.0: a rewind that went back at least one snapshot is over (let go, the pause menu opened) or ran out (the game runs
// forward again): RetroAchievements starts over from where it left the game, so frames run again make no progress
void RewindSettle()
{
	if (g.rewound)
		ra::OnReset();
	g.rewound = false;
}

// ---- 2.3.0: netplay's hooks into Genesis Plus GX --------------------------------------------------------------------
// A state for netplay: the core's (retro_serialize: its buffer zeroed first, as the core writes only what it has, and
// the rest would differ from console to console), then the battery RAM it leaves out, so every console plays with the
// host's, and what it keeps between frames and leaves out too (fe_netid.h: a console that loads a state to run frames
// again goes on as the others do).
bool NetSave(netplay::State& out)
{
	const size_t core = C().serialize_size(), battery = fe_netid_battery_size(), hidden = fe_netid_hidden_size();
	if (!core || core + battery + hidden > netplay::kMaxState)
		return false;
	out.assign(core + battery + hidden, 0);
	if (!C().serialize(out.data(), core))
		return false;
	fe_netid_battery_save(out.data() + core);
	fe_netid_hidden_save(out.data() + core + battery);
	return true;
}

// Genesis Plus GX loads every state the same way (rollback or not).
bool NetLoad(const netplay::State& in, bool /*rollback*/)
{
	const size_t core = C().serialize_size(), battery = fe_netid_battery_size(), hidden = fe_netid_hidden_size();
	if (!core || in.size() != core + battery + hidden)
		return false;
	if (!C().unserialize(in.data(), core))
		return false;
	fe_netid_battery_load(in.data() + core);
	fe_netid_hidden_load(in.data() + core + battery);
	return true;
}

// ---- 2.6.0: run-ahead --------------------------------------------------------------------------------------------------
// As RetroArch's, in one instance but with the sound of its "second instance" mode: the real frame runs first, its sound
// kept and its picture not; the game's state is kept; N more frames run with the same pads, without sound, the last
// one's picture shown; the kept state is put back. The next frame starts where the real one ended, as without
// run-ahead, and what a button does shows N frames sooner.
// Genesis Plus GX's state is netplay's (NetSave: the core's, the battery RAM, and what the core keeps between frames and
// its states leave out, fe_netid.h), so the game goes on exactly as without run-ahead; PicoDrive's (the 32X) is its own,
// with the battery RAM its states leave out. And as neither core's states keep the sound path (Genesis Plus GX's load
// clears its sound buffers; PicoDrive's mixer filters run on through the frames ahead), it is kept too (core::Api's
// sound_state_*) and put back after the load: the sound goes on exactly as without run-ahead.
bool AheadSave()
{
	g.ahead_sound.resize(C().sound_state_size());
	C().sound_state_save(g.ahead_sound.data());
	if (Gx())
		return NetSave(g.ahead);
	if (!g.pd_state_size)
		g.pd_state_size = C().serialize_size();
	const size_t core = g.pd_state_size;
	const uint8_t* sram = static_cast<const uint8_t*>(C().get_memory_data(RETRO_MEMORY_SAVE_RAM));
	const size_t battery = sram ? g.sram_size : 0;
	if (!core)
		return false;
	// cleared first: PicoDrive's state has no end mark, its load stops at a zero chunk header (a longer state kept
	// before, the 32X turned off since, would leave chunks behind it)
	g.ahead.assign(core + battery, 0);
	if (!C().serialize(g.ahead.data(), core))
		return false;
	if (battery)
		memcpy(g.ahead.data() + core, sram, battery);
	return true;
}

bool AheadLoad()
{
	if (Gx())
	{
		if (!NetLoad(g.ahead, true))
			return false;
	}
	else
	{
		const size_t core = g.pd_state_size;
		if (!core || g.ahead.size() < core || !C().unserialize(g.ahead.data(), core))
			return false;
		uint8_t* sram = static_cast<uint8_t*>(C().get_memory_data(RETRO_MEMORY_SAVE_RAM));
		if (sram && g.ahead.size() == core + g.sram_size)
			memcpy(sram, g.ahead.data() + core, g.sram_size);
	}
	if (g.ahead_sound.size() == C().sound_state_size())
		C().sound_state_load(g.ahead_sound.data());
	return true;
}

// The frames to run ahead now: the setting, but none during fast forward (frames already run unseen), a rewind or netplay
// (they run frames again their own way; the caller doesn't come here for them), nor in a game whose state couldn't be
// kept. Said in the log when it changes.
int AheadFrames()
{
	const int setting = std::max(0, std::min(fe::Settings::kRunAheadMax, fe::Config().runahead));
	const int n = g.turbo || g.ahead_failed ? 0 : std::min(setting, g.ahead_cap);
	if (n != g.ahead_logged && !g.turbo)
	{
		g.ahead_logged = n;
		OrbisLog("[emu] run-ahead: %d frame(s)%s", n,
			g.ahead_failed ? " (the game's state can't be kept)" : n < setting ? " (lowered for this game: too heavy)" : "");
	}
	return n;
}

// Run-ahead's frames must fit in a frame's time with the rest (the picture's preparation, a CPU shader): when the frames
// run ahead keep this game's work over 85% of a frame's time for two 2-second windows in a row (one is a passing stall:
// a share, a CD being read), this game gets as many frames ahead as fit by what they cost (their time over the
// windows, divided by their number), fewer than before, down to none; said once on the screen, and in the log. A heavy
// Sega CD or 32X game this way keeps its full speed. busy_ms: the core's time (the real frame and the ones ahead) and
// the picture's, for this frame; ahead_ms: the frames ahead's part of it (keeping and putting back the state included).
void AheadGuard(int ahead, double busy_ms, double ahead_ms)
{
	if (ahead <= 0 || ahead != g.guard_ahead)
	{
		g.guard_busy = g.guard_ahead_ms = g.guard_tot_busy = g.guard_tot_ahead_ms = 0;
		g.guard_frames = g.guard_over = 0;
		g.guard_ahead = ahead;
		if (ahead <= 0)
			return;
	}
	g.guard_busy += busy_ms;
	g.guard_ahead_ms += ahead_ms;
	if (++g.guard_frames < 120)
		return;
	double budget = 0.85 * 1000.0 / std::max(1.0, g.fps);
#ifndef __PROSPERO__
	if (const char* ms = getenv("GENPLUS_HOST_RUNAHEAD_BUDGET_MS")) // the host tests: their sanitizer build is slower
		budget = atof(ms);
#endif
	const double window = g.guard_busy / g.guard_frames;
	if (window > budget)
	{
		g.guard_over++;
		g.guard_tot_busy += g.guard_busy;
		g.guard_tot_ahead_ms += g.guard_ahead_ms;
	}
	else
	{
		g.guard_over = 0;
		g.guard_tot_busy = g.guard_tot_ahead_ms = 0;
	}
	g.guard_busy = g.guard_ahead_ms = 0;
	g.guard_frames = 0;
	if (g.guard_over < 2)
		return; // (one window over: the next one decides)
	const double frames = 2.0 * 120;
	const double avg = g.guard_tot_busy / frames;
	const double per_frame = g.guard_tot_ahead_ms / frames / ahead; // one frame ahead's cost
	const double rest = avg - per_frame * ahead; // the real frame and the picture
	const double fit = per_frame > 0 ? (budget - rest) / per_frame : 0.0;
	g.ahead_cap = int(std::max(0.0, std::min(double(ahead - 1), fit))); // (bounded before the cast)
	g.guard_over = 0;
	g.guard_tot_busy = g.guard_tot_ahead_ms = 0;
	OrbisLog("[emu] run-ahead: %d frame(s) kept this game's work at %.1f ms a frame (over %.1f ms; a frame ahead %.1f "
			 "ms): %d for this game",
		ahead, avg, budget, per_frame, g.ahead_cap);
	emu::Osd(g.ahead_cap > 0 ? Fmt(T("Run-ahead lowered to %d frame(s): this game is too heavy for more"), g.ahead_cap)
						: std::string(T("Run-ahead off: this game is too heavy for it")));
}

// After the real frame (its picture not kept): N frames ahead, then back to where it ended.
void RunAhead(int n)
{
	if (!AheadSave())
	{
		g.ahead_failed = true; // this game runs without it (said in the log); the next frame is shown as usual
		OrbisLog("[emu] run-ahead: the game's state could not be kept: off for this game");
		return;
	}
	struct Ahead // the sound, the picture, the pads and the game's state as they were, even if a callback throws
	{
		bool mute;
		Ahead() : mute(g.mute)
		{
			g.mute = true;
			g.ahead_running = true;
		}
		~Ahead()
		{
			g.hide_picture = false;
			g.ahead_running = false;
			g.mute = mute;
			if (!AheadLoad())
			{
				g.ahead_failed = true;
				OrbisLog("[emu] run-ahead: the game's state could not be put back: off for this game");
			}
		}
	};
	Ahead ahead;
	for (int k = 1; k <= n; k++)
	{
		g.hide_picture = k < n;
		C().run();
	}
}

void NetRun(const netplay::Pads& pads, bool visible)
{
	g_net.pads = pads;
	struct Replay
	{
		explicit Replay(bool on)
		{
			g_net.replay = on;
			g.mute = on;
		}
		~Replay() // a throw from the core doesn't leave the picture and sound off
		{
			g_net.replay = false;
			g.mute = false;
		}
	} replay(!visible);
	C().run();
	if (visible)
	{
		g_perf.emu_frames += 1.0;
		g.frames++;
		g.fps_frames++;
	}
}

// The host's settings that change how the game runs and that apply on every console for the session: the pad type and
// the 4-player adapter ("pad=<n> tap=<n>", fe::Settings' values).
std::string NetSettings()
{
	const fe::Settings& c = fe::Config();
	return "pad=" + std::to_string(c.pad_type) + " tap=" + std::to_string(c.multitap);
}

bool NetSetup(const netplay::Setup& setup)
{
	auto value = [&](const char* key, int fallback) {
		const size_t at = setup.settings.find(key);
		return at == std::string::npos ? fallback : atoi(setup.settings.c_str() + at + strlen(key));
	};
	g_net.pad_type = std::max(0, value("pad=", 0)) % emu::kPadTypeCount;
	g_net.multitap = std::max(0, value("tap=", 0)) % emu::kMultitapCount;
	g.pads_applied = -1;
	emu::ApplyControllers();
	const bool md = g.system == fe::System::Md || g.system == fe::System::SegaCd;
	if ((setup.players & ~3) && (!md || g_net.multitap == 0) && !g_net.told_tap)
	{
		// players 3 and 4 have no port without the host's adapter, or in an 8-bit game: said, as the session goes on
		// without them
		g_net.told_tap = true;
		const std::string shown = T(md ? "Players 3 and 4 need the host's 4-player adapter (Settings, CONTROLS)." :
			"Players 3 and 4 have no pad in a Master System, Game Gear or SG-1000 game.");
		OrbisLog("[netplay] shown: %s", shown.c_str());
		emu::OsdShown(shown);
	}
	return true;
}

// A checksum of a netplay state (the whole of it: the core's part, zeroed past what the core wrote, and the battery RAM).
uint32_t StateHash(const netplay::State& s)
{
	return uint32_t(crc32(crc32(0L, Z_NULL, 0), s.data(), uInt(s.size())));
}

netplay::Session& Net()
{
	static netplay::Session session([] {
		netplay::Hooks h;
		h.save = NetSave;
		h.load = NetLoad;
		h.run = NetRun;
		h.setup = NetSetup;
		h.hash = StateHash;
		h.log = [](const char* line) { OrbisLog("%s", line); };
		return h;
	}());
	return session;
}

// What every console in a session must share (fe_netplay.h): the build, the game (fe_netid.h: its bytes, or the Sega CD
// BIOS and disc), its region, the add-on it runs with (fe_netid.h: the hardware), and the settings that change how the
// game runs which can't change during it (the FM chip, the sprite limit). The pad type and adapter are the host's
// (NetSettings).
std::string NetIdentity()
{
	std::string id;
	auto add = [&](const char* key, const std::string& value) {
		id += key;
		id += '=';
		id += value;
		id += '\n';
	};
	add("app", GENPLUS_PS5_VERSION);
	add("build", std::string(GENPLUS_CORE_VERSION) + " / " + __VERSION__);
	char game[2048];
	fe_netid_game(game, sizeof(game));
	id += game;
	auto opt = [&](const char* key, const char* name) {
		const auto it = g.opts.find(key);
		add(name, it == g.opts.end() ? "" : it->second);
	};
	// (the add-on: the hardware the game runs with, fe_netid_game's line; the setting applies when a game loads)
	opt("genesis_plus_gx_ym2612", "fm_chip");
	opt("genesis_plus_gx_no_sprite_limit", "sprite_limit");
	return id;
}
} // namespace

namespace
{
// A core's callbacks and retro_init: Genesis Plus GX at start, PicoDrive (2.5.0) at the first 32X game.
void StartCore(const core::Api& api)
{
	api.set_environment(Environment);
	api.set_video_refresh(Video);
	api.set_audio_sample(AudioSample);
	api.set_audio_sample_batch(AudioBatch);
	api.set_input_poll(InputPoll);
	api.set_input_state(InputState);
	api.init();
	retro_system_info info = {};
	api.get_system_info(&info);
	OrbisLog("[emu] %s %s ready (libretro API %u; BIOS folder %s)", info.library_name, info.library_version,
		api.api_version(), g.sys_dir.c_str());
}

// 2.5.0: a 32X cartridge whose file is named like a Mega Drive one (.bin, .md...): its 32X header ("MARS CHECK MODE" at
// $3C0, which the 32X's boot code checks), from the ROM read out of an archive or from the file
bool Has32xHeader(const std::string& path, const std::vector<uint8_t>& rom)
{
	static const char kMars[] = "MARS CHECK MODE";
	uint8_t head[16] = {};
	if (!rom.empty())
	{
		if (rom.size() < 0x3D0)
			return false;
		memcpy(head, rom.data() + 0x3C0, sizeof(head));
	}
	else
	{
		FILE* f = fopen(path.c_str(), "rb");
		if (!f)
			return false;
		const bool ok = fseek(f, 0x3C0, SEEK_SET) == 0 && fread(head, 1, sizeof(head), f) == sizeof(head);
		fclose(f);
		if (!ok)
			return false;
	}
	return memcmp(head, kMars, sizeof(kMars) - 1) == 0;
}
} // namespace

namespace emu
{
const core::Api& Core()
{
	return C();
}

bool InitCore()
{
	if (g.inited)
		return true;
	GENPLUS_STAGE(Emu, "init");
	g.sys_dir = OrbisDir("bios");
	g.save_dir = OrbisDir("saves");
	ApplySettings();
	StartCore(core::Genplus());
	g.core = &core::Genplus();
	g.inited = true;
	return true;
}

void DeinitCore()
{
	if (!g.inited)
		return;
	CloseGame();
	core::Genplus().deinit();
	if (g.pd_inited)
		core::Picodrive().deinit();
	g.pd_inited = false;
	g.inited = false;
}

// The pads plugged into the console's two ports (libretro.c's device types): for Mega Drive and Sega CD games the
// pad type and multiplayer adapter from the settings; the 8-bit systems always get their own 2-button pad.
void ApplyControllers()
{
	const fe::Settings& s = fe::Config();
	if (!Gx())
		return; // 2.5.0: PicoDrive's pads are its options picodrive_input1/2 (ApplySettings)
	const bool md = g.system == fe::System::Md || g.system == fe::System::SegaCd;
	// 2.3.0: during a netplay session, the host's (NetSetup)
	const int pad_type = g_net.armed && g_net.pad_type >= 0 ? g_net.pad_type : s.pad_type;
	const int multitap = g_net.armed && g_net.multitap >= 0 ? g_net.multitap : s.multitap;
	const int pad = md ? pad_type % kPadTypeCount : 0;
	const int tap = md ? multitap % kMultitapCount : 0;
	const int key = pad * 10 + tap;
	if (key == g.pads_applied)
		return;
	g.pads_applied = key;
	constexpr unsigned kJoypad = RETRO_DEVICE_JOYPAD;
	constexpr unsigned k3B = RETRO_DEVICE_SUBCLASS(RETRO_DEVICE_JOYPAD, 0), k6B = RETRO_DEVICE_SUBCLASS(RETRO_DEVICE_JOYPAD, 1);
	constexpr unsigned kWay3B = RETRO_DEVICE_SUBCLASS(RETRO_DEVICE_JOYPAD, 3), kWay6B = RETRO_DEVICE_SUBCLASS(RETRO_DEVICE_JOYPAD, 4);
	constexpr unsigned kTeam3B = RETRO_DEVICE_SUBCLASS(RETRO_DEVICE_JOYPAD, 5), kTeam6B = RETRO_DEVICE_SUBCLASS(RETRO_DEVICE_JOYPAD, 6);
	const unsigned single = pad == 1 ? k3B : (pad == 2 ? k6B : kJoypad);
	// an adapter needs a fixed pad type: "auto" gives it 3-button pads, as most 4-player games expect
	if (tap == 1)
		C().set_controller_port_device(0, pad == 2 ? kWay6B : kWay3B); // takes both ports
	else
	{
		C().set_controller_port_device(0, tap == 2 ? (pad == 2 ? kTeam6B : kTeam3B) : single);
		C().set_controller_port_device(1, single);
	}
	OrbisLog("[emu] controllers: %s pad%s%s", kPadTypes[pad].name, tap ? ", " : "", tap ? kMultitaps[tap].name : "");
}

void ApplySettings()
{
	const fe::Settings& s = fe::Config();
	auto set = [](const char* key, const std::string& value) {
		auto it = g.opts.find(key);
		if (it == g.opts.end() || it->second != value)
		{
			g.opts[key] = value;
			g.opts_changed = true;
		}
	};
	// 2.3.0: during a netplay session the core's settings stay as the session started (the region, the FM chip... must be
	// the same on every console, and the identity checked them): a change applies when it ends (NetplayStop)
	if (!g_net.armed)
	{
		// 2.4.0: RetroAchievements forbids Europe (PAL) in hardcore (rc_libretro.c): Auto instead, for a game started
		// with hardcore on or that turned it on (RegionPalRefused)
		const char* region = kRegions[s.region % kRegionCount].value;
		set("genesis_plus_gx_region_detect", g.no_pal && !strcmp(region, "pal") ? "auto" : region);
		set("genesis_plus_gx_add_on", kAddOns[s.add_on % kAddOnCount].value);
		set("genesis_plus_gx_ym2612", kFmChips[s.fm_chip % kFmChipCount].value);
		set("genesis_plus_gx_blargg_ntsc_filter", kNtscFilters[s.ntsc % kNtscFilterCount].value);
		set("genesis_plus_gx_overscan", kBorders[s.borders % kBorderCount].value);
		// 2.6.0: Game Gear games only, as the setting says (the core's filter applies to whatever runs: up to 2.5.1 it left
		// a fading trail behind bright things in Mega Drive, Master System, SG-1000 and Sega CD games too)
		set("genesis_plus_gx_lcd_filter", s.gg_lcd && g.system == fe::System::Gg ? "enabled" : "disabled");
		set("genesis_plus_gx_no_sprite_limit", s.no_sprite_limit ? "enabled" : "disabled");
		set("genesis_plus_gx_audio_filter", s.lowpass ? "low-pass" : "disabled");
		set("genesis_plus_gx_sound_output", "stereo");
		set("genesis_plus_gx_aspect_ratio", "auto");
		set("genesis_plus_gx_render", "single field");
		// 2.5.0: PicoDrive's (the 32X): the same settings where it has them, RetroArch's defaults for the rest
		static const char* const kPdRegions[] = {"Auto", "US", "Europe", "Japan NTSC"}; // kRegions' order
		set("picodrive_region", g.no_pal && !strcmp(region, "pal") ? "Auto" : kPdRegions[s.region % kRegionCount]);
		// the pad type: Auto is PicoDrive's own default, the 3-button pad (its carthw.cfg forces 6 buttons for a game
		// that needs them); the adapters take port 1
		const int pad = s.pad_type % kPadTypeCount, tap = s.multitap % kMultitapCount;
		const char* pd_pad = pad == 2 ? "6 button pad" : "3 button pad";
		set("picodrive_input1", tap == 1 ? "4way play" : tap == 2 ? "team player" : pd_pad);
		set("picodrive_input2", pd_pad);
		set("picodrive_fmchip", s.fm_chip % kFmChipCount == 1 || s.fm_chip % kFmChipCount == 3 ? "ym3438" : "ym2612");
		set("picodrive_sprlim", s.no_sprite_limit ? "enabled" : "disabled");
		set("picodrive_audio_filter", s.lowpass ? "low-pass" : "disabled");
		set("picodrive_sound_rate", "44100");
		set("picodrive_renderer", "accurate");
		set("picodrive_aspect", "PAR"); // (RetroArch's default; the shape shown is CoreAspect's)
		set("picodrive_drc", "disabled"); // (no recompiler in this build: pico32x/picodrive.mk)
		set("picodrive_frameskip", "disabled");
	}
	if (!s.rewind)
		RewindClear();
	if (g.loaded)
	{
		ApplyControllers();
		fe::border::Reselect(BorderShape()); // the Border setting, or a picture setting the window follows, changed
	}
}

bool LoadGame(const std::string& path, std::string* error)
{
	if (!g.inited)
		return false;
	GENPLUS_STAGE(Emu, "load game");
	CloseGame();
	const std::string file = path.substr(path.find_last_of('/') + 1);
	if (path.size() >= 255)
	{
		// the core keeps the game's path and the paths it builds from it in 256-byte buffers
		OrbisLog("[emu] could not start %s: the path is %zu characters long", path.c_str(), path.size());
		if (error)
			*error = Fmt(T("The path of %s is too long (over 254 characters): move it to a shorter folder."), file.c_str());
		return false;
	}
	std::string ext = ExtOf(path);
	g.path = path;
	g.dir = path.substr(0, path.find_last_of('/'));
	g.name = file.substr(0, file.size() - ext.size());
	g.rom.clear();
	g.info_ext = retro_game_info_ext();

	std::string inner;
	if (fe::IsArchiveExt(ext))
	{
		fe::ArchiveError why = fe::ArchiveError::None;
		if (!fe::ReadFromArchive(path, &inner, &g.rom, &why))
		{
			const char* msg = "There is no game Genesis Plus GX PS5 knows inside %s.";
			const char* log = "no game inside the archive";
			switch (why)
			{
				case fe::ArchiveError::Disc:
					msg = "%s holds a Sega CD disc: discs are not played from inside a .7z. Unpack it into a folder of its own.";
					log = "a disc image inside the 7z";
					break;
				case fe::ArchiveError::Damaged:
					msg = "%s is damaged or is not a 7z archive.";
					log = "the 7z is damaged";
					break;
				case fe::ArchiveError::Unsupported:
					msg = "%s is packed with a compression method Genesis Plus GX PS5 can't read (it reads LZMA, LZMA2, PPMd and "
						  "BCJ). Pack it again with 7-Zip's usual settings.";
					log = "an unsupported compression method";
					break;
				case fe::ArchiveError::Encrypted:
					msg = "%s is protected by a password: Genesis Plus GX PS5 can't open encrypted archives.";
					log = "an encrypted 7z";
					break;
				case fe::ArchiveError::TooBig:
					msg = "The game inside %s is too large (over 16 MiB), or unpacking it would need too much memory.";
					log = "too large";
					break;
				case fe::ArchiveError::BlockTooBig:
					msg = "%s keeps its game in a solid block over 64 MiB, too large to unpack. Pack it again as non-solid, or "
						  "one game per archive.";
					log = "a solid block over 64 MiB";
					break;
				case fe::ArchiveError::ReadError:
					msg = "%s could not be read.";
					log = "read error";
					break;
				default: break;
			}
			OrbisLog("[emu] could not start %s: %s", path.c_str(), log);
			if (error)
				*error = Fmt(T(msg), file.c_str());
			g.path.clear();
			g.rom.clear();
			return false;
		}
		ext = ExtOf(inner);
	}
	if (!fe::SystemForExt(ext, &g.system))
		g.system = fe::System::Md;
	if (g.system == fe::System::Md && Has32xHeader(path, g.rom))
	{
		OrbisLog("[emu] %s has a 32X header: a 32X game", file.c_str());
		g.system = fe::System::S32x;
	}
	g.ext = ext.empty() ? "" : ext.substr(1);
	// 2.5.0 (genplusgxPS5#5): a 32X game runs on PicoDrive, started now if it wasn't
	if (g.system == fe::System::S32x)
	{
		if (!g.pd_inited)
		{
			ApplySettings(); // (its options, which its retro_init reads)
			StartCore(core::Picodrive());
			g.pd_inited = true;
		}
		g.core = &core::Picodrive();
	}
	else
		g.core = &core::Genplus();

	if (g.system == fe::System::SegaCd)
	{
		const std::string bios = MissingCdBios();
		if (!bios.empty())
		{
			OrbisLog("[emu] missing firmware: Sega CD BIOS (checked before loading)");
			OrbisLog("[emu] could not start %s: missing the Sega CD BIOS", path.c_str());
			if (error)
				*error = Fmt(T("Sega CD games need the BIOS: %s. Copy it to %s/ and try again."), bios.c_str(), g.sys_dir.c_str());
			g.path.clear();
			return false;
		}
	}

	g.info_ext.full_path = g.rom.empty() ? g.path.c_str() : nullptr;
	g.info_ext.archive_path = g.rom.empty() ? nullptr : g.path.c_str();
	g.info_ext.dir = g.dir.c_str();
	g.info_ext.name = g.name.c_str();
	g.info_ext.ext = g.ext.c_str();
	g.info_ext.data = g.rom.empty() ? nullptr : g.rom.data();
	g.info_ext.size = g.rom.size();
	g.info_ext.file_in_archive = !g.rom.empty();
	g.info_ext.persistent_data = false;

	retro_game_info gi = {};
	gi.path = g.path.c_str();
	gi.data = g.rom.empty() ? nullptr : g.rom.data();
	gi.size = g.rom.size();

	OrbisLog("[emu] loading %s%s%s", path.c_str(), inner.empty() ? "" : " -> ", inner.c_str());
	fe::BeginGame(GameIniPath());
	// 2.4.0: with a RetroAchievements account and hardcore on, the region can't be forced to Europe (PAL). The region is
	// set before the game starts, so this is decided here, before the server has said whether the game has a set.
	g.no_pal = fe::Config().ra_hardcore && ra::AccountActive();
	g.mmap_desc.clear(); // the core gives the game's own (a Sega CD game), or none
	g.mmap = retro_memory_map();
	ApplySettings();
	if (g.no_pal && fe::Config().region % kRegionCount == 2)
		OrbisLog("[emu] hardcore mode: the region Europe (PAL) is not allowed: Auto for this game");
	g.opts_changed = true;
	g.opts_core = g.opts; // (retro_load_game reads them all)
	g.frame.clear();
	g.fw = g.fh = 0;
	g.in.clear();
	g.mute = false;
	netfs_prepare_game(path); // a game on a share: its folder listed first (nothing for any other path)
	if (!C().load_game(&gi))
	{
		netfs_end_game();
		OrbisLog("[emu] could not start %s", path.c_str());
		if (error)
		{
			if (g.system == fe::System::SegaCd)
				*error = Fmt(T("Genesis Plus GX could not start %s. Sega CD games need the BIOS of their region in %s: "
							   "bios_CD_U.bin (USA), bios_CD_E.bin (Europe), bios_CD_J.bin (Japan)."),
					file.c_str(), g.sys_dir.c_str());
			else if (!Gx())
				*error = Fmt(T("PicoDrive could not load %s."), file.c_str());
			else
				*error = Fmt(T("Genesis Plus GX could not load %s."), file.c_str());
		}
		g.core = &core::Genplus();
		g.path.clear();
		g.rom.clear();
		g.no_pal = false;
		fe::EndGame();
		ApplySettings();
		return false;
	}
	g.pads_applied = -1;
	ApplyControllers();
	retro_system_av_info av = {};
	C().get_system_av_info(&av);
	g.fps = av.timing.fps > 1 ? av.timing.fps : 60.0;
	g.sample_rate = av.timing.sample_rate > 1000 ? av.timing.sample_rate : 44100.0;
	g.core_aspect = av.geometry.aspect_ratio > 0.1f ? av.geometry.aspect_ratio : 4.0 / 3.0;
	g.av_w = int(av.geometry.base_width);
	g.av_h = int(av.geometry.base_height);
	g.loaded = true;
	g_net.restore_failed = false; // 2.3.0: a game opened again: its battery save is its own
	g.wait_release = true;
	g.prev_p1 = 0;
	g.turbo = g.rewinding = false;
	g.frac = 0;
	memset(g.hist, 0, sizeof(g.hist));
	g.adj_sum = 0;
	g.adj_n = 0;
	g.adj_min = 2;
	g.adj_max = 0;
	g.queued_min = 1 << 30;
	g.queued_max = 0;
	g.next_shader_check = Now() + 2.0;
	g.shader_ms_sum = 0;
	g.shader_ms_n = 0;
	g.shader_warned = false;
	// 2.2.2: a GPU shader that failed in the last game is tried once more in this one (it says so again if it fails)
	g.shader_failed = g.shader_seen = -1;
	ps5video::RetryShader();
	g.sram_backed_up = false;
	g.sram_backup_warned = false;
	g.bram_backup_warned = false;
	g.frames = 0;
	g.fps_frames = 0;
	g.fps_since = Now();
	g.next_stats = Now() + 1.0;
	g.stats_reports = 0;
	g.next_sram_check = Now() + 3.0;
	g.overlay_was_drawn = false;
	RewindClear();
	g.ahead_failed = false; // 2.6.0: run-ahead, as the new game allows
	g.pd_state_size = 0;
	g.ahead_logged = -1;
	g.ahead.clear();
	g.ahead_now = 0;
	g.ahead_cap = fe::Settings::kRunAheadMax;
	g.guard_busy = g.guard_ahead_ms = g.guard_tot_busy = g.guard_tot_ahead_ms = 0;
	g.guard_frames = g.guard_over = g.guard_ahead = 0;
	ps5video::InvalidateFrame();
	MigrateSaves();
	LoadSram();
	if (Gx())
		fe_bram_start();
	PerfStart();
	fe::cheats::GameStarted(g.path, g.name, g.system); // its .cht, the cheats that are on given to the core
	// the border: the game described once (its system as found here: a zip on a share is not opened again), its picture
	// read from /data, before the game's first frame and before realtime (a new picture shape later only refits it)
	fe::border::Select(path, BorderShape(), &g.system);
	// 2.4.0: RetroAchievements: the game's hash (a cartridge's file is read again, so before realtime too), then its set
	// is asked for in the background; with hardcore the cheats are taken out before the first frame
	g.rewound = false;
	ra::GameStarted(path, g.rom.empty() ? nullptr : &g.rom);
	HardcoreChanged();
	// from here nothing on this thread waits for a share: a Sega CD disc on one streams through netfs's cache
	// (blocks read ahead of the core), a cartridge was read whole by retro_load_game
	netfs_set_realtime(true);
	OrbisLog("[emu] running \"%s\" (%s), %.3f fps, %.0f Hz, aspect %.4f, state size %zu; core %s", g.name.c_str(),
		SystemName().c_str(), g.fps, g.sample_rate, CoreAspect(), C().serialize_size(), C().name);
	return true;
}

void CloseGame()
{
	if (!g.loaded)
		return;
	GENPLUS_STAGE(Emu, "close game");
	NetplayStop(); // 2.3.0: a console that joined gets its own game back before its battery save is written
	ra::GameClosed(); // 2.4.0
	PerfStop();
	SaveSram(false);
	SaveBram();
	if (Gx())
		fe_bram_stop();
	fe::cheats::GameClosing(); // the core gives the ROM its bytes back
	C().unload_game(); // (its own Sega CD backup RAM write is off: fe_bram_stop)
	g.core = &core::Genplus();
	g.loaded = false;
	g.frame.clear();
	g.rom.clear();
	g.mmap_desc.clear();
	g.mmap = retro_memory_map();
	g.no_pal = false;
	RewindClear();
	g.ahead.clear();
	g.ahead.shrink_to_fit(); // (2.6.0: run-ahead's state, a few hundred KB to over a MB)
	g.ahead_sound.clear();
	g.ahead_sound.shrink_to_fit();
	netfs_set_realtime(false);
	netfs_end_game();
	fe::border::Release();
	fe::EndGame();
	ApplySettings();
	OrbisLog("[emu] game closed");
}

bool GameLoaded()
{
	return g.loaded;
}

std::string GameName()
{
	return g.name;
}

bool GameIsSegaCd()
{
	return g.loaded && g.system == fe::System::SegaCd;
}

std::string SystemName()
{
	return g.loaded || !g.path.empty() ? fe::Info(g.system).name : "";
}

void Pause() {}

void Resume()
{
	ApplySettings();
	g.wait_release = true;
	if (g_net.armed)
		Net().Pause(false); // 2.3.0: this console's pause is over (the game waits until nobody is paused)
	ps5video::InvalidateFrame();
	g.new_frame = true;
}

void Osd(const std::string& text)
{
	g.osd = T(text.c_str());
	g.osd_until = Now() + 2.5;
	OrbisLog("[osd] %s", g.osd.c_str()); // 2.4.0: what the player is told, in the log too (the host tests read it)
}

void OsdShown(const std::string& text)
{
	g.osd = text;
	g.osd_until = Now() + 2.5;
	OrbisLog("[osd] %s", g.osd.c_str());
}

// A state file is the core's state followed by a 16-byte trailer: "GPXS", the trailer's version (1), the state's
// size and its CRC-32 (zlib's), little-endian. A load checks all four, so a state cut short, padded, or changed
// anywhere inside is refused, not only one of the wrong size. States saved before 1.9 have no trailer: they are
// still loaded when their size is exactly the core's (as 1.8 did), and said to be unchecked in the log.
constexpr uint32_t kStateMagic = 0x53585047; // "GPXS"
constexpr size_t kStateTrailer = 16;

void AddTrailer(std::vector<uint8_t>& data)
{
	const uint32_t size = uint32_t(data.size());
	const uint32_t crc = uint32_t(crc32(0L, data.data(), uInt(data.size())));
	const uint32_t t[4] = {kStateMagic, 1, size, crc};
	for (uint32_t v : t)
		for (int i = 0; i < 4; i++)
			data.push_back(uint8_t(v >> (8 * i)));
}

uint32_t Le32(const uint8_t* p)
{
	return uint32_t(p[0]) | uint32_t(p[1]) << 8 | uint32_t(p[2]) << 16 | uint32_t(p[3]) << 24;
}

enum class StateCheck
{
	Good, // the trailer and its CRC match
	Legacy, // no trailer, the core's size: a state of 1.8 or older
	Damaged, // a trailer that doesn't match, or no trailer and the wrong size
};

// Checks `data` as a state file for a core whose states are `want` bytes; on success it is cut to the state alone.
StateCheck CheckState(std::vector<uint8_t>& data, size_t want, std::string& why)
{
	if (data.size() == want + kStateTrailer)
	{
		const uint8_t* t = data.data() + want;
		if (Le32(t) != kStateMagic || Le32(t + 4) != 1 || Le32(t + 8) != want)
		{
			why = "its trailer is not a Genesis Plus GX PS5 one";
			return StateCheck::Damaged;
		}
		const uint32_t crc = uint32_t(crc32(0L, data.data(), uInt(want)));
		if (crc != Le32(t + 12))
		{
			char buf[96];
			snprintf(buf, sizeof(buf), "CRC-32 %08x, the file says %08x", crc, Le32(t + 12));
			why = buf;
			return StateCheck::Damaged;
		}
		data.resize(want);
		return StateCheck::Good;
	}
	if (data.size() == want)
	{
		// a trailer-less file of the core's size: an older state, unless it ends like a trailer of another size
		return StateCheck::Legacy;
	}
	char buf[96];
	snprintf(buf, sizeof(buf), "%zu bytes, the core's states are %zu (+%zu)", data.size(), want, kStateTrailer);
	why = buf;
	return StateCheck::Damaged;
}

// rename(), with the host tests' fault injection: GENPLUS_HOST_FAIL_RENAME=<item>[,<item>...] makes every rename whose
// source or target contains an item's text fail (EIO), to check the save paths against a storage that refuses a
// step ("from=<text>" / "to=<text>" look at one side only).
int Rename(const std::string& from, const std::string& to)
{
#ifndef __PROSPERO__
	if (const char* fail = getenv("GENPLUS_HOST_FAIL_RENAME"))
	{
		std::string list = fail;
		size_t pos = 0;
		while (pos <= list.size())
		{
			size_t end = list.find(',', pos);
			if (end == std::string::npos)
				end = list.size();
			std::string item = list.substr(pos, end - pos);
			// "from=<text>" matches the source only, "to=<text>" the target only, "<text>" either
			bool src = true, dst = true;
			if (item.compare(0, 5, "from=") == 0)
			{
				item = item.substr(5);
				dst = false;
			}
			else if (item.compare(0, 3, "to=") == 0)
			{
				item = item.substr(3);
				src = false;
			}
			if (!item.empty() && ((src && from.find(item) != std::string::npos) || (dst && to.find(item) != std::string::npos)))
			{
				errno = EIO;
				return -1;
			}
			pos = end + 1;
		}
	}
#endif
	return rename(from.c_str(), to.c_str());
}

// A state written over another one keeps the other as <state>.prev: the new state is written in full first
// (<state>.part, flushed and read back by WriteFileAtomic), then the old one becomes .prev, then the new one takes
// its name. If the old one can't be kept, nothing is replaced. If the new one can't take its name, the old one is
// put back; if even that fails, it is still whole in <state>.prev (the pause menu's "Load the previous state"), and
// the log and the screen say so -- no step loses the state the slot had.
bool WriteState(const std::string& path, std::vector<uint8_t> data)
{
	AddTrailer(data);
	const std::string part = path + ".part";
	const std::string prev = path + ".prev";
	if (!WriteFileAtomic(part, data.data(), data.size())) // flushed and read back
		return false;
	const bool had_old = FileExists(path);
	if (had_old && Rename(path, prev) != 0)
	{
		OrbisLog("[emu] could not keep the previous state of %s (errno %d): the slot is left as it was", path.c_str(),
			errno);
		remove(part.c_str());
		return false;
	}
	if (Rename(part, path) != 0)
	{
		const int err = errno;
		remove(part.c_str());
		if (!had_old)
		{
			OrbisLog("[emu] could not put the new state in place (errno %d): the slot stays empty", err);
			return false;
		}
		if (Rename(prev, path) == 0)
		{
			OrbisLog("[emu] could not put the new state in place (errno %d): the old one is back, the slot is left as it was",
				err);
			return false;
		}
		OrbisLog("[emu] could not put the new state in place (errno %d), nor the old one back (errno %d): the slot's "
				 "state is whole in %s",
			err, errno, prev.c_str());
		emu::Osd("The slot's state is kept as its previous state: load it from the pause menu");
		return false;
	}
	return true;
}

// 2.4.0: RetroAchievements' progress (hit counts...) with a save state, in <state>.ra beside it, as RetroAchievements
// recommends: a state loaded (outside hardcore) brings back the progress it was saved with, or starts it over. A state
// written over another keeps the other's as <state>.prev.ra, with it.
void SaveRaProgress(const std::string& state, bool had_old)
{
	const std::string file = state + ".ra", prev = state + ".prev.ra";
	if (had_old && rename(file.c_str(), prev.c_str()) != 0)
		unlink(prev.c_str()); // the previous state had none: an older one would be wrong for it
	std::vector<uint8_t> data;
	if (!ra::SaveProgress(&data))
	{
		unlink(file.c_str()); // an older one would be wrong for this state
		return;
	}
	const std::string part = file + ".part";
	FILE* f = fopen(part.c_str(), "wb");
	bool ok = f && fwrite(data.data(), 1, data.size(), f) == data.size();
	ok = f && fclose(f) == 0 && ok;
	if (!ok || rename(part.c_str(), file.c_str()) != 0)
	{
		unlink(part.c_str());
		unlink(file.c_str());
	}
}

void LoadRaProgress(const std::string& state)
{
	std::vector<uint8_t> data;
	if (FILE* f = fopen((state + ".ra").c_str(), "rb"))
	{
		uint8_t buf[65536];
		size_t n;
		while ((n = fread(buf, 1, sizeof(buf), f)) > 0 && data.size() < (16u << 20))
			data.insert(data.end(), buf, buf + n);
		fclose(f);
	}
	ra::LoadProgress(data.empty() ? nullptr : &data);
}

bool LoadStateFile(const std::string& path, const char* what, int slot)
{
	// 2.4.0: RetroAchievements' hardcore mode: no state is loaded
	if (ra::HardcoreActive())
	{
		OrbisLog("[emu] load state %d: refused, hardcore mode", slot);
		Osd("Hardcore mode: loading states is off");
		return false;
	}
	if (g_net.armed && !g_net.host)
	{
		OrbisLog("[emu] load state %d: refused, netplay (only the host loads states)", slot);
		Osd("Netplay: only the host can load a state");
		return false;
	}
	std::vector<uint8_t> data;
	if (!ReadFile(path, data) || data.empty())
	{
		Osd(Fmt(T(strcmp(what, "The state") ? "The previous state of slot %d is empty" : "The state of slot %d is empty"), slot));
		return false;
	}
	// a damaged state, or one from another core version, is refused: the game goes on as it was
	const size_t want = C().serialize_size();
	std::string why;
	const StateCheck check = CheckState(data, want, why);
	if (check == StateCheck::Damaged)
	{
		OrbisLog("[emu] load state %d (%s): %s: refused", slot, path.c_str(), why.c_str());
		Osd("This state is damaged or from another version: not loaded");
		return false;
	}
	// the game as it is now, to go back to if the core refuses the state half-way
	std::vector<uint8_t> before(want);
	const bool have_before = C().serialize(before.data(), want);
	bool ok = C().unserialize(data.data(), data.size());
	if (!ok && have_before)
		C().unserialize(before.data(), want);
	OrbisLog("[emu] load state %d%s: %s%s", slot, strstr(path.c_str(), ".prev") ? " (previous)" : "", ok ? "ok" : "failed",
		check == StateCheck::Legacy ? " (an older state without a checksum)" : " (checksum ok)");
	if (ok)
		Osd(Fmt(T(strcmp(what, "The state") ? "The previous state of slot %d loaded" : "The state of slot %d loaded"), slot));
	else
		Osd("Could not load the state");
	if (ok)
		RewindClear();
	if (ok && g_net.armed)
		Net().Resync(); // 2.3.0: the session goes on from it, on every console
	else if (ok)
		LoadRaProgress(path); // 2.4.0
	return ok;
}

bool SaveState(int slot)
{
	if (!g.loaded)
		return false;
	const size_t size = C().serialize_size();
	std::vector<uint8_t> data(size);
	const std::string path = StatePath(slot);
	const bool had_old = FileExists(path);
	bool ok = size > 0 && C().serialize(data.data(), size) && WriteState(path, std::move(data));
	OrbisLog("[emu] save state %d: %s (%zu bytes)", slot, ok ? "ok" : "failed", size);
	if (ok)
	{
		SaveRaProgress(path, had_old); // 2.4.0
		Osd(Fmt(T("State saved to slot %d"), slot));
	}
	else
		Osd("Could not save the state");
	return ok;
}

bool LoadState(int slot)
{
	return g.loaded && LoadStateFile(StatePath(slot), "The state", slot);
}

bool LoadPreviousState(int slot)
{
	return g.loaded && LoadStateFile(StatePath(slot) + ".prev", "The previous state", slot);
}

bool StateExists(int slot)
{
	return g.loaded && FileExists(StatePath(slot));
}

bool PreviousStateExists(int slot)
{
	return g.loaded && FileExists(StatePath(slot) + ".prev");
}

void Reset()
{
	if (!g.loaded)
		return;
	// 2.3.0: during netplay only the host resets the game (and every console gets it)
	if (g_net.armed && !g_net.host)
	{
		Osd("Netplay: only the host can reset the game");
		return;
	}
	C().reset();
	RewindClear();
	OrbisLog("[emu] reset");
	if (g_net.armed)
		Net().Resync();
	else
		ra::OnReset(); // 2.4.0: the achievements start over with the game (rc_client_reset)
}

void HardcoreChanged()
{
	if (!g.loaded)
		return;
	// the cheats stay in the list (and in their file) but none reaches the game while hardcore applies (netplay takes
	// them out too: they stay out during a session)
	const bool hardcore = ra::HardcoreActive();
	if (hardcore && !fe::cheats::Suspended())
	{
		fe::cheats::Suspend(true, "hardcore mode");
		OrbisLog("[emu] hardcore mode: cheats off");
	}
	else if (!hardcore && fe::cheats::Suspended() && !g_net.armed)
	{
		fe::cheats::Suspend(false, "hardcore mode");
		OrbisLog("[emu] cheats on again (hardcore mode not in force)");
	}
	if (hardcore && !g.rewind.empty())
		RewindClear();
	// a game that becomes a hardcore session can't be played in Europe (PAL) any more: Auto from now on, until it is
	// loaded again (SetHardcore refuses to turn it on while PAL is in force: HardcoreRefusal)
	if (hardcore && !g.no_pal)
	{
		g.no_pal = true;
		ApplySettings();
	}
}

std::string HardcoreRefusal()
{
	// a session plays every console's game in step: hardcore's reset (and its rules) can't come in the middle of it
	if (g_net.armed)
		return "Netplay: hardcore mode stays off";
	if (g.loaded && !g.no_pal && fe::Config().region % kRegionCount == 2)
		return "The region is set to Europe (PAL), which RetroAchievements doesn't allow in hardcore mode: choose another "
			   "region first.";
	return "";
}

bool RegionPalRefused()
{
	return g.loaded && g.no_pal && fe::Config().region % kRegionCount == 2;
}

const retro_memory_map* MemoryMap()
{
	return g.loaded && g.mmap.num_descriptors ? &g.mmap : nullptr;
}

void CoreMemory(unsigned id, uint8_t** data, size_t* size)
{
	*data = g.loaded ? static_cast<uint8_t*>(C().get_memory_data(id)) : nullptr;
	*size = *data ? C().get_memory_size(id) : 0;
	// the battery RAM: once the game runs, the core says how much of it was written (up to its last byte that isn't
	// $FF); RetroAchievements reads all of it
	if (*data && id == RETRO_MEMORY_SAVE_RAM)
		*size = 0x10000;
}

void PauseRefused()
{
	g.wait_release = true;
}

void PowerCycle()
{
	if (!g.loaded)
		return;
	if (g_net.armed) // 2.3.0: the game loaded again would end the session: Reset instead (the host's)
	{
		Osd("Netplay: power cycle is off (the host can reset the game)");
		return;
	}
	const std::string path = g.path;
	CloseGame();
	std::string error;
	if (!LoadGame(path, &error))
	{
		OrbisLog("[emu] power cycle: %s", error.c_str());
		ProsperoNotify(T("Genesis Plus GX PS5: the game could not be started again. %s"), error.c_str());
	}
}

void RedrawLastFrame()
{
	ps5video::InvalidateFrame(); // what is around the picture is drawn again too (black, or the border)
	DrawLast();
}

// ---- 2.3.0: netplay ----------------------------------------------------------------------------------------------
namespace
{
// The session's failure or last event, said once (after Advance, and from the menus).
void NetCheck()
{
	if (!g_net.armed)
		return;
	const netplay::Status& st = Net().GetStatus();
	if (st.phase != g_net.phase)
	{
		g_net.phase = st.phase;
		if (st.phase == netplay::Phase::Playing)
			OrbisLog("[netplay] playing: player(s) %d to %d here, epoch %u", st.first_local + 1,
				st.first_local + st.local_count, unsigned(st.epoch));
	}
	if (st.event != g_net.event)
	{
		g_net.event = st.event;
		const std::string shown = Fmt(T(st.notice.c_str()), st.notice_arg);
		OrbisLog("[netplay] shown: %s", shown.c_str());
		OsdShown(shown);
	}
	if (st.phase == netplay::Phase::Failed)
	{
		g_net.error = st.error;
		g_net.error_arg = st.error_arg;
		NetplayStop();
		const std::string shown = NetplayError();
		OrbisLog("[netplay] shown: %s", shown.c_str());
		OsdShown(shown);
	}
}

// Nothing ran (a pad is late, someone paused, the state is on its way): the last picture again at the display's pace,
// and after a moment what is being waited for.
FrameResult NetWait()
{
	g_net.waits++;
	const double now = Now();
	if (!g_net.wait_since)
		g_net.wait_since = now;
	ps5video::Rect r = DrawLast();
	ShowOverlays(&r);
	if (g_net.armed && now - g_net.wait_since > 0.5)
	{
		const netplay::Status& st = Net().GetStatus();
		const char* why = st.paused_any ? "Netplay: paused on another console" :
			st.phase == netplay::Phase::Synchronizing ? "Netplay: sending the game to every console..." :
			st.phase == netplay::Phase::Connecting || st.phase == netplay::Phase::Handshake ? "Netplay: connecting..." :
			"Netplay: waiting for the other consoles...";
		if (!g_net.wait_logged)
		{
			g_net.wait_logged = true;
			OrbisLog("[netplay] waiting at frame %u: %s", unsigned(st.frame), why);
		}
		const char* text = T(why);
		const int w = fe::TextWidth(text, 3);
		ps5video::FillRect((ps5video::kWidth - w) / 2 - 30, ps5video::kHeight - 120, w + 60, 70, ps5video::Rgb(26, 24, 48));
		fe::DrawText((ps5video::kWidth - w) / 2, ps5video::kHeight - 100, text, 3, ps5video::Rgb(235, 235, 245));
		r = ps5video::Rect{0, 0, ps5video::kWidth, ps5video::kHeight};
	}
	ps5video::Present(r.x, r.y, r.w, r.h, true);
	return FrameResult::Continue;
}

bool NetStart(bool host, const std::string& address, uint16_t port, int players)
{
	g_net.error.clear();
	g_net.error_arg.clear();
	const std::string refused = NetplayRefusal();
	if (!refused.empty())
	{
		g_net.error = refused;
		return false;
	}
	if (g_net.armed)
	{
		g_net.error = "Disconnect first.";
		return false;
	}
	players = std::max(1, std::min(netplay::kMaxPlayers, players));
	if (g.opts_changed)
	{
		// a setting changed and not yet read by the core (it would be at the next frame, in the session): the core's
		// options as it has them for the session; the change applies when the session ends (NetplayStop)
		g.opts = g.opts_core;
		g.opts_changed = false;
		OrbisLog("[netplay] a settings change waits for the end of the session");
		Osd("Netplay: your settings change applies when the session ends");
	}
	fe::cheats::Suspend(true); // the game's own bytes back (a cheat on one console only would set them apart)
	auto undo = [] {
		fe::cheats::Suspend(false);
		std::vector<uint8_t>().swap(g_net.offline);
	};
	try
	{
		// a game whose state doesn't come back exactly can't be kept the same on two consoles
		netplay::State a, b;
		const bool same = NetSave(a) && NetLoad(a, false) && NetSave(b) && StateHash(a) == StateHash(b);
		if (!same)
		{
			if (!a.empty())
				NetLoad(a, false);
			g_net.error = a.empty() ? "This game's state is unavailable or too large for netplay." :
				"This game does not restore its state exactly: it can't be played over the network.";
			undo();
			return false;
		}
		if (!host)
			g_net.offline.swap(a); // put back after the session
	}
	catch (const std::bad_alloc&)
	{
		g_net.error = "Not enough memory for netplay.";
		undo();
		return false;
	}
	const std::string identity = NetIdentity();
	g_net.pad_type = g_net.multitap = -1; // the host's come with its setup (NetSetup: Host runs it at once)
	g_net.told_tap = false;
	const bool ok = host ? Net().Host(port, identity, players, NetSettings()) : Net().Join(address, port, identity, players);
	if (!ok)
	{
		g_net.error = Net().GetStatus().error;
		g_net.error_arg = Net().GetStatus().error_arg;
		Net().Stop();
		if (!host && !g_net.offline.empty())
			NetLoad(g_net.offline, false);
		undo();
		return false;
	}
	g_net.armed = true;
	g_net.host = host;
	g_net.local = players;
	g_net.pads = {};
	g_net.event = Net().GetStatus().event;
	g_net.phase = Net().GetStatus().phase;
	g_net.wait_since = 0;
	g_net.wait_logged = false;
	g_net.waits = 0;
	g.turbo = g.rewinding = false;
	g.rewound = false; // settled when the menu that starts it opened
	RewindClear(); // nothing to go back to from a session
	Net().Pause(true); // the menu that started it is open
	std::string shown = identity;
	std::replace(shown.begin(), shown.end(), '\n', ' ');
	OrbisLog("[netplay] %s, %d player(s) here; identity: %s", host ? "hosting" : "joining", players, shown.c_str());
	return true;
}
} // namespace

bool NetplayHost(uint16_t port, int players)
{
	const bool ok = NetStart(true, "", port, players);
	if (!ok)
		OrbisLog("[netplay] can't host: %s", g_net.error.c_str());
	return ok;
}

bool NetplayJoin(const std::string& address, uint16_t port, int players)
{
	const bool ok = NetStart(false, address, port, players);
	if (!ok)
		OrbisLog("[netplay] can't join: %s", g_net.error.c_str());
	return ok;
}

void NetplayStop()
{
	if (!g_net.armed)
	{
		Net().Stop();
		return;
	}
	{
		// the session's counts (a session that failed writes no "disconnected" line of its own)
		const netplay::Status& st = Net().GetStatus();
		const unsigned long long rollbacks = st.rollbacks, replayed = st.replayed, resyncs = st.resyncs;
		Net().Stop();
		OrbisLog("[netplay] the session: %llu rollback(s), %llu frame(s) replayed, %llu resync(s), %llu frame(s) shown again "
				 "while waiting", rollbacks, replayed, resyncs, (unsigned long long)g_net.waits);
	}
	g_net.armed = false;
	g_net.phase = netplay::Phase::Off;
	if (!g_net.host && !g_net.offline.empty())
	{
		// a console that joined: its own game as it was before the session (and its battery RAM, untouched)
		bool ok = false;
		try
		{
			ok = NetLoad(g_net.offline, false);
		}
		catch (const std::bad_alloc&)
		{
		}
		if (ok)
			OrbisLog("[netplay] this console's game is back as it was before the session");
		else
		{
			g_net.restore_failed = true;
			g_net.error = "Your game could not be put back after netplay: close it and open it again.";
			OrbisLog("[netplay] this console's game could not be put back: no battery save until it is opened again");
		}
	}
	std::vector<uint8_t>().swap(g_net.offline);
	g_net.pad_type = g_net.multitap = -1;
	g.pads_applied = -1;
	ApplySettings(); // this console's own settings again: the core's changed during the session, its pad type and adapter
	if (!ra::HardcoreActive())
		fe::cheats::Suspend(false);
	ra::OnReset(); // 2.4.0: the achievements (paused during the session) start over from the game as it is now
	g.wait_release = true;
	g_net.wait_since = 0;
	g_net.wait_logged = false;
	ps5video::InvalidateFrame();
}

bool NetplayActive()
{
	return g_net.armed;
}

int RunAheadLimit()
{
	if (!g.loaded)
		return fe::Settings::kRunAheadMax;
	return g.ahead_failed ? 0 : g.ahead_cap;
}

bool NetplayIsHost()
{
	return g_net.armed && g_net.host;
}

const netplay::Status& NetplayStatus()
{
	return Net().GetStatus();
}

std::string NetplayError()
{
	if (g_net.error.empty())
		return "";
	// a setting the host refused by its identity key: named as the player knows it
	static const struct
	{
		const char* key;
		const char* label;
	} kLabels[] = {
		{"region", "the region (Settings, Region; or the game's own)"},
		{"system", "the system the game runs on (the CD image or BIOS beside it)"},
		{"add_on", "the add-on the game runs with (Settings, Add-on, when the game loads; the CD image or MD+ files beside it)"},
		{"fm_chip", "the FM sound chip (Settings, FM chip)"},
		{"sprite_limit", "the sprite limit (Settings, No sprite limit)"},
		{"bios", "the Sega CD BIOS (bios/bios_CD_U.bin, _E or _J)"},
		{"ramcart", "the Sega CD RAM cartridge"},
		{"battery", "the game's battery RAM"},
	};
	const char* arg = g_net.error_arg.c_str();
	for (const auto& l : kLabels)
		if (g_net.error_arg == l.key)
			arg = l.label;
	char text[512];
	snprintf(text, sizeof(text), T(g_net.error.c_str()), T(arg));
	return text;
}

void NetplayPoll()
{
	if (!g_net.armed)
		return;
	Net().Poll();
	NetCheck();
}

std::string NetplayRefusal()
{
	if (!g.loaded)
		return "Load a game first.";
	if (g_net.armed)
		return "";
	if (g_net.restore_failed)
		return "Your game could not be put back after netplay: close it and open it again.";
	if (ra::HardcoreActive())
		return "Hardcore mode is on: turn it off in the pause menu to play over the network.";
	if (!Gx())
		return "Netplay is not available for 32X games."; // 2.5.0: its exactness work is Genesis Plus GX's (fe_netid.c)
	return "";
}

std::string NetplayLocalAddress()
{
	// the address this console goes out on (no packet is sent: a UDP socket's connect only picks the route)
	const int fd = socket(AF_INET, SOCK_DGRAM, 0);
	if (fd < 0)
		return "";
	sockaddr_in to = {};
	to.sin_family = AF_INET;
	to.sin_port = htons(53);
	inet_pton(AF_INET, "192.0.2.1", &to.sin_addr); // TEST-NET-1: never answered, only routed
	std::string out;
	if (connect(fd, reinterpret_cast<sockaddr*>(&to), sizeof(to)) == 0)
	{
		sockaddr_in me = {};
		socklen_t size = sizeof(me);
		char ip[INET_ADDRSTRLEN] = "";
		if (getsockname(fd, reinterpret_cast<sockaddr*>(&me), &size) == 0 && me.sin_addr.s_addr != htonl(INADDR_ANY) &&
			inet_ntop(AF_INET, &me.sin_addr, ip, sizeof(ip)))
			out = ip;
	}
	close(fd);
	return out;
}

FrameResult RunFrame()
{
	if (!g.loaded)
		return FrameResult::Stopped;
	fe::Settings& cfg = fe::Config();
	ra::Pump(); // 2.4.0: RetroAchievements' answers that came, handed to rc_client (on this thread)

	// -- hot keys (player 1)
	ps5input::Poll();
	const uint32_t raw = ps5input::Pad(0).raw_buttons;
	if (g.wait_release)
	{
		g.wait_release = (raw & (SCE_PAD_BUTTON_L3 | SCE_PAD_BUTTON_R3 | SCE_PAD_BUTTON_CROSS | SCE_PAD_BUTTON_CIRCLE)) != 0;
		g.prev_p1 = raw;
	}
	const uint32_t pressed = raw & ~g.prev_p1;
	g.prev_p1 = raw;
	const uint32_t menu_combo = SCE_PAD_BUTTON_L3 | SCE_PAD_BUTTON_R3;
	if ((raw & menu_combo) == menu_combo && (pressed & menu_combo))
	{
		if (g_net.armed)
			Net().Pause(true); // 2.3.0: every console waits while this one is in its pause menu
		RewindSettle(); // 2.4.0: before the menu's state save or load
		return FrameResult::OpenMenu;
	}

	const bool l2 = (raw & SCE_PAD_BUTTON_L2) != 0;
	const bool r2 = (raw & SCE_PAD_BUTTON_R2) != 0;
	// 2.3.0: not during netplay; 2.4.0: nor in RetroAchievements' hardcore mode
	const bool rewind_allowed = cfg.rewind && !g_net.armed && !ra::HardcoreActive();
	const bool want_rewind = rewind_allowed && l2 && r2;
	if (want_rewind != g.rewinding)
	{
		g.rewinding = want_rewind;
		OrbisLog("[emu] rewind %s (%zu snapshots, %zu MB)", want_rewind ? "on" : "off", g.rewind.size(),
			g.rewind_bytes >> 20);
	}
	if (cfg.rewind && l2 && r2 && (pressed & (SCE_PAD_BUTTON_L2 | SCE_PAD_BUTTON_R2)) && ra::HardcoreActive())
		Osd("Hardcore mode: rewind is off");
	if (!rewind_allowed && !g.rewind.empty() && !g_net.armed)
		RewindClear(); // 2.4.0: hardcore came: what was kept is let go (netplay clears it when it starts)
	// 2.4.0: a rewind that stops (before the state keys below: a state saved or loaded is after it)
	if (!g.rewinding)
		RewindSettle();
	if (l2 && !r2)
	{
		if (pressed & SCE_PAD_BUTTON_UP)
			SaveState(cfg.state_slot);
		else if (pressed & SCE_PAD_BUTTON_DOWN)
			LoadState(cfg.state_slot);
		else if (pressed & (SCE_PAD_BUTTON_LEFT | SCE_PAD_BUTTON_RIGHT))
		{
			cfg.state_slot = (pressed & SCE_PAD_BUTTON_RIGHT) ? cfg.state_slot % 10 + 1 : (cfg.state_slot + 8) % 10 + 1;
			Osd(Fmt(T(StateExists(cfg.state_slot) ? "State slot %d (used)" : "State slot %d (empty)"), cfg.state_slot));
			OrbisLog("[emu] state slot %d", cfg.state_slot);
			cfg.Save();
		}
	}
	const bool want_turbo = r2 && !l2 && !g_net.armed; // 2.3.0: every console runs at the same pace
	if (want_turbo != g.turbo)
	{
		g.turbo = want_turbo;
		OrbisLog("[emu] fast forward %s", want_turbo ? "on" : "off");
	}

	// -- emulate
	GENPLUS_STAGE(Emu, "retro_run");
	double core_ms = 0, present_ms = 0;
	g.ahead_now = 0; // (2.6.0: set by the frame that runs ahead)
	g.ahead_ms_now = 0;
	if (g_net.armed)
	{
		// 2.3.0: netplay: this console's players' pads to the session, which runs the frame (and maybe frames again)
		netplay::Pad local[netplay::kMaxPlayers] = {};
		for (int p = 0; p < g_net.local && p < ps5input::kMaxPads; p++)
			if (!(p == 0 && g.wait_release))
				local[p] = RetroPadBits(ps5input::Pad(p), p == 0 && l2);
		const double t0 = Now();
		const netplay::Result r = Net().Advance(local);
		core_ms = (Now() - t0) * 1000.0;
		NetCheck();
		if (r != netplay::Result::Ran)
			return NetWait();
		g_net.wait_since = 0;
		g_net.wait_logged = false;
		if (g.frames == 240 || g.frames % 3600 == 0)
		{
			const netplay::Status& st = Net().GetStatus();
			int ping = st.ping_ms;
			for (const netplay::Player& pl : st.players)
				ping = std::max(ping, pl.ping_ms);
			OrbisLog("[netplay] frame %u: %llu rollback(s), %llu replayed, %llu resync(s), %llu wait(s), ping %d ms",
				unsigned(st.frame), (unsigned long long)st.rollbacks, (unsigned long long)st.replayed,
				(unsigned long long)st.resyncs, (unsigned long long)g_net.waits, ping);
		}
	}
	else if (g.rewinding)
	{
		bool back = false;
		if (!g.rewind.empty())
		{
			const std::vector<uint8_t>& s = g.rewind.back();
			C().unserialize(s.data(), s.size());
			g.rewind_bytes -= s.size();
			g.rewind.pop_back();
			back = true;
			g.rewound = true;
		}
		g.mute = true;
		C().run();
		g.mute = false;
		g.in.clear();
		// 2.4.0: nothing left to go back to: the frame ran forward, and RetroAchievements sees it as any other -- after
		// starting over from where the rewind left the game, if it went back (no progress from frames run again)
		if (!back)
		{
			RewindSettle();
			ra::Frame();
		}
	}
	else
	{
		const int runs = g.turbo ? (cfg.ff_speed == 0 ? 8 : std::max(2, (cfg.ff_speed + 50) / 100)) : 1;
		const int ahead = AheadFrames(); // 2.6.0
		g.ahead_now = ahead;
		for (int i = 0; i < runs; i++)
		{
			g.mute = g.turbo;
			g.hide_picture = ahead > 0; // the real frame's picture: the one run ahead is shown instead
			const double t0 = Now();
			C().run();
			g.hide_picture = false;
			core_ms += (Now() - t0) * 1000.0;
			if (!g.turbo)
				g_perf.emu_frames += 1.0;
			g.frames++;
			g.fps_frames++;
			// 2.4.0: every emulated frame, shown or not (fast forward), goes through RetroAchievements
			ra::Frame();
			if (rewind_allowed && ++g.rewind_tick >= kRewindEvery)
			{
				g.rewind_tick = 0;
				RewindPush();
			}
			// 2.6.0: the frames ahead, after what reads the real frame (RetroAchievements, the rewind's snapshot)
			if (ahead > 0)
			{
				const double ta = Now();
				RunAhead(ahead);
				const double ms = (Now() - ta) * 1000.0;
				core_ms += ms;
				g.ahead_ms_now += ms;
			}
		}
		g.mute = false;
	}
	FlushAudio();

	// -- picture
	const double now = Now();
	if (now - g.fps_since >= 1.0)
	{
		g.fps_shown = g.fps_frames / (now - g.fps_since);
		g.fps_frames = 0;
		g.fps_since = now;
	}
	const bool pal = g.fps < 55.0;
	if (g.new_frame || (!g.osd.empty() && now < g.osd_until + 0.1) || cfg.show_fps || ra::OverlayBusy())
	{
		g.new_frame = false;
		const double t_pic = Now();
		fe::border::Reselect(BorderShape()); // a few comparisons: a new picture shape (rare) refits the border chosen at load
		ps5video::Rect r = DrawLast();
		ShowOverlays(&r);
		present_ms = (Now() - t_pic) * 1000.0; // the picture's preparation (a CPU shader included), not the vsync wait
		// 60 Hz games wait for the flip: the display paces them
		ps5video::Present(r.x, r.y, r.w, r.h, !pal && !g.turbo);
	}

	// -- pacing on the sound: 50 Hz games, or a ring filling up
	if (!g.turbo && !g.rewinding)
	{
		if (cfg.audio && ps5audio::Available())
		{
			// 50 Hz: the sound is the clock; 60 Hz: vsync is, and this only catches a display that doesn't block
			const int limit = pal ? kTargetQueued : kTargetQueued * 2;
			const double give_up = Now() + 0.1;
			while (ps5audio::Queued() > limit && Now() < give_up)
				usleep(1000);
		}
		else if (pal)
		{
			static double next = 0;
			if (next < now - 0.1)
				next = now;
			next += 1.0 / g.fps;
			if (next > Now())
				usleep(useconds_t((next - Now()) * 1e6));
		}
	}

	// -- a cheat file changed while the game runs (one stat a second): its cheats replace the running ones
	fe::cheats::Frame();

	// -- battery save, every 3 s when it changed; the log, now and then
	if (now >= g.next_sram_check)
	{
		g.next_sram_check = now + 3.0;
		SaveSram(false);
		SaveBram();
	}
	// a GPU shader that could not be built (2.2.2): said once; the plain picture until another shader is picked (2.2.1
	// built it again at once, every frame: "Preparing the shader..." stayed on screen for good)
	{
		if (cfg.shader != g.shader_seen || ps5video::ShaderBuilding())
		{
			g.shader_seen = cfg.shader;
			g.shader_failed = -1; // another shader picked, or one being built (tried again): not failed for now
		}
		const int failed = ps5video::TakeShaderFailed();
		if (failed > 0)
		{
			g.shader_failed = failed; // (the plain picture's time isn't that shader's: no "too heavy" for it)
			ps5video::InvalidateFrame(); // a shader that drew a bezel of its own: the picture placed again, in its border
			Osd(Fmt(T("%s could not be set up: the picture without a shader (Settings, Shader)"),
				ps5video::ShaderName(failed)));
		}
	}
	// a GPU shader being compiled (the first time only: then it comes from the pipeline cache): the plain picture
	// meanwhile, without a word on the screen (2.2.2, the user's choice: 2.0 to 2.2.1 said "Preparing the shader...")
	if (ps5video::ShaderBuilding())
	{
		g.next_shader_check = now + 2.0; // the plain picture's time is not the shader's
		ps5video::TakeShaderMs();
	}
	if (now >= g.next_shader_check)
	{
		// the shader's time per frame, every 2 s; when the game also runs slow, say once which setting helps
		g.next_shader_check = now + 2.0;
		const double ms = ps5video::TakeShaderMs();
		g.last_shader_ms = ms;
		if (ms > 0)
		{
			g.shader_ms_sum += ms;
			g.shader_ms_n++;
		}
		const double budget = 1000.0 / std::max(50.0, g.fps);
		if (!g.shader_warned && !g.turbo && !g.rewinding && cfg.shader != 0 && cfg.shader != g.shader_failed &&
			ms > budget * 0.6 && g.fps_shown > 0 && g.fps_shown < g.fps * 0.95)
		{
			g.shader_warned = true;
			OrbisLog("[emu] the shader %s takes %.1f ms a frame and the game runs at %.1f fps: suggested a lighter one",
				ps5video::ShaderName(cfg.shader), ms, g.fps_shown);
			Osd(Fmt(T("%s is too heavy here: choose a lighter shader (Settings, Shader)"), ps5video::ShaderName(cfg.shader)));
		}
	}
	if (now >= g.next_stats)
	{
		g.stats_reports++;
		g.next_stats = now + (g.stats_reports < 3 ? 5.0 : 60.0);
		const double shader_ms = g.shader_ms_n ? g.shader_ms_sum / g.shader_ms_n : 0.0;
		g.shader_ms_sum = 0;
		g.shader_ms_n = 0;
		const double rate = g.adj_n ? g.adj_sum / double(g.adj_n) : 1.0;
		OrbisLog("[emu] frame %llu, %.1f fps, audio queued %d (%.0f ms; %.0f-%.0f ms), rate x%.4f (%.4f-%.4f), "
				 "underruns %llu, shader %.1f ms",
			(unsigned long long)g.frames, g.fps_shown, ps5audio::Queued(), ps5audio::Queued() * 1000.0 / ps5audio::kRate,
			g.adj_n ? g.queued_min * 1000.0 / ps5audio::kRate : 0.0, g.adj_n ? g.queued_max * 1000.0 / ps5audio::kRate : 0.0,
			rate, g.adj_n ? g.adj_min : 1.0, g.adj_n ? g.adj_max : 1.0, (unsigned long long)ps5audio::Underruns(), shader_ms);
		g.adj_sum = 0;
		g.adj_n = 0;
		g.adj_min = 2;
		g.adj_max = 0;
		g.queued_min = 1 << 30;
		g.queued_max = 0;
	}
	PerfFrame(core_ms, present_ms, g.last_shader_ms);
	AheadGuard(g.ahead_now, core_ms + present_ms, g.ahead_ms_now); // 2.6.0
	return FrameResult::Continue;
}
} // namespace emu

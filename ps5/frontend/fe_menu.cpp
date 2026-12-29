// Genesis Plus GX PS5 frontend: the menus.
//
// Everything is drawn on the CPU into the 1920x1080 surface (fe_text: Roboto + PromptFont) and shown with
// ps5video::Present, which waits for vsync, so the menus run at 60 Hz.
//
// SPDX-License-Identifier: MIT

#include "fe_menu.h"

#include "fe_cheats.h"
#include "fe_emu.h"
#include "fe_i18n.h"
#include "fe_publicip.h"
#include "fe_osk.h"
#include "fe_ra.h"
#include "fe_coverworker.h"
#include "fe_settings.h"
#include "fe_shelf.h"
#include "fe_text.h"

#include "OrbisPaths.h"
#include "ProsperoJailbreak.h"
#include "ProsperoUpdate.h"
#include "ProsperoCrt.h"
#include "ProsperoGpu.h"
#include "ProsperoInput.h"
#include "ProsperoSce.h"
#include "ProsperoVideo.h"

#include "netfs.h"

#include <algorithm>
#include <cmath>
#include <cstdarg>
#include <cstdio>
#include <cstring>
#include <ctime>
#include <unistd.h>
#include <vector>

namespace fe
{
namespace
{
using ps5video::Rgb;

// printf into a std::string (the translated formats)
std::string Fmt(const char* fmt, ...) __attribute__((format(printf, 1, 2)));
std::string Fmt(const char* fmt, ...)
{
	char buf[512];
	va_list ap;
	va_start(ap, fmt);
	vsnprintf(buf, sizeof(buf), fmt, ap);
	va_end(ap);
	return buf;
}
constexpr int W = ps5video::kWidth;
constexpr int H = ps5video::kHeight;

const uint32_t kBg = Rgb(14, 14, 28);
const uint32_t kPanel = Rgb(26, 24, 48);
const uint32_t kAccent = Rgb(150, 125, 255);
const uint32_t kSel = Rgb(78, 62, 170);
const uint32_t kText = Rgb(235, 235, 245);
const uint32_t kDim = Rgb(150, 150, 175);
const uint32_t kGood = Rgb(120, 230, 150); // 2.3.0: the Netplay screen's messages (fe_ui.h's colours)
const uint32_t kBad = Rgb(255, 130, 130);

double Now()
{
	timespec ts = {};
	clock_gettime(CLOCK_MONOTONIC, &ts);
	return ts.tv_sec + ts.tv_nsec / 1e9;
}

// ---- input with key repeat ---------------------------------------------------------------------------
struct Nav
{
	bool up = false, down = false, left = false, right = false;
	bool ok = false, back = false, options = false, menu = false;
};

class NavReader
{
public:
	NavReader()
	{
		ps5input::Poll();
		m_prev = ps5input::Pad(0).buttons; // buttons still held from before don't count
	}
	Nav Read()
	{
		ps5input::Poll();
		const uint32_t cur = ps5input::Pad(0).buttons;
		const uint32_t down = cur & ~m_prev;
		m_prev = cur;
		const double now = Now();
		Nav n;
		n.up = Repeat(cur, down, SCE_PAD_BUTTON_UP, now, 0);
		n.down = Repeat(cur, down, SCE_PAD_BUTTON_DOWN, now, 1);
		n.left = Repeat(cur, down, SCE_PAD_BUTTON_LEFT, now, 2);
		n.right = Repeat(cur, down, SCE_PAD_BUTTON_RIGHT, now, 3);
		n.ok = down & SCE_PAD_BUTTON_CROSS;
		n.back = down & SCE_PAD_BUTTON_CIRCLE;
		n.options = down & SCE_PAD_BUTTON_OPTIONS;
		const uint32_t combo = SCE_PAD_BUTTON_L3 | SCE_PAD_BUTTON_R3;
		n.menu = (cur & combo) == combo && (down & combo);
		return n;
	}

private:
	bool Repeat(uint32_t cur, uint32_t down, uint32_t bit, double now, int i)
	{
		if (down & bit)
		{
			m_next[i] = now + 0.40;
			return true;
		}
		if ((cur & bit) && now >= m_next[i])
		{
			m_next[i] = now + 0.07;
			return true;
		}
		return false;
	}
	uint32_t m_prev = 0;
	double m_next[4] = {};
};

void Present()
{
	ps5video::Present(0, 0, 0, 0, true);
	emu::NetplayPoll(); // 2.3.0: the other consoles of a netplay session keep being answered
	ra::Pump();         // 2.4.0: the RetroAchievements answers, on every menu screen
}

void Header(const char* subtitle)
{
	ps5video::FillRect(0, 0, W, H, kBg);
	ps5video::FillRect(0, 0, W, 150, kPanel);
	ps5video::FillRect(0, 150, W, 4, kAccent);
	DrawText(80, 34, "Genesis Plus GX PS5", 6, kAccent);
	const char* ver = "Genesis Plus GX " GENPLUS_CORE_VERSION " - PS5 " GENPLUS_PS5_VERSION;
	DrawText(W - 80 - TextWidth(ver, 2), 40, ver, 2, kDim);
	if (subtitle && *subtitle)
		DrawText(84, 104, FitText(T(subtitle), 3, W - 168).c_str(), 3, kDim);
}

void Footer(const std::string& help)
{
	ps5video::FillRect(0, H - 80, W, 80, kPanel);
	DrawText(80, H - 60, help.c_str(), 3, kDim);
}

// A box of label/value rows (pause menu, settings); a row with header=true is a section title.
struct Row
{
	std::string label;
	std::string value; // "" = an action
	bool enabled = true;
	bool header = false;
	bool raw = false; // the label is a name (a cheat's), shown as it is, not translated
	bool raw_value = false; // 2.3.0: the value is shown as it is (an address, a text already translated)
	bool plain = false;     // 2.3.0: the value only informs: no < > around it when selected (the Netplay screen's status)
};

void DrawOptionBox(const std::string& title, const std::vector<Row>& rows, int sel, bool over_game)
{
	const int scale = 3;
	const int row_h = 46;
	const int visible = std::min(int(rows.size()), 16);
	const int bw = 1180;
	const int bh = 120 + visible * row_h + 30;
	const int bx = (W - bw) / 2;
	const int by = std::max(20, (H - bh) / 2);
	int top = 0;
	if (int(rows.size()) > visible)
		top = std::max(0, std::min(int(rows.size()) - visible, sel - visible / 2));
	if (!over_game)
		ps5video::FillRect(bx - 4, by - 4, bw + 8, bh + 8, kAccent);
	ps5video::FillRect(bx, by, bw, bh, kPanel);
	ps5video::FillRect(bx, by + 86, bw, 3, kAccent);
	DrawText(bx + 40, by + 24, FitText(T(title.c_str()), 5, bw - 80).c_str(), 5, kAccent);
	for (int i = 0; i < visible; i++)
	{
		const Row& row = rows[size_t(top + i)];
		const int y = by + 110 + i * row_h;
		if (row.header)
		{
			DrawText(bx + 40, y + 6, T(row.label.c_str()), 2, kAccent);
			ps5video::FillRect(bx + 40, y + 34, bw - 80, 1, kSel);
			continue;
		}
		if (top + i == sel)
			ps5video::FillRect(bx + 16, y - 6, bw - 32, row_h, kSel);
		const uint32_t col = row.enabled ? kText : kDim;
		DrawText(bx + 40, y, FitText(row.raw ? row.label.c_str() : T(row.label.c_str()), scale, bw * 3 / 5).c_str(), scale,
			col);
		if (!row.value.empty())
		{
			const std::string tv = FitText(row.raw_value ? row.value : T(row.value.c_str()), scale, bw / 2 - 60); // a long preset path
			const std::string v = (top + i == sel && !row.plain ? "< " + tv + " >" : tv);
			DrawText(bx + bw - 40 - TextWidth(v.c_str(), scale), y, v.c_str(), scale, top + i == sel ? kText : kAccent);
		}
	}
	if (int(rows.size()) > visible)
	{
		const int track = visible * row_h;
		const int thumb = std::max(30, track * visible / int(rows.size()));
		const int ty = by + 104 + (track - thumb) * top / std::max(1, int(rows.size()) - visible);
		ps5video::FillRect(bx + bw - 12, ty, 6, thumb, kAccent);
	}
}

int Step(int sel, int dir, const std::vector<Row>& rows)
{
	const int n = int(rows.size());
	for (int i = 0; i < n; i++)
	{
		sel = (sel + dir + n) % n;
		if (!rows[size_t(sel)].header)
			return sel;
	}
	return sel;
}

const char* OnOff(bool b)
{
	return b ? "On" : "Off";
}

// ---- settings ----------------------------------------------------------------------------------------
enum SettingRow
{
	H_VIDEO,
	S_SHADER,
	S_SHADERPARAMS, // GPU only: the shader's parameters, a screen of their own
	S_SCALE,
	S_ASPECT,
	S_BORDER, // the art around the picture (fe_border.h)
	S_NTSC,
	S_BORDERS,
	S_SMOOTH,
	S_SCANLINES,
	S_GGLCD,
	S_FPS,
	H_AUDIO,
	S_AUDIO,
	S_VOLUME,
	S_FMCHIP,
	S_LOWPASS,
	H_EMU,
	S_FF,
	S_REWIND,
	S_RUNAHEAD, // 2.6.0
	S_REGION,
	S_SPRITES,
	S_ADDON,
	H_CONTROLS,
	S_PADTYPE,
	S_MULTITAP,
	S_BTN_FIRST,
	S_BTN_LAST = S_BTN_FIRST + emu::kConsoleButtonCount - 1,
	S_BTN_DEFAULT,
	H_LIBRARY,
	S_COVERS,
	S_NETWORK, // Network shares: a screen of its own (fe_netscreen.cpp); not over a game (its files may be on a share)
	S_BORDERS_ALL, // Download all borders (an action)
	H_SYSTEM,
	S_RA, // 2.4.0: RetroAchievements, a screen of its own (fe_ramenu.cpp)
	S_LANGUAGE,
	S_RENDERER,
	S_PERFLOG,
	S_DEBUGLOGS,
	S_UPDATES,
	S_COUNT
};

const int kFfSteps[] = {150, 200, 300, 400, 500, 1000, 0};
constexpr int kFfCount = int(sizeof(kFfSteps) / sizeof(kFfSteps[0]));

// ---- updates (ProsperoUpdate.h): the helper checks, downloads and installs; this screen shows it ----------------
struct UpdateView
{
	update::Status st;
	bool helper = false;
	double polled = -1;
};
UpdateView g_upd;

void PollUpdate(bool force)
{
	if (!force && Now() - g_upd.polled < 0.5)
		return;
	g_upd.polled = Now();
	std::string reply;
	g_upd.helper = jailbreak::UpdateRequest("status", reply) && update::Decode(reply, g_upd.st);
}

std::string UpdateValue()
{
	char buf[96];
	if (!g_upd.helper)
		return "Needs the helper";
	const update::Status& st = g_upd.st;
	switch (st.phase)
	{
		case update::Phase::Checking: return "Checking...";
		case update::Phase::UpToDate: return "Up to date";
		case update::Phase::Available:
			snprintf(buf, sizeof(buf), T("Install %s (%.1f MB)"), st.latest.c_str(), st.size / 1048576.0);
			return buf;
		case update::Phase::Downloading:
			snprintf(buf, sizeof(buf), T("Downloading %d%%"), st.total ? int(st.done * 100 / st.total) : 0);
			return buf;
		case update::Phase::Installing:
			snprintf(buf, sizeof(buf), T("Installing %d/%d"), int(st.done), int(st.total));
			return buf;
		case update::Phase::Done: return "Installed: restart";
		case update::Phase::Failed: return "Failed: try again";
		default: return "Check now";
	}
}

void UpdateAction()
{
	std::string reply;
	switch (g_upd.st.phase)
	{
		case update::Phase::Available: jailbreak::UpdateRequest("install", reply); break;
		case update::Phase::Checking:
		case update::Phase::Downloading:
		case update::Phase::Installing: break;
		case update::Phase::Done:
		{
			// the new build, opened in this one's place
			const char* path = "/data/homebrew/" GENPLUS_TITLE_ID "/eboot.bin";
			OrbisLog("[update] restarting %s", path);
			Config().Save();
			OrbisLogClose();
			const int rc = sceSystemServiceLoadExec(path, nullptr);
			if (rc == 0)
				for (int i = 0; i < 100; i++)
					usleep(100 * 1000);
			OrbisLogOpen("boot-after-update");
			OrbisLog("[update] sceSystemServiceLoadExec(%s) -> %x: close the app and open it again", path, unsigned(rc));
			break;
		}
		default: jailbreak::UpdateRequest("check", reply); break;
	}
	PollUpdate(true);
}

// The Network shares row: how many shares are set up, and how many of them are connected.
std::string NetworkSummary()
{
	const std::vector<NetfsShareInfo> shares = netfs_shares();
	if (shares.empty())
		return "None";
	int ready = 0;
	for (const NetfsShareInfo& i : shares)
		ready += i.state == NetfsState::Ready;
	return Fmt(T("%d of %d connected"), ready, int(shares.size()));
}

// Settings::border: nothing, the game's own art from /data/genplus/borders (else a default, else the built-in frame), or the
// default frame only.
const char* BorderName(int b)
{
	switch (b)
	{
		case 1: return "Auto";
		case 2: return "Default frame";
		default: return "Off";
	}
}

// The Download all borders row: what the helper is doing (borders/progress.txt), or what the last press asked for.
struct BorderAsk
{
	double at = -1000;
	int queued = 0;
} g_border_ask;

std::string BorderDownloadValue()
{
	const CoverProgress p = ReadBorderProgress();
	const double age = Now() - g_border_ask.at;
	if (p.valid && p.left > 0)
		return Fmt(T("%d left"), int(p.left));
	if (age < 6.0)
		return g_border_ask.queued > 0 ? Fmt(T("%d queued"), g_border_ask.queued) : std::string("Nothing to fetch");
	if (g_border_ask.queued > 0 && !p.valid && age < 120.0)
		return "Waiting for the helper";
	if (p.valid && p.fetched > 0)
		return Fmt(T("%d fetched"), int(p.fetched));
	return "";
}

Row SettingRowFor(int s)
{
	const Settings& c = Config();
	char buf[48];
	switch (s)
	{
		case H_VIDEO: return {"VIDEO", "", true, true};
		case S_SHADER: return {ps5video::GpuActive() ? "Shader (GPU)" : "Shader", ps5video::ShaderName(std::min(c.shader, ps5video::ShaderCount() - 1))};
		case S_SHADERPARAMS:
		{
			const int n = c.shader > 0 ? ps5gpu::ShaderParamCount(c.shader) : 0;
			if (n == 0)
				return {"Shader parameters", c.shader > 0 ? "None" : "(shader Off)", false};
			return {"Shader parameters", Fmt(T("%d to adjust"), n)};
		}
		case S_SCALE: return {"Screen size", ps5video::ScaleName(ps5video::Scale(c.scale))};
		case S_ASPECT: return {"Aspect ratio", emu::kAspects[c.aspect % emu::kAspectCount].name};
		case S_BORDER: return {"Border", BorderName(c.border)};
		case S_NTSC: return {"NTSC filter (Blargg)", emu::kNtscFilters[c.ntsc % emu::kNtscFilterCount].name};
		case S_BORDERS: return {"Show the borders (overscan)", emu::kBorders[c.borders % emu::kBorderCount].name};
		case S_SMOOTH: return {"Smooth picture", c.shader ? "(shader)" : OnOff(c.smooth), c.shader == 0};
		case S_SCANLINES: return {"Scanlines (CRT effect)", c.shader ? "(shader)" : OnOff(c.scanlines), c.shader == 0};
		case S_GGLCD: return {"Game Gear LCD ghosting", OnOff(c.gg_lcd)};
		case S_FPS: return {"Show FPS", OnOff(c.show_fps)};
		case H_AUDIO: return {"AUDIO", "", true, true};
		case S_AUDIO: return {"Sound", OnOff(c.audio)};
		case S_VOLUME: snprintf(buf, sizeof(buf), "%d%%", c.volume); return {"Volume", buf};
		case S_FMCHIP: return {"FM sound chip", emu::kFmChips[c.fm_chip % emu::kFmChipCount].name};
		case S_LOWPASS: return {"Low-pass filter", OnOff(c.lowpass)};
		case H_EMU: return {"EMULATION", "", true, true};
		case S_FF:
			if (c.ff_speed == 0)
				return {"Fast forward speed (hold R2)", "Unlimited"};
			snprintf(buf, sizeof(buf), "%d%%", c.ff_speed);
			return {"Fast forward speed (hold R2)", buf};
		case S_REWIND:
			// 2.4.0: RetroAchievements' hardcore mode turns it off (the setting is kept)
			if (c.rewind && ra::HardcoreActive())
				return {"Rewind (hold L2 + R2)", "Off (hardcore mode)"};
			return {"Rewind (hold L2 + R2)", OnOff(c.rewind)};
		case S_RUNAHEAD:
		{
			// 2.6.0: netplay runs frames again its own way (it has the session's pads)
			static const char* const kAhead[] = {"Off", "1 frame", "2 frames", "3 frames"};
			const char* value = kAhead[std::max(0, std::min(fe::Settings::kRunAheadMax, c.runahead))];
			if (c.runahead && emu::NetplayActive())
				value = "Off during netplay";
			else if (c.runahead > emu::RunAheadLimit()) // too heavy for this game, or its state can't be kept
			{
				static const char* const kLowered[] = {"Off for this game", "Lowered to 1 frame", "Lowered to 2 frames"};
				value = kLowered[std::max(0, std::min(2, emu::RunAheadLimit()))];
			}
			return {"Run-ahead (less input lag)", value};
		}
		case S_REGION:
			// 2.4.0: Europe (PAL) is not allowed in hardcore: the game runs as Auto until it is loaded again
			// (emu::RegionPalRefused), whether hardcore still applies or not
			if (emu::RegionPalRefused())
				return {"Console region", ra::HardcoreActive() ? "Auto (hardcore mode)" : "Auto (until the game is loaded again)"};
			return {"Console region", emu::kRegions[c.region % emu::kRegionCount].name};
		case S_SPRITES: return {"Remove the sprite limit", OnOff(c.no_sprite_limit)};
		case S_ADDON: return {"CD add-on (MD+ / MSU-MD)", emu::kAddOns[c.add_on % emu::kAddOnCount].name};
		case H_CONTROLS: return {"CONTROLS (Mega Drive pad button  ->  PS5 button)", "", true, true};
		case S_PADTYPE: return {"Mega Drive / Sega CD pad", emu::kPadTypes[c.pad_type % emu::kPadTypeCount].name};
		case S_MULTITAP: return {"4-player adapter", emu::kMultitaps[c.multitap % emu::kMultitapCount].name};
		case S_BTN_DEFAULT: return {"Default button layout", ""};
		case H_LIBRARY: return {"LIBRARY", "", true, true};
		case S_COVERS: return {"Download covers", OnOff(c.covers_download)};
		case S_NETWORK: return {"Network shares", NetworkSummary()};
		case S_BORDERS_ALL: return {"Download all borders", BorderDownloadValue()};
		case H_SYSTEM: return {"SYSTEM", "", true, true};
		case S_RA:
		{
			Row r = {"RetroAchievements", RetroAchievementsValue()};
			r.raw_value = true; // a user name, translated already
			return r;
		}
		case S_LANGUAGE: return {"Language", LanguageName(c.language)};
		case S_RENDERER:
		{
			// takes effect at the next start; the value says so while it differs from the one running
			const char* want = c.renderer ? "GPU" : "CPU";
			if (bool(c.renderer) != ps5video::GpuActive())
				return {"Renderer", Fmt(T("%s (after a restart)"), want)};
			return {"Renderer", want};
		}
		case S_PERFLOG: return {"Performance log", OnOff(c.perf_log)};
		case S_DEBUGLOGS: return {"Debug logs", OnOff(c.debug_logs)};
		case S_UPDATES: return {Fmt(T("Updates (this is %s)"), GENPLUS_PS5_VERSION), UpdateValue()};
		default:
			if (s >= S_BTN_FIRST && s <= S_BTN_LAST)
			{
				const int i = s - S_BTN_FIRST;
				const int b = c.buttons[i];
				return {Fmt(T("Button %s"), T(emu::kConsoleButtons[i].name)),
					emu::kPs5Buttons[b >= 0 && b < emu::kPs5ButtonCount ? b : emu::kPs5ButtonCount - 1].name};
			}
			return {"", ""};
	}
}

int Cycle(int v, int dir, int n)
{
	return ((v + dir) % n + n) % n;
}

void ChangeSetting(int s, int dir)
{
	Settings& c = Config();
	switch (s)
	{
		case S_SHADER: c.shader = Cycle(std::min(c.shader, ps5video::ShaderCount() - 1), dir, ps5video::ShaderCount()); break;
		case S_SCALE: c.scale = Cycle(c.scale, dir, int(ps5video::Scale::Count)); break;
		case S_ASPECT: c.aspect = Cycle(c.aspect, dir, emu::kAspectCount); break;
		case S_BORDER: c.border = Cycle(c.border, dir, 3); break;
		case S_NTSC: c.ntsc = Cycle(c.ntsc, dir, emu::kNtscFilterCount); break;
		case S_BORDERS: c.borders = Cycle(c.borders, dir, emu::kBorderCount); break;
		case S_SMOOTH: c.smooth = !c.smooth; break;
		case S_SCANLINES: c.scanlines = !c.scanlines; break;
		case S_GGLCD: c.gg_lcd = !c.gg_lcd; break;
		case S_FPS: c.show_fps = !c.show_fps; break;
		case S_AUDIO: c.audio = !c.audio; break;
		case S_VOLUME: c.volume = std::max(0, std::min(100, c.volume + dir * 10)); break;
		case S_FMCHIP: c.fm_chip = Cycle(c.fm_chip, dir, emu::kFmChipCount); break;
		case S_LOWPASS: c.lowpass = !c.lowpass; break;
		case S_FF:
		{
			int i = 0;
			while (i < kFfCount - 1 && kFfSteps[i] != c.ff_speed)
				i++;
			c.ff_speed = kFfSteps[Cycle(i, dir, kFfCount)];
			break;
		}
		case S_REWIND: c.rewind = !c.rewind; break;
		case S_RUNAHEAD: c.runahead = Cycle(c.runahead, dir, fe::Settings::kRunAheadMax + 1); break;
		case S_REGION: c.region = Cycle(c.region, dir, emu::kRegionCount); break;
		case S_SPRITES: c.no_sprite_limit = !c.no_sprite_limit; break;
		case S_ADDON: c.add_on = Cycle(c.add_on, dir, emu::kAddOnCount); break;
		case S_COVERS: c.covers_download = !c.covers_download; break;
		case S_LANGUAGE: c.language = Cycle(c.language, dir, int(Language::Count)); break;
		case S_RENDERER: c.renderer = c.renderer ? 0 : 1; break;
		case S_PERFLOG: c.perf_log = !c.perf_log; break;
		case S_DEBUGLOGS:
			c.debug_logs = !c.debug_logs;
			OrbisLogSetEnabled(c.debug_logs); // at once: the line saying so is the last (or first) one written
			break;
		case S_PADTYPE: c.pad_type = Cycle(c.pad_type, dir, emu::kPadTypeCount); break;
		case S_MULTITAP: c.multitap = Cycle(c.multitap, dir, emu::kMultitapCount); break;
		case S_BTN_DEFAULT: c.DefaultButtons(); break;
		default:
			if (s >= S_BTN_FIRST && s <= S_BTN_LAST)
			{
				int& b = c.buttons[s - S_BTN_FIRST];
				b = Cycle(b, dir, emu::kPs5ButtonCount);
			}
			break;
	}
	emu::ApplySettings();
}

// The rows shown, and which setting each one is (`ids`; S_COUNT is Back): Shader parameters only with the GPU.
std::vector<Row> SettingRows(std::vector<int>& ids)
{
	std::vector<Row> rows;
	ids.clear();
	for (int s = 0; s < S_COUNT; s++)
	{
		if (s == S_SHADERPARAMS && !ps5video::GpuActive())
			continue;
		if (s == S_NETWORK && emu::GameLoaded())
			continue; // changing the shares reconnects them: not while a game may be reading from one
		rows.push_back(SettingRowFor(s));
		ids.push_back(s);
	}
	rows.push_back({"Back", ""});
	ids.push_back(S_COUNT);
	return rows;
}

void Background(bool over_game)
{
	if (over_game)
	{
		// the paused game, darkened, under the box
		ps5video::FillRect(0, 0, W, H, Rgb(0, 0, 0));
		emu::RedrawLastFrame();
		ps5video::DarkenRect(0, 0, W, H);
		ps5video::DarkenRect(0, 0, W, H);
	}
	else
		Header("Settings");
}

void ShaderParamsScreen(bool over_game);

void SettingsScreen(bool over_game)
{
	NavReader nav;
	std::vector<int> ids;
	int sel = 1; // Shader (row 0 is the VIDEO title)
	for (;;)
	{
		PollUpdate(false);
		const std::vector<Row> rows = SettingRows(ids);
		const int id = ids[size_t(std::min(sel, int(ids.size()) - 1))];
		Background(over_game);
		DrawOptionBox(GameHasOwnSettings() ? Fmt(T("Settings: %s"), emu::GameName().c_str()) : std::string("Settings"), rows, sel, over_game);
		if (id == S_UPDATES && g_upd.st.phase == update::Phase::Failed && !g_upd.st.error.empty())
			DrawText(80, H - 130, FitText(g_upd.st.error, 2, W - 160).c_str(), 2, kAccent);
		else if (id == S_UPDATES && !g_upd.helper)
			DrawText(80, H - 130, T("Updates are downloaded by the helper: send the payload, then open Settings again."), 2, kDim);
		if (!over_game)
			Footer(std::string(icon::Cross) + " " + T("Change") + "     " + icon::DpadLeftRight + " " + T("Adjust") + "     " + icon::Circle + " " + T("Back"));
		Present();
		const Nav n = nav.Read();
		if (n.up)
			sel = Step(sel, -1, rows);
		if (n.down)
			sel = Step(sel, 1, rows);
		if (id == S_UPDATES)
		{
			if (n.ok)
				UpdateAction();
		}
		else if (id == S_NETWORK)
		{
			if (n.ok)
			{
				NetworkMenu();
				nav = NavReader();
			}
		}
		else if (id == S_RA)
		{
			if (n.ok)
			{
				RetroAchievementsMenu();
				nav = NavReader();
			}
		}
		else if (id == S_BORDERS_ALL)
		{
			if (n.ok)
			{
				g_border_ask.queued = DownloadBorders();
				g_border_ask.at = Now();
			}
		}
		else if (id == S_SHADERPARAMS)
		{
			if (n.ok && rows[size_t(sel)].enabled)
			{
				ShaderParamsScreen(over_game);
				nav = NavReader();
			}
		}
		else if (id < S_COUNT && (n.left || n.right || n.ok))
			ChangeSetting(id, n.left ? -1 : 1);
		if (n.back || n.options || n.menu || (n.ok && id == S_COUNT))
		{
			Config().Save();
			return;
		}
	}
}

// Settings -> Shader parameters (GPU): the picked shader's #pragma parameter values, changed live with Left/Right
// (Cross puts one back to its default; the last row puts them all back). Kept in shader-params.ini on leaving.
std::string ParamValue(const ps5gpu::ParamInfo& p)
{
	char buf[32];
	const bool whole = p.step >= 1.0f && std::floor(p.value) == p.value;
	snprintf(buf, sizeof(buf), whole ? "%.0f" : (p.step >= 0.1f ? "%.1f" : (p.step >= 0.01f ? "%.2f" : "%.3f")), double(p.value));
	return buf;
}

void ShaderParamsScreen(bool over_game)
{
	const int shader = Config().shader;
	NavReader nav;
	int sel = 0;
	for (;;)
	{
		const int n = ps5gpu::ShaderParamCount(shader);
		std::vector<Row> rows;
		std::vector<ps5gpu::ParamInfo> info(static_cast<size_t>(std::max(0, n)));
		for (int i = 0; i < n; i++)
		{
			ps5gpu::ShaderParam(shader, i, &info[size_t(i)]);
			const ps5gpu::ParamInfo& p = info[size_t(i)];
			// a parameter that is only a title in the shader (min == max) is shown as one
			if (p.min == p.max)
				rows.push_back({p.desc && *p.desc ? p.desc : p.name, "", true, true});
			else
				rows.push_back({p.desc && *p.desc ? p.desc : p.name, ParamValue(p) + (p.value != p.def ? " *" : "")});
		}
		rows.push_back({"Put them all back to the shader's own", ""});
		rows.push_back({"Back", ""});
		if (rows[size_t(sel)].header)
			sel = Step(sel, 1, rows);
		Background(over_game);
		DrawOptionBox(Fmt(T("Shader parameters: %s"), ps5video::ShaderName(shader)), rows, sel, over_game);
		if (sel < n)
			DrawText(80, H - 130, FitText(Fmt(T("%s  (default %s, from %s to %s)"), info[size_t(sel)].name,
				ParamValue({nullptr, nullptr, 0, 0, 0, info[size_t(sel)].step, info[size_t(sel)].def}).c_str(),
				ParamValue({nullptr, nullptr, 0, 0, 0, info[size_t(sel)].step, info[size_t(sel)].min}).c_str(),
				ParamValue({nullptr, nullptr, 0, 0, 0, info[size_t(sel)].step, info[size_t(sel)].max}).c_str()), 2, W - 160).c_str(), 2, kDim);
		if (!over_game)
			Footer(std::string(icon::DpadLeftRight) + " " + T("Adjust") + "     " + icon::Cross + " " + T("Default") + "     " + icon::Circle + " " + T("Back"));
		Present();
		const Nav nv = nav.Read();
		if (nv.up)
			sel = Step(sel, -1, rows);
		if (nv.down)
			sel = Step(sel, 1, rows);
		if (sel < n)
		{
			const ps5gpu::ParamInfo& p = info[size_t(sel)];
			const float step = p.step > 0 ? p.step : (p.max - p.min) / 100.0f;
			if (nv.left || nv.right)
			{
				float v = p.value + (nv.left ? -step : step);
				v = std::round((v - p.min) / step) * step + p.min; // on the shader's own steps
				v = std::max(p.min, std::min(p.max, v));
				ps5gpu::SetShaderParam(shader, p.name, v);
			}
			else if (nv.ok)
				ps5gpu::SetShaderParam(shader, p.name, p.def);
		}
		else if (nv.ok && sel == n)
			ps5gpu::ResetShaderParams(shader);
		if (nv.back || nv.options || nv.menu || (nv.ok && sel == n + 1))
		{
			if (!ps5gpu::SaveShaderParams())
				emu::Osd("Could not save the shader parameters");
			return;
		}
	}
}

// Word wrap into lines that fit max_px at `scale`.
std::vector<std::string> Wrap(const std::string& text, int scale, int max_px)
{
	std::vector<std::string> lines;
	std::string cur;
	size_t pos = 0;
	while (pos <= text.size())
	{
		size_t sp = text.find(' ', pos);
		if (sp == std::string::npos)
			sp = text.size();
		const std::string word = text.substr(pos, sp - pos);
		const std::string tryline = cur.empty() ? word : cur + " " + word;
		if (!cur.empty() && TextWidth(tryline.c_str(), scale) > max_px)
		{
			lines.push_back(cur);
			cur = word;
		}
		else
			cur = tryline;
		pos = sp + 1;
	}
	if (!cur.empty())
		lines.push_back(cur);
	return lines;
}
// The cheat manager (Snes9x PS5's, by thatboialex): the game's cheats, read by fe::cheats when the game started and
// again whenever its cheat file changes (a code added over FTP shows up here by itself). A scrolled list: libretro's
// files can hold hundreds of cheats.
void CheatMenu()
{
	NavReader nav;
	uint32_t prev = ps5input::Pad(0).buttons; // buttons still held from the pause menu don't count
	int sel = 0;
	int top = 0;
	constexpr int kVisible = 14;
	bool first = true;
	for (;;)
	{
		cheats::Refresh(first);
		first = false;
		const int count = cheats::Count();
		const int visible = std::min(count, kVisible);
		// the list may have become shorter under the selection
		sel = std::max(0, std::min(sel, count - 1));
		top = std::max(0, std::min(top, count - visible));
		Background(true);
		if (count == 0)
		{
			DrawOptionBox("No cheats found", {{"Place a matching .cht file in /data/genplus/cheats", ""}, {"Back", ""}}, 1, true);
			const std::string status = cheats::Status();
			DrawText((W - TextWidth(FitText(status, 3, W - 300).c_str(), 3)) / 2, H - 184, FitText(status, 3, W - 300).c_str(), 3,
				kText);
			Footer(std::string(T("Copy a .cht file over FTP: it loads by itself")) + "     " + icon::Circle + " " + T("Back"));
		}
		else
		{
			if (sel < top)
				top = sel;
			if (sel >= top + visible)
				top = sel - visible + 1;
			std::vector<Row> rows;
			rows.reserve(size_t(visible));
			for (int i = 0; i < visible; ++i)
			{
				Row r{cheats::Name(top + i), cheats::Enabled(top + i) ? "On" : "Off"};
				r.raw = true;
				rows.push_back(r);
			}
			DrawOptionBox(Fmt(T("Cheats %d-%d / %d"), top + 1, top + visible, count), rows, sel - top, true);
			const char* sp = "     ";
			Footer(std::string(icon::Cross) + " " + T("Toggle") + sp + icon::L1 + " " + icon::R1 + " " + T("Page") + sp +
				icon::Triangle + " " + T("All on") + sp + icon::Square + " " + T("All off") + sp + icon::Circle + " " +
				T("Back"));
		}
		Present();
		const Nav n = nav.Read();
		const uint32_t cur = ps5input::Pad(0).buttons;
		const uint32_t pressed = cur & ~prev;
		prev = cur;
		if (n.back || n.menu || n.options)
			return;
		if (count == 0)
		{
			if (n.ok)
				return; // Back
			continue;
		}
		if (n.up)
			sel = (sel + count - 1) % count;
		if (n.down)
			sel = (sel + 1) % count;
		if (pressed & SCE_PAD_BUTTON_L1)
			sel = std::max(0, sel - kVisible);
		if (pressed & SCE_PAD_BUTTON_R1)
			sel = std::min(count - 1, sel + kVisible);
		// The arrows repeat while held; a switch reacts only to the press, otherwise holding Left/Right would switch
		// the cheat again and again and write the file each time.
		if (n.ok || (pressed & (SCE_PAD_BUTTON_LEFT | SCE_PAD_BUTTON_RIGHT)))
		{
			if (!cheats::Toggle(sel))
				OrbisLog("[cheats] could not save the switch of cheat %d", sel);
		}
		if (pressed & SCE_PAD_BUTTON_TRIANGLE)
			cheats::SetAll(true);
		if (pressed & SCE_PAD_BUTTON_SQUARE)
			cheats::SetAll(false);
	}
}
} // namespace

void SettingsMenu()
{
	SettingsScreen(false);
}

namespace
{
// 2.3.0: the pause menu's Netplay screen (Snes9x PS5 2.12's): host or join a session, the host's address and the port
// typed on the on-screen keyboard, how many players this console brings, and who is in.
void NetplayMenu()
{
	Settings& cfg = Config();
	NavReader nav;
	int sel = 0;
	int sel_id = 0; // the row picked, by what it is: rows for the players come and go above it as they join and leave
	std::string toast;
	double toast_until = 0;
	bool toast_bad = false;
	const std::string me = emu::NetplayLocalAddress();
	enum Id
	{
		N_STATUS,
		N_PLAYER, // + the player's index
		N_INTERNET = N_PLAYER + netplay::kMaxPlayers, // this console's internet address
		N_ADDRESS,
		N_PORT,
		N_PLAYERS,
		N_HOST,
		N_JOIN,
		N_STOP,
		N_BACK
	};
	OrbisLog("[menu] netplay screen (this console: %s)", me.empty() ? "address unknown" : me.c_str());
	publicip::Lookup(); // the address to give the others over the internet, asked in the background
	for (;;)
	{
		std::string internet;
		const publicip::State internet_state = publicip::Current(&internet);
		const netplay::Status& st = emu::NetplayStatus();
		const bool active = emu::NetplayActive();
		const bool host = emu::NetplayIsHost();
		int count = 0;
		for (const netplay::Player& pl : st.players)
			count += pl.used;
		std::string status = T("Off");
		if (active)
			switch (st.phase)
			{
				case netplay::Phase::Listening: status = T("Hosting: waiting for players"); break;
				case netplay::Phase::Connecting:
				case netplay::Phase::Handshake: status = T("Connecting..."); break;
				case netplay::Phase::Synchronizing: status = T("Sending the game to every console..."); break;
				case netplay::Phase::Playing:
					status = host ? Fmt(T("Hosting: %d players"), count) : Fmt(T("Player %d"), st.first_local + 1);
					break;
				default: break;
			}
		std::vector<int> ids;
		std::vector<Row> rows;
		auto add = [&](int id, const std::string& label, const std::string& value, bool enabled, bool raw_label,
					   bool raw_value) {
			Row r{label, value, enabled};
			r.raw = raw_label;
			r.raw_value = raw_value;
			r.plain = id < N_ADDRESS; // the status and the players: what is, not a choice
			ids.push_back(id);
			rows.push_back(r);
		};
		add(N_STATUS, "Netplay", status, true, false, true);
		if (active && st.phase != netplay::Phase::Connecting && st.phase != netplay::Phase::Handshake)
			for (int i = 0; i < netplay::kMaxPlayers; i++)
			{
				const netplay::Player& pl = st.players[size_t(i)];
				if (!pl.used)
					continue;
				std::string who = pl.local ? T("this console") : pl.where.empty() ? T("another console") : pl.where;
				if (!pl.local && pl.ping_ms >= 0)
					who = Fmt(T("%s (%d ms)"), who.c_str(), pl.ping_ms);
				else if (!pl.local && !host && st.ping_ms >= 0)
					who = Fmt(T("%s (%d ms)"), who.c_str(), st.ping_ms);
				add(N_PLAYER + i, Fmt(T("Player %d"), i + 1), who, true, true, true);
			}
		add(N_INTERNET, "This console's internet address",
			internet_state == publicip::State::Found ? internet :
			T(internet_state == publicip::State::Failed ? "Not found (no internet?)" : "Looking it up..."),
			true, false, true);
		add(N_ADDRESS, "Host's address", cfg.netplay_address.empty() ? T("Enter it to join") : cfg.netplay_address, !active,
			false, true);
		add(N_PORT, "TCP port", std::to_string(cfg.netplay_port), !active, false, true);
		add(N_PLAYERS, "Players on this console", std::to_string(cfg.netplay_players), !active, false, true);
		add(N_HOST, "Host a game", "", !active, false, false);
		add(N_JOIN, "Join a game", "", !active, false, false);
		add(N_STOP, "Disconnect", "", active, false, false);
		add(N_BACK, "Back", "", true, false, false);
		const int n_rows = int(rows.size());
		{
			const auto at = std::find(ids.begin(), ids.end(), sel_id);
			if (at != ids.end())
				sel = int(at - ids.begin());
			sel = std::max(0, std::min(sel, n_rows - 1)); // a player's row gone: the row now in its place
			sel_id = ids[size_t(sel)];
		}

		Background(true);
		DrawOptionBox("Netplay", rows, sel, true);
		// what to do, or what went wrong, under the box
		std::string info;
		uint32_t color = kDim;
		const std::string error = emu::NetplayError();
		if (!toast.empty() && Now() < toast_until)
		{
			info = toast;
			color = toast_bad ? kBad : kGood;
		}
		else if (!error.empty() && !active)
		{
			info = error;
			color = kBad;
		}
		else if (host && internet_state == publicip::State::Found)
			info = Fmt(T("Hosting: on this network the others join %s; over the internet, %s (the router forwards TCP port %d to this console)."),
				me.empty() ? "?" : me.c_str(), internet.c_str(), cfg.netplay_port);
		else if (host)
			info = me.empty() ? Fmt(T("Hosting on TCP port %d: give the others this console's address and the port."), cfg.netplay_port)
							  : Fmt(T("Hosting: the others join %s, TCP port %d."), me.c_str(), cfg.netplay_port);
		else if (!active)
		{
			const std::string why = emu::NetplayRefusal();
			info = !why.empty() ? T(why.c_str()) :
				Fmt(T("Load the same game on every console. One hosts; the others join it with its address (this console: %s)."),
					me.empty() ? "?" : me.c_str());
			if (!why.empty())
				color = kBad;
		}
		std::vector<std::string> lines = Wrap(info, 3, W - 240);
		if (lines.size() > 3)
			lines.resize(3);
		int y = H - 60 - int(lines.size()) * 40;
		for (const std::string& line : lines)
		{
			DrawText((W - TextWidth(line.c_str(), 3)) / 2, y, line.c_str(), 3, color);
			y += 40;
		}
		Present();

		const Nav k = nav.Read();
		if (k.up)
			sel = (sel + n_rows - 1) % n_rows;
		if (k.down)
			sel = (sel + 1) % n_rows;
		sel_id = ids[size_t(sel)];
		if (k.back || k.options || k.menu)
		{
			cfg.Save();
			return;
		}
		const int id = sel_id;
		if (id == N_PLAYERS && !active && (k.left || k.right || k.ok))
			cfg.netplay_players = (cfg.netplay_players + (k.left ? 2 : 0)) % netplay::kMaxPlayers + 1;
		if (!k.ok || !rows[size_t(sel)].enabled)
			continue;
		toast_bad = false;
		switch (id)
		{
			case N_ADDRESS:
			{
				std::string text = cfg.netplay_address;
				if (EditText(T("Host's IPv4 address"), text, false, 15))
					cfg.netplay_address = text;
				nav = NavReader();
				break;
			}
			case N_PORT:
			{
				std::string text = std::to_string(cfg.netplay_port);
				if (EditText(T("TCP port (1-65535)"), text, false, 5))
				{
					char* end = nullptr;
					const long port = strtol(text.c_str(), &end, 10);
					if (!text.empty() && end && !*end && port > 0 && port <= 65535)
						cfg.netplay_port = int(port);
				}
				nav = NavReader();
				break;
			}
			case N_HOST:
			case N_JOIN:
			{
				if (id == N_JOIN && cfg.netplay_address.empty())
				{
					toast = T("Enter the host's address first.");
					toast_bad = true;
					toast_until = Now() + 3;
					break;
				}
				const bool ok = id == N_HOST ? emu::NetplayHost(uint16_t(cfg.netplay_port), cfg.netplay_players) :
					emu::NetplayJoin(cfg.netplay_address, uint16_t(cfg.netplay_port), cfg.netplay_players);
				cfg.Save();
				toast = ok ? T(id == N_HOST ? "Hosting. Resume to play: the game goes on while the others join." :
					"Joining. Resume when you are in: every console plays the host's game.") : emu::NetplayError();
				toast_bad = !ok;
				toast_until = Now() + 4;
				if (ok)
					sel_id = N_BACK; // what comes next: back to the pause menu, and Resume
				break;
			}
			case N_STOP:
			{
				const bool was_host = host;
				emu::NetplayStop();
				const std::string err = emu::NetplayError();
				toast = !err.empty() ? err : T(was_host ? "Disconnected." : "Disconnected: your game is back as it was.");
				toast_bad = !err.empty();
				toast_until = Now() + 3;
				break;
			}
			case N_BACK: cfg.Save(); return;
			default: break;
		}
	}
}
} // namespace

PauseAction PauseMenu()
{
	Settings& cfg = Config();
	NavReader nav;
	enum Item
	{
		I_RESUME,
		I_SAVE,
		I_LOAD,
		I_UNDO,
		I_SLOT,
		I_SETTINGS,
		I_OWN,
		I_CHEATS,
		I_ACHIEVEMENTS, // 2.4.0: with a RetroAchievements account only
		I_HARDCORE,     // 2.4.0: likewise
		I_NETPLAY, // 2.3.0
		I_RESET,
		I_POWER,
		I_LIST,
		I_QUIT,
		I_COUNT
	};
	int sel_id = I_RESUME; // the row the cursor is on, by item (2.4.0: rows come and go with the account)
	std::string toast;
	double toast_until = 0;
	bool logged = false; // 2.4.0: what the menu shows, in the log once each time it opens (the host tests read it)

	for (;;)
	{
		char buf[64];
		std::vector<Row> all(I_COUNT);
		all[I_RESUME] = {"Resume", ""};
		snprintf(buf, sizeof(buf), T("Save state (slot %d)"), cfg.state_slot);
		all[I_SAVE] = {buf, ""};
		snprintf(buf, sizeof(buf), T("Load state (slot %d)"), cfg.state_slot);
		all[I_LOAD] = {buf, "", emu::StateExists(cfg.state_slot)};
		snprintf(buf, sizeof(buf), T(emu::StateExists(cfg.state_slot) ? "%d (used)" : "%d (empty)"), cfg.state_slot);
		all[I_SLOT] = {"State slot", buf};
		snprintf(buf, sizeof(buf), T("Load the previous state (slot %d)"), cfg.state_slot);
		all[I_UNDO] = {buf, "", emu::PreviousStateExists(cfg.state_slot)};
		all[I_SETTINGS] = {GameHasOwnSettings() ? "Settings (this game's)" : "Settings", ""};
		all[I_OWN] = {"Settings for this game", GameHasOwnSettings() ? "Its own" : "The global ones"};
		const bool net = emu::NetplayActive();
		const bool net_guest = net && !emu::NetplayIsHost();
		// 2.4.0: RetroAchievements: the game's achievements and the hardcore setting, with an account; in hardcore no state
		// is loaded and no cheat applies
		const bool ra_rows = ra::AccountActive();
		const bool hardcore = ra::HardcoreActive();
		all[I_CHEATS] = {"Cheat manager", net ? "Off during netplay" : hardcore ? "Off in hardcore mode" : "", !net && !hardcore};
		{
			Row r = {"Achievements", ra::GameSummary()};
			r.raw_value = true; // translated already
			r.plain = true;
			all[I_ACHIEVEMENTS] = r;
			all[I_HARDCORE] = {"Hardcore mode",
				ra::HardcoreSetting() ? (ra::SessionSoftcore() ? "On (next game)" : "On") : "Off"};
		}
		{
			// 2.3.0: the session's state, as the Netplay screen says it
			const netplay::Status& st = emu::NetplayStatus();
			std::string v = T("Off");
			int count = 0;
			for (const netplay::Player& pl : st.players)
				count += pl.used;
			if (net && st.phase == netplay::Phase::Listening)
				v = T("Hosting");
			else if (net && emu::NetplayIsHost())
				v = Fmt(T("Hosting: %d players"), count);
			else if (net && st.phase == netplay::Phase::Playing)
				v = Fmt(T("Player %d"), st.first_local + 1);
			else if (net)
				v = T("Connecting...");
			all[I_NETPLAY] = {"Netplay", v};
			all[I_NETPLAY].raw_value = true;
			if (hardcore && !net)
			{
				// 2.4.0: refused while hardcore applies (the Netplay screen says why, and how to turn it off)
				all[I_NETPLAY] = {"Netplay", "Off in hardcore mode", false};
			}
		}
		all[I_RESET] = {"Reset", net_guest ? "The host's only, during netplay" : "", !net_guest};
		all[I_POWER] = {"Power cycle", net ? "Off during netplay" : "", !net};
		if (net_guest)
		{
			all[I_LOAD].enabled = all[I_UNDO].enabled = false;
			all[I_LOAD].value = all[I_UNDO].value = "The host's only, during netplay";
		}
		else if (hardcore)
		{
			all[I_LOAD].enabled = all[I_UNDO].enabled = false;
			all[I_LOAD].value = all[I_UNDO].value = "Off in hardcore mode";
		}
		all[I_LIST] = {"Back to the game list", ""};
		all[I_QUIT] = {"Quit Genesis Plus GX PS5", ""};
		// the rows shown (2.4.0: the RetroAchievements ones with an account only), and the cursor on its item's row
		std::vector<Row> rows;
		std::vector<int> ids;
		for (int id = 0; id < I_COUNT; id++)
		{
			if ((id == I_ACHIEVEMENTS || id == I_HARDCORE) && !ra_rows)
				continue;
			rows.push_back(all[size_t(id)]);
			ids.push_back(id);
		}
		int sel = 0;
		for (size_t k = 0; k < ids.size(); k++)
			if (ids[k] <= sel_id)
				sel = int(k); // the item, or the row before where it was
		sel_id = ids[size_t(sel)];
		if (!logged)
			OrbisLog("[menu] pause menu (RetroAchievements rows: %s%s)", ra_rows ? "yes" : "no",
				!ra_rows ? "" : (ra::HardcoreSetting() ? (ra::SessionSoftcore() ? ", hardcore: on (next game)" : ", hardcore: on") :
				", hardcore: off"));
		logged = true;

		Background(true);
		const std::string sys = emu::SystemName();
		DrawOptionBox(emu::GameName(), rows, sel, true);
		if (!sys.empty())
			DrawText(W / 2 + 560 - TextWidth(sys.c_str(), 2) - 40, (H - (120 + int(rows.size()) * 46 + 30)) / 2 + 40, sys.c_str(),
				2, kDim);
		if (!toast.empty() && Now() < toast_until)
		{
			const char* tt = T(toast.c_str());
			const int tw = TextWidth(tt, 3);
			ps5video::FillRect((W - tw) / 2 - 30, H - 110, tw + 60, 70, kSel);
			DrawText((W - tw) / 2, H - 90, tt, 3, kText);
		}
		Present();

		const Nav n = nav.Read();
		if (n.up)
			sel = Step(sel, -1, rows);
		if (n.down)
			sel = Step(sel, 1, rows);
		sel_id = ids[size_t(sel)];
		if (n.back || n.options || n.menu)
			return PauseAction::Resume;

		if (sel_id == I_SLOT && (n.left || n.right || n.ok))
		{
			cfg.state_slot = n.left ? (cfg.state_slot + 8) % 10 + 1 : cfg.state_slot % 10 + 1;
			cfg.Save();
		}
		else if (sel_id == I_OWN && (n.left || n.right || n.ok))
		{
			const bool own = !GameHasOwnSettings();
			if (SetGameOwnSettings(own))
			{
				emu::ApplySettings();
				toast = own ? "This game now keeps its own settings." : "This game uses the global settings again.";
			}
			else
				toast = "Could not save this game's settings.";
			toast_until = Now() + 2.5;
		}
		else if (sel_id == I_HARDCORE && (n.left || n.right || n.ok))
		{
			// 2.4.0: on resets the game (RetroAchievements' rule: hardcore can't start in the middle of a game); off is
			// allowed at any time. Refused during netplay, or with the region forced to Europe (PAL) (SetHardcore says why).
			const bool on = !ra::HardcoreSetting();
			bool reset = false;
			std::string refused;
			if (!ra::SetHardcore(on, &refused, &reset))
				toast = refused;
			else
				toast = on ? (reset ? "Hardcore mode on: the game was reset." : "Hardcore mode on.") : "Hardcore mode off.";
			toast_until = Now() + 3.0;
		}
		else if (n.ok)
		{
			switch (sel_id)
			{
				case I_RESUME: return PauseAction::Resume;
				case I_SAVE:
					toast = emu::SaveState(cfg.state_slot) ? "State saved." : "Could not save the state.";
					toast_until = Now() + 2.0;
					cfg.Save();
					break;
				case I_LOAD:
				case I_UNDO:
					if (net_guest || hardcore)
					{
						toast = net_guest ? "Netplay: only the host can load a state" : "Hardcore mode: loading states is off";
						toast_until = Now() + 2.5;
						OrbisLog("[menu] %s", toast.c_str());
						break;
					}
					if (sel_id == I_LOAD ? emu::LoadState(cfg.state_slot) : emu::LoadPreviousState(cfg.state_slot))
						return PauseAction::Resume;
					toast = sel_id == I_UNDO ? "This slot has no previous state." :
						emu::StateExists(cfg.state_slot) ? "This state can't be loaded." : "This slot is empty.";
					toast_until = Now() + 2.0;
					break;
				case I_SETTINGS:
					SettingsScreen(true);
					nav = NavReader();
					break;
				case I_CHEATS:
					if (emu::NetplayActive() || ra::HardcoreActive())
					{
						toast = emu::NetplayActive() ? "Netplay: cheats are off" : "Hardcore mode: cheats are off";
						toast_until = Now() + 2.5;
						OrbisLog("[menu] %s", toast.c_str());
						break;
					}
					CheatMenu();
					nav = NavReader();
					break;
				case I_ACHIEVEMENTS:
					AchievementsMenu();
					nav = NavReader();
					break;
				case I_NETPLAY:
					NetplayMenu();
					nav = NavReader();
					break;
				case I_RESET:
					if (emu::NetplayActive() && !emu::NetplayIsHost())
					{
						toast = "Netplay: only the host can reset the game";
						toast_until = Now() + 2.5;
						break;
					}
					emu::Reset();
					return PauseAction::Resume;
				case I_POWER:
					if (emu::NetplayActive())
					{
						toast = "Netplay: power cycle is off (the host can reset the game)";
						toast_until = Now() + 3;
						break;
					}
					emu::PowerCycle();
					return PauseAction::Resume;
				case I_LIST: return PauseAction::BackToList;
				case I_QUIT: return PauseAction::Quit;
				default: break;
			}
		}
	}
}

void MessageBox(const std::string& title, const std::string& text)
{
	NavReader nav;
	const int bw = 1400;
	const std::vector<std::string> lines = Wrap(T(text.c_str()), 3, bw - 80);
	const int bh = 220 + int(lines.size()) * 44;
	for (;;)
	{
		Header("");
		const int bx = (W - bw) / 2, by = (H - bh) / 2;
		ps5video::FillRect(bx - 4, by - 4, bw + 8, bh + 8, kAccent);
		ps5video::FillRect(bx, by, bw, bh, kPanel);
		DrawText(bx + 40, by + 30, FitText(T(title.c_str()), 5, bw - 80).c_str(), 5, kAccent);
		int y = by + 120;
		for (const std::string& l : lines)
		{
			DrawText(bx + 40, y, l.c_str(), 3, kText);
			y += 44;
		}
		DrawText(bx + 40, by + bh - 70, (std::string(icon::Cross) + " " + T("OK")).c_str(), 3, kDim);
		Present();
		const Nav n = nav.Read();
		if (n.ok || n.back || n.options)
			return;
	}
}
} // namespace fe

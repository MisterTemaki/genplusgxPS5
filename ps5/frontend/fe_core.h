// Genesis Plus GX PS5 2.5.0 (genplusgxPS5#5): the two libretro cores in the app. Genesis Plus GX runs the Mega Drive,
// Sega CD, Master System, Game Gear and SG-1000; PicoDrive the 32X. Each game is given to one of them (fe_emu.cpp's
// LoadGame, by its system); the frontend calls the core through this table.
// SPDX-License-Identifier: MIT
#pragma once

#include "libretro.h"

namespace core
{
enum class Id
{
	Genplus,
	Picodrive,
};

struct Api
{
	Id id;
	const char* name; // "Genesis Plus GX", "PicoDrive" (log lines)
	void (*set_environment)(retro_environment_t);
	void (*set_video_refresh)(retro_video_refresh_t);
	void (*set_audio_sample)(retro_audio_sample_t);
	void (*set_audio_sample_batch)(retro_audio_sample_batch_t);
	void (*set_input_poll)(retro_input_poll_t);
	void (*set_input_state)(retro_input_state_t);
	void (*init)(void);
	void (*deinit)(void);
	unsigned (*api_version)(void);
	void (*get_system_info)(retro_system_info*);
	void (*get_system_av_info)(retro_system_av_info*);
	void (*set_controller_port_device)(unsigned, unsigned);
	void (*reset)(void);
	void (*run)(void);
	size_t (*serialize_size)(void);
	bool (*serialize)(void*, size_t);
	bool (*unserialize)(const void*, size_t);
	void (*cheat_reset)(void);
	void (*cheat_set)(unsigned, bool, const char*);
	bool (*load_game)(const retro_game_info*);
	void (*unload_game)(void);
	void* (*get_memory_data)(unsigned);
	size_t (*get_memory_size)(unsigned);
	// 2.6.0: the sound path between two frames, which the core's states leave out and its state load disturbs (Genesis
	// Plus GX: fe_netid_sound_*; PicoDrive: pico32x/pd_mix.c's mixer filters and 32X PWM). Run-ahead keeps it before the
	// frames it runs ahead and puts it back after the state load that undoes them. Its size is the same while a game
	// runs.
	unsigned long (*sound_state_size)(void);
	void (*sound_state_save)(unsigned char*);
	void (*sound_state_load)(const unsigned char*);
};

const Api& Genplus();
const Api& Picodrive();
} // namespace core

// Genesis Plus GX PS5 2.5.0 (genplusgxPS5#5): PicoDrive's libretro API, as pico32x/picodrive.mk leaves it in
// build/<target>/picodrive.o: the same functions as libretro.h's, renamed pd_retro_* so they don't clash with Genesis
// Plus GX's own retro_* (both cores are linked into the app; frontend/fe_core.cpp picks one per game).
// SPDX-License-Identifier: MIT
#pragma once

#include "libretro.h"

#ifdef __cplusplus
extern "C" {
#endif

void pd_retro_set_environment(retro_environment_t);
void pd_retro_set_video_refresh(retro_video_refresh_t);
void pd_retro_set_audio_sample(retro_audio_sample_t);
void pd_retro_set_audio_sample_batch(retro_audio_sample_batch_t);
void pd_retro_set_input_poll(retro_input_poll_t);
void pd_retro_set_input_state(retro_input_state_t);
void pd_retro_init(void);
void pd_retro_deinit(void);
unsigned pd_retro_api_version(void);
void pd_retro_get_system_info(struct retro_system_info* info);
void pd_retro_get_system_av_info(struct retro_system_av_info* info);
void pd_retro_set_controller_port_device(unsigned port, unsigned device);
void pd_retro_reset(void);
void pd_retro_run(void);
size_t pd_retro_serialize_size(void);
bool pd_retro_serialize(void* data, size_t size);
bool pd_retro_unserialize(const void* data, size_t size);
void pd_retro_cheat_reset(void);
void pd_retro_cheat_set(unsigned index, bool enabled, const char* code);
bool pd_retro_load_game(const struct retro_game_info* game);
bool pd_retro_load_game_special(unsigned game_type, const struct retro_game_info* info, size_t num_info);
void pd_retro_unload_game(void);
unsigned pd_retro_get_region(void);
void* pd_retro_get_memory_data(unsigned id);
size_t pd_retro_get_memory_size(unsigned id);

// 2.6.0 (pico32x/pd_mix.c, pd_pwm.c): the sound state PicoDrive's states leave out, the mixer filters' and the 32X
// PWM's (run-ahead puts it back after each state load)
unsigned long pd_sound_state_size(void);
void pd_sound_state_save(unsigned char* out);
void pd_sound_state_load(const unsigned char* in);

#ifdef __cplusplus
}
#endif

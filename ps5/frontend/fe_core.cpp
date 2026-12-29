// Genesis Plus GX PS5 2.5.0: the two cores' libretro functions (fe_core.h).
// SPDX-License-Identifier: MIT
#include "fe_core.h"

#include "fe_netid.h"
#include "pd_core.h"

namespace core
{
const Api& Genplus()
{
	static const Api api = {Id::Genplus, "Genesis Plus GX", retro_set_environment, retro_set_video_refresh,
		retro_set_audio_sample, retro_set_audio_sample_batch, retro_set_input_poll, retro_set_input_state, retro_init,
		retro_deinit, retro_api_version, retro_get_system_info, retro_get_system_av_info, retro_set_controller_port_device,
		retro_reset, retro_run, retro_serialize_size, retro_serialize, retro_unserialize, retro_cheat_reset,
		retro_cheat_set, retro_load_game, retro_unload_game, retro_get_memory_data, retro_get_memory_size,
		fe_netid_sound_size, fe_netid_sound_save, fe_netid_sound_load};
	return api;
}

const Api& Picodrive()
{
	static const Api api = {Id::Picodrive, "PicoDrive", pd_retro_set_environment, pd_retro_set_video_refresh,
		pd_retro_set_audio_sample, pd_retro_set_audio_sample_batch, pd_retro_set_input_poll, pd_retro_set_input_state,
		pd_retro_init, pd_retro_deinit, pd_retro_api_version, pd_retro_get_system_info, pd_retro_get_system_av_info,
		pd_retro_set_controller_port_device, pd_retro_reset, pd_retro_run, pd_retro_serialize_size, pd_retro_serialize,
		pd_retro_unserialize, pd_retro_cheat_reset, pd_retro_cheat_set, pd_retro_load_game, pd_retro_unload_game,
		pd_retro_get_memory_data, pd_retro_get_memory_size, pd_sound_state_size, pd_sound_state_save, pd_sound_state_load};
	return api;
}
} // namespace core

# 2.5.0 (genplusgxPS5#5): PicoDrive, the second core, for the 32X (.32x files). Its sources are in
# third_party/picodrive (libretro/picodrive dbdec26, 2026-12-16: PicoDrive 2.05 as RetroArch builds it; see
# third_party/picodrive/README-PS5.md), compiled with the flags of its own libretro build for x86-64 (Makefile.libretro:
# the C 68000 and Z80 cores, FAME and CZ80; the SH-2 interpreter: no recompiler, which would need executable memory).
#
# Both cores are libretro cores and share names (retro_run, YM2612 functions, zlib helpers...). PicoDrive's objects are
# linked into one relocatable object; every symbol of it is made local but the libretro API, which is renamed
# pd_retro_* (pico32x/pd_core.h declares them). Its calls to the C library stay undefined and are resolved by the app's
# link, the netfs --wrap list included (a 32X game on a share is read through it).
PD := third_party/picodrive
PD_C_SRC := $(addprefix $(PD)/,\
	pico/pico.c pico/cart.c pico/memory.c pico/state.c pico/sek.c pico/z80if.c pico/videoport.c pico/draw2.c pico/draw.c \
	pico/mode4.c pico/misc.c pico/eeprom.c pico/patch.c pico/debug.c pico/media.c pico/sms.c \
	pico/cd/mcd.c pico/cd/memory.c pico/cd/sek.c pico/cd/cdc.c pico/cd/cdd.c pico/cd/cd_image.c pico/cd/cd_parse.c \
	pico/cd/gfx.c pico/cd/gfx_dma.c pico/cd/misc.c pico/cd/pcm.c pico/cd/megasd.c \
	pico/32x/32x.c pico/32x/memory.c pico/32x/draw.c pico/32x/sh2soc.c \
	pico/pico/pico.c pico/pico/memory.c pico/pico/xpcm.c \
	pico/carthw/carthw.c pico/carthw/eeprom_spi.c pico/carthw/svp/svp.c pico/carthw/svp/memory.c pico/carthw/svp/ssp16.c \
	pico/sound/sound.c pico/sound/resampler.c pico/sound/sn76496.c pico/sound/ym2612.c pico/sound/ym2413.c \
	pico/sound/vgm.c \
	cpu/fame/famec.c cpu/cz80/cz80.c cpu/sh2/sh2.c cpu/sh2/mame/sh2pico.c \
	platform/libretro/libretro.c platform/common/mp3.c platform/common/mp3_sync.c platform/common/mp3_dummy.c \
	platform/common/upscale.c unzip/unzip.c \
	$(addprefix platform/libretro/libretro-common/,file/file_path_io.c file/file_path.c vfs/vfs_implementation.c \
		time/rtime.c string/stdstring.c compat/compat_strcasestr.c encodings/encoding_utf.c compat/compat_strl.c \
		compat/compat_posix_string.c compat/fopen_utf8.c streams/file_stream.c streams/file_stream_transforms.c \
		memmap/memmap.c formats/png/rpng.c streams/trans_stream.c streams/trans_stream_pipe.c streams/trans_stream_zlib.c)) \
	pico32x/pd_stubs.c pico32x/pd_mix.c pico32x/pd_pwm.c
# (2.6.0, for run-ahead: pico32x/pd_mix.c is its pico/sound/mix.c and the sound state its states leave out; pd_pwm.c its
# pico/32x/pwm.c and the PWM's part of that state)
PD_DEFS := -DEMU_F68K -D_USE_CZ80 -DFAMEC_NO_GOTOS -D__LIBRETRO__ -DUSE_LIBRETRO_VFS -DHAVE_ZLIB -DNDEBUG '-DREVISION="-dbdec26"'
# its memory (the ROM, the 32X's RAMs: plat_mmap and plat_mremap in libretro.c) from the app's own heap, as the rest of
# the app's memory: mmap, munmap and mremap renamed to pd_stubs.c's, which allocate it (zeroed, page-aligned). No
# recompiler here (cpu/drc/cmn.c, its 4 MiB code buffer, is not built), so no memory is ever made executable.
PD_DEFS += -Dmmap=pd_mmap -Dmunmap=pd_munmap -Dmremap=pd_mremap
# its zlib (gzip'd ROMs and states, the Pico's page pictures): libchdr's zlib 1.3.1, the whole of it, inside PicoDrive's
# object (the app's own zlib has only the inflate side)
PD_ZLIB := $(ROOT)/$(CHD)/deps/zlib-1.3.1
PD_ZLIB_SRC := adler32 compress crc32 deflate gzclose gzlib gzread gzwrite infback inffast inflate inftrees trees uncompr zutil
PD_INCS := -I$(PD) -I$(PD)/platform/libretro/libretro-common/include \
	$(addprefix -I$(PD)/platform/libretro/libretro-common/include/,compat encodings formats streams string vfs) \
	-I$(ROOT)/$(CHD)/deps/zlib-1.3.1
# the libretro API PicoDrive's libretro.c defines: kept global, renamed pd_retro_*
PD_API := retro_set_environment retro_set_video_refresh retro_set_audio_sample retro_set_audio_sample_batch \
	retro_set_input_poll retro_set_input_state retro_init retro_deinit retro_api_version retro_get_system_info \
	retro_get_system_av_info retro_set_controller_port_device retro_reset retro_run retro_serialize_size retro_serialize \
	retro_unserialize retro_cheat_reset retro_cheat_set retro_load_game retro_load_game_special retro_unload_game \
	retro_get_region retro_get_memory_data retro_get_memory_size
# and pico32x/pd_mix.c's own three (2.6.0), already named pd_*
PD_OWN := pd_sound_state_size pd_sound_state_save pd_sound_state_load
PD_KEEP := $(foreach f,$(PD_API) $(PD_OWN),--keep-global-symbol=$(f))
PD_RENAME := $(foreach f,$(PD_API),--redefine-sym=$(f)=pd_$(f))

# Every object is compiled again when its flags change or a header it includes does (-MMD). Each build's flags are kept in
# a stamp, rewritten only when they differ, and only by a make that builds that side's objects (a host make with another
# PS5_PAYLOAD_SDK leaves the PS5 one alone). ($(file >...): GNU make 4.0 or newer; a recipe is expanded whole before it
# runs, so the folder is made by $(shell) on the line before.)
PD_PS5_FLAGS := $(PS5_CC) $(PS5_OPT) $(PD_DEFS) $(PD_INCS) -MMD -MP
PD_PS5_STAMP := $(PS5_OUT)/picodrive/flags.stamp
PD_HOST_FLAGS := $(HOST_CC) -fPIC $(HOST_CORE_OPT) $(HOST_CORE_SAN) $(PD_DEFS) $(PD_INCS) -MMD -MP
PD_HOST_STAMP := $(HOST_OUT)/picodrive/flags.stamp
.PHONY: pd-flags-check
$(PD_PS5_STAMP): pd-flags-check
	@: $(shell mkdir -p $(@D))
	$(file >$@.new,$(PD_PS5_FLAGS))
	@cmp -s $@.new $@ && rm -f $@.new || mv -f $@.new $@
$(PD_HOST_STAMP): pd-flags-check
	@: $(shell mkdir -p $(@D))
	$(file >$@.new,$(PD_HOST_FLAGS))
	@cmp -s $@.new $@ && rm -f $@.new || mv -f $@.new $@

PS5_PD_OBJ := $(patsubst %.c,$(PS5_OUT)/picodrive/%.o,$(PD_C_SRC)) $(patsubst %,$(PS5_OUT)/picodrive/zlib/%.o,$(PD_ZLIB_SRC))
$(PS5_OUT)/picodrive/%.o: %.c $(PD_PS5_STAMP)
	@mkdir -p $(dir $@)
	$(PD_PS5_FLAGS) -w -c -o $@ $<
$(PS5_OUT)/picodrive/zlib/%.o: $(PD_ZLIB)/%.c $(PD_PS5_STAMP)
	@mkdir -p $(dir $@)
	$(PS5_CC) $(PS5_OPT) -DZ_HAVE_UNISTD_H -w -c -o $@ $<
$(PS5_OUT)/picodrive.o: $(PS5_PD_OBJ) pico32x/picodrive.mk
	$(PS5_PAYLOAD_SDK)/bin/ld.lld -r -o $@.all $(PS5_PD_OBJ)
	$(PS5_PAYLOAD_SDK)/bin/llvm-objcopy $(PD_KEEP) $@.all $@.local
	$(PS5_PAYLOAD_SDK)/bin/llvm-objcopy $(PD_RENAME) $@.local $@
	@rm -f $@.all $@.local
	@python3 pico32x/check_pd_symbols.py $(PS5_PAYLOAD_SDK)/bin/llvm-nm $@

HOST_PD_OBJ := $(patsubst %.c,$(HOST_OUT)/picodrive/%.o,$(PD_C_SRC)) $(patsubst %,$(HOST_OUT)/picodrive/zlib/%.o,$(PD_ZLIB_SRC))
$(HOST_OUT)/picodrive/%.o: %.c $(PD_HOST_STAMP)
	@mkdir -p $(dir $@)
	$(PD_HOST_FLAGS) -w -c -o $@ $<
$(HOST_OUT)/picodrive/zlib/%.o: $(PD_ZLIB)/%.c $(PD_HOST_STAMP)
	@mkdir -p $(dir $@)
	$(HOST_CC) -fPIC $(HOST_CORE_OPT) -DZ_HAVE_UNISTD_H -w -c -o $@ $<
$(HOST_OUT)/picodrive.o: $(HOST_PD_OBJ) pico32x/picodrive.mk
	ld -r -o $@.all $(HOST_PD_OBJ)
	objcopy $(PD_KEEP) $@.all $@.local
	objcopy $(PD_RENAME) $@.local $@
	@rm -f $@.all $@.local
	@python3 pico32x/check_pd_symbols.py nm $@

-include $(PS5_PD_OBJ:.o=.d) $(HOST_PD_OBJ:.o=.d)

// Genesis Plus GX PS5 2.5.0: what PicoDrive's core calls for a Sega CD's Ogg Vorbis audio tracks (its platform/common/
// ogg.c needs libvorbis or Tremor). This app gives Sega CD games to Genesis Plus GX: PicoDrive runs only the 32X, so
// these answer "no Ogg track" (a .cue's Ogg track is then not played).
//
// And PicoDrive's memory: compiled with -Dmmap=pd_mmap -Dmunmap=pd_munmap -Dmremap=pd_mremap (pico32x/picodrive.mk),
// the anonymous maps its libretro.c makes (plat_mmap: the ROM, the 32X's memory; plat_mremap: a ROM resized) come from
// here, out of the app's heap like the rest of its memory. An address asked for is only a wish there (PicoDrive's
// recompiler wanted it; this build has none), so any address is fine.
// SPDX-License-Identifier: MIT

#if defined(__linux__) && !defined(_GNU_SOURCE)
#define _GNU_SOURCE // mremap's declaration (the host build's plat_mremap)
#endif
#include <errno.h>
#include <stdarg.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h> // mmap... are pd_mmap... here: their declarations are this file's functions
#include <sys/types.h>

#ifndef MAP_ANONYMOUS
#define MAP_ANONYMOUS MAP_ANON
#endif

enum { kPage = 4096 };

void* pd_mmap(void* addr, size_t len, int prot, int flags, int fd, off_t offset)
{
	(void)addr;
	(void)prot;
	(void)offset;
	void* p = NULL;
	// only what PicoDrive asks for: anonymous memory, read and write
	if (!(flags & MAP_ANONYMOUS) || fd != -1 || len == 0 || posix_memalign(&p, kPage, len) != 0)
	{
		errno = ENOMEM;
		return MAP_FAILED;
	}
	memset(p, 0, len); // as a new map is
	return p;
}

int pd_munmap(void* addr, size_t len)
{
	(void)len;
	free(addr);
	return 0;
}

// (Linux's mremap, which the host build's plat_mremap calls: the block moved when it grows)
void* pd_mremap(void* old, size_t old_size, size_t new_size, int flags, ...)
{
	(void)flags;
	void* p = pd_mmap(NULL, new_size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	if (p == MAP_FAILED)
		return MAP_FAILED;
	memcpy(p, old, old_size < new_size ? old_size : new_size);
	free(old);
	return p;
}

typedef int s32;

int ogg_get_length(void* f)
{
	(void)f;
	return -1;
}

void ogg_start_play(void* f, int sample_offset)
{
	(void)f;
	(void)sample_offset;
}

void ogg_stop_play(void)
{
}

void ogg_update(s32* buffer, int length, int stereo)
{
	(void)buffer;
	(void)length;
	(void)stereo;
}

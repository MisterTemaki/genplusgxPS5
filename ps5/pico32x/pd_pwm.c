// Genesis Plus GX PS5 2.6.0: PicoDrive's 32X PWM sound, its pico/32x/pwm.c compiled from here as it is
// (pico32x/picodrive.mk builds this file in its place), and the PWM's own state -- the sample it holds, whether it is
// silent, its timers -- which PicoDrive's states leave out: run-ahead keeps it with the mixer filters (pd_mix.c's
// pd_sound_state_*) and puts it back after the state load that undoes the frames it ran ahead. Only these three
// functions are this file's own; they stay inside PicoDrive's object.

#include "../third_party/picodrive/pico/32x/pwm.c"

unsigned long pd_pwm_state_size(void)
{
	return sizeof(pwm);
}

void pd_pwm_state_save(unsigned char *out)
{
	memcpy(out, &pwm, sizeof(pwm));
}

void pd_pwm_state_load(const unsigned char *in)
{
	memcpy(&pwm, in, sizeof(pwm));
}

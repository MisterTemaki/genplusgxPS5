// Genesis Plus GX PS5 2.6.0: PicoDrive's mixer, its pico/sound/mix.c compiled from here as it is (pico32x/picodrive.mk
// builds this file in its place), and the sound state PicoDrive's states leave out: the mixer filters' -- the low-pass
// and the DC filter, one each for the left and right channels -- and the 32X PWM's (pd_pwm.c). Run-ahead keeps it
// before the frames it runs ahead and puts it back after the state load that undoes them, so a 32X game's sound goes on
// as if they had not been run. Only these three functions are this file's own.

#include "../third_party/picodrive/pico/sound/mix.c"

unsigned long pd_pwm_state_size(void); // pd_pwm.c
void pd_pwm_state_save(unsigned char *out);
void pd_pwm_state_load(const unsigned char *in);

unsigned long pd_sound_state_size(void)
{
	return sizeof(lfi2) + sizeof(rfi2) + pd_pwm_state_size();
}

void pd_sound_state_save(unsigned char *out)
{
	memcpy(out, &lfi2, sizeof(lfi2));
	memcpy(out + sizeof(lfi2), &rfi2, sizeof(rfi2));
	pd_pwm_state_save(out + sizeof(lfi2) + sizeof(rfi2));
}

void pd_sound_state_load(const unsigned char *in)
{
	memcpy(&lfi2, in, sizeof(lfi2));
	memcpy(&rfi2, in + sizeof(lfi2), sizeof(rfi2));
	pd_pwm_state_load(in + sizeof(lfi2) + sizeof(rfi2));
}

// spatial_test.c - f32-Stereo von stdin im Raum, nach stdout: spatial_test RATE YAW PITCH [Grad pro Sekunde]
#include <stdio.h>
#include <stdlib.h>
#include "../spatial.h"

int
main(int argc, char **argv)
{
	static struct spatial s;
	float b[2 * 512], yaw = argc > 2 ? (float)atof(argv[2]) : 0, pitch = argc > 3 ? (float)atof(argv[3]) : 0, speed = argc > 4 ? (float)atof(argv[4]) : 0;
	int rate = argc > 1 ? atoi(argv[1]) : 48000;
	size_t n;

	spatial_init(&s, rate);
	s.mix = 1;
	s.yaw = yaw;
	s.pitch = pitch;
	while ((n = fread(b, 8, 512, stdin)) > 0) {
		spatial_run(&s, b, (int)n, yaw, pitch, 1);
		fwrite(b, 8, n, stdout);
		yaw += speed * (float)n / (float)rate;
	}
	return 0;
}

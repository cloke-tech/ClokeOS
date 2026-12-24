// sbc_test.c - liest 32-Bit-Gleitkomma-Stereo von stdin, schreibt SBC nach stdout (Prüfung mit ffmpeg, test/run.sh)
#include <stdio.h>
#include <stdlib.h>
#include "../sbc.h"
int main(int argc, char **argv) {
	static struct sbc s; float in[256]; uint8_t out[600];
	sbc_init(&s, argc > 1 ? atoi(argv[1]) : 48000, argc > 2 ? atoi(argv[2]) : 53);
	while (fread(in, sizeof(float), 256, stdin) == 256) {
		int n = sbc_encode(&s, in, out);
		if (n != sbc_size(&s)) { fprintf(stderr, "size %d != %d\n", n, sbc_size(&s)); return 1; }
		fwrite(out, 1, (size_t)n, stdout);
	}
	return 0;
}

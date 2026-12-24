// realtek_test.c - verfälschte Firmware-Dateien gegen das Auspacken in realtek.c, mit Speicherprüfung gebaut
#include <stdarg.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#define REALTEK_TEST
int hci_raw_cmd(uint16_t, const void *, uint8_t, uint8_t *, size_t, int);
void pdbt_log(const char *, ...);
int realtek_setup(uint8_t *);
void realtek_antenna(bool);
#include "../realtek.c"
int hci_raw_cmd(uint16_t op, const void *p, uint8_t n, uint8_t *r, size_t cap, int ms) { (void)op, (void)p, (void)n, (void)r, (void)cap, (void)ms; return -1; }
void pdbt_log(const char *fmt, ...) { (void)fmt; }

int main(void)
{
	enum { N = 14 + 24 + 300 + 11 };
	static const uint8_t end[11] = { 10, 1, 0, 0xaa, 0xbb, 2, 1, 0x51, 0x04, 0xfd, 0x77 };
	uint8_t good[N] = "Realtech", b[N];
	int took = 0, runs = 400000;

	good[8] = 0x98; good[12] = 3;
	for (int i = 0; i < 3; i++) {
		good[14 + 2 * i] = (uint8_t)(i + 1); good[20 + 2 * i] = 100;
		uint32_t at = 38 + 100 * (uint32_t)i; good[26 + 4 * i] = (uint8_t)at; good[27 + 4 * i] = (uint8_t)(at >> 8);
	}
	memcpy(good + N - sizeof(end), end, sizeof(end));
	srandom(5);
	for (int i = 0; i < runs; i++) {
		size_t n = i % 3 == 0 ? (size_t)random() % (N + 1) : N, out = 0;
		uint8_t *f = malloc(n + 1);             // genau passend, damit jeder Schritt daneben auffällt
		memcpy(b, good, N);
		for (long k = random() % 5; k > 0; k--)
			b[random() % 4 != 0 ? (random() & 1 ? random() % 38 : N - 1 - random() % 11) : random() % N] = (uint8_t)random();
		memcpy(f, b, n);
		if (i % 3 == 0 && n > 30)
			memcpy(f + n - sizeof(end), end, sizeof(end));
		f = realloc(f, n > 0 ? n : 1);
		uint8_t *p = n >= 4 ? assemble(f, n, (const uint8_t *)"cfg", 3, &chips[3], (uint8_t)(random() % 3), &out) : NULL;
		if (p != NULL)
			took++;
		free(p);
		free(f);
	}
	size_t out = 0;
	uint8_t *p = assemble(good, N, NULL, 0, &chips[3], 1, &out);
	printf("%d verfälschte Dateien, %d angenommen; die richtige: %zu Bytes\n", runs, took, out);
	return !(p != NULL && out == 100 && p[96] == 0x98);
}

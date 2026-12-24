// snoop.c - Mitschnitt aller HCI-Pakete im btsnoop-Format (Wireshark liest es), zum Suchen von Fehlern an echter Hardware
//
// Verbindungsschlüssel stehen in wenigen Befehlen und Ereignissen: Ihre Bytes werden durch Nullen ersetzt. Medienpakete werden gekürzt.

#include <fcntl.h>
#include <pthread.h>
#include <string.h>
#include <sys/time.h>
#include <unistd.h>

#include "pdbt.h"
#include "classic.h"

static int fd = -1;
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static off_t written;
#define SNOOP_MAX (32 << 20)

static void
be32(uint8_t *p, uint32_t v)
{
	p[0] = (uint8_t)(v >> 24);
	p[1] = (uint8_t)(v >> 16);
	p[2] = (uint8_t)(v >> 8);
	p[3] = (uint8_t)v;
}

int
snoop_open(const char *path)
{
	static const uint8_t h[16] = { 'b', 't', 's', 'n', 'o', 'o', 'p', 0, 0, 0, 0, 1, 0, 0, 0x03, 0xea };   // H4

	fd = open(path, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0600);
	return fd >= 0 && write(fd, h, sizeof(h)) == (ssize_t)sizeof(h) ? 0 : -1;
}

void
snoop(uint8_t type, bool rx, const uint8_t *pkt, size_t len)
{
	uint8_t b[24 + 1 + 1100];
	struct timeval tv;

	if (fd < 0)
		return;
	size_t keep = len > 1100 ? 1100 : len;
	if (type == PDBT_H4_ACL && len > 200)
		keep = 64;
	memcpy(b + 25, pkt, keep);
	uint8_t *q = b + 25;
	size_t from = 0, n = 0;
	if (type == PDBT_H4_CMD && len >= 3) {
		uint16_t op = LE16(pkt);
		if (op == 0x040b)              // Link Key Request Reply
			from = 9, n = 16;
		else if (op == 0x040d)         // PIN Code Request Reply
			from = 10, n = 16;
		else if (op == 0x2019)         // LE Enable Encryption
			from = 15, n = 16;
		else if (op == 0x201a)         // LE Long Term Key Request Reply
			from = 5, n = 16;
		else if (op == 0x2027)         // LE Add Device To Resolving List
			from = 10, n = 32;
	} else if (type == PDBT_H4_EVT && len >= 2 && pkt[0] == 0x18)   // Link Key Notification
		from = 8, n = 16;
	else if (type == PDBT_H4_ACL && len >= 9 && LE16(pkt + 6) == 0x0006)   // SMP
		from = 9, n = keep;
	for (size_t i = from; n > 0 && i < from + n && i < keep; i++)
		q[i] = 0;
	gettimeofday(&tv, NULL);
	uint64_t us = 0x00E03AB44A676000ull + ((uint64_t)tv.tv_sec - 946684800ull) * 1000000ull + (uint64_t)tv.tv_usec;
	be32(b, (uint32_t)len + 1);
	be32(b + 4, (uint32_t)keep + 1);
	be32(b + 8, (rx ? 1 : 0) | (type == PDBT_H4_CMD || type == PDBT_H4_EVT ? 2 : 0));
	be32(b + 12, 0);
	be32(b + 16, (uint32_t)(us >> 32));
	be32(b + 20, (uint32_t)us);
	b[24] = type;
	pthread_mutex_lock(&lock);
	if (written < SNOOP_MAX && write(fd, b, 25 + keep) > 0)
		written += (off_t)(25 + keep);
	pthread_mutex_unlock(&lock);
}

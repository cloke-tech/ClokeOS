// ahead.c - ClokeOS: woraus libudfread liest (Blu-ray, HD DVD); discs.sh setzt es an die Stelle von default_blockinput.c.
//
// Bei einem Abbild sorgt das System für den Vorlauf. Ein Laufwerk braucht nach einer Pause Sekunden, bis es wieder dreht, und nach jedem
// Sprung ein paar Zehntel. Liest jemand der Reihe nach, liest deshalb ein eigener Faden voraus: 48 MB, das sind bei einer Blu-ray um die zehn
// Sekunden, beim dichtesten Ultra-HD-Film drei. Ist der Vorrat voll, ruht das Laufwerk, bis ein Viertel verbraucht ist. Kleine Stücke abseits
// davon (Verzeichnisse, die Liste der Titel) gehen am Vorrat vorbei und stören ihn nicht.
#include "blockinput.h"
#include "default_blockinput.h"
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>
#include <sys/disk.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#define UNIT (128 * 1024)               // so viel auf einmal, mehr nimmt der Treiber nicht an einem Stück
#define ROOM (48ull * 1024 * 1024)
#define BACK (2ull * 1024 * 1024)       // so viel bleibt hinter der Lesestelle liegen
#define NEAR (512 * 1024)               // so weit vor dem Vorrat lohnt es sich, auf ihn zu warten
#define ENOUGH (192 * 1024)             // so viel am Stück, dann ist es ein Film
#define IDLE 3000000000ull              // wer so lange nichts daraus liest, ist woanders: dann nicht weiter auf Vorrat
#define STREAMS 2                       // ein Film und daneben ein zweiter Strom: die andere Ansicht (3D) oder der nächste Clip

typedef struct {
	uint8_t *data;                  // Ring: das Byte p der Disc steht in data[p % ROOM]
	uint64_t from, to, at;          // da ist, was zwischen from und to liegt; at: bis hierhin wurde es gebraucht
	uint64_t want, last;            // darauf wartet jemand; wann zuletzt jemand daraus las (Nanosekunden)
	unsigned number, used;          // number wechselt, wenn der Ring für etwas anderes gebraucht wird
	bool on, full;
} stream;

typedef struct {
	udfread_block_input input;
	int fd;
	bool drive, stop, run;
	stream s[STREAMS];
	struct { uint64_t next, run; unsigned used; } recent[8];        // wo zuletzt gelesen wurde
	unsigned clock;
	pthread_t thread;
	pthread_mutex_t lock;
	pthread_cond_t more, got;       // für den Faden; für die, die warten
} ahead;

static ssize_t fetch(int fd, uint8_t *to, size_t size, uint64_t at)
{
	size_t got = 0;

	while (got < size) {
		ssize_t n = pread(fd, to + got, size - got, (off_t)(at + got));

		if (n < 0 && errno == EINTR)
			continue;
		if (n <= 0)
			return got ? (ssize_t)got : n;
		got += (size_t)n;
	}
	return (ssize_t)got;
}

static uint64_t now(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }

static void *filling(void *arg)
{
	ahead *a = arg;
	uint8_t *part = malloc(UNIT);

	pthread_mutex_lock(&a->lock);
	while (!a->stop) {
		stream *s = NULL;
		uint64_t least = ROOM;

		for (int i = 0; i < STREAMS; i++) {
			stream *x = &a->s[i];
			uint64_t lead = x->to > x->at ? x->to - x->at : 0;
			bool waiting = x->want > x->to;

			if (x->full && lead < ROOM / 4 * 3 - BACK)
				x->full = false;
			if (!x->on || (!waiting && (x->full || now() - x->last > IDLE)))
				continue;
			if (!waiting && lead + BACK + UNIT > ROOM) {    // wartet jemand, muss das Älteste weichen
				x->full = true;
				continue;
			}
			if (waiting || lead < least) {
				s = x;
				least = waiting ? 0 : lead;
			}
		}
		if (!s || !part) {
			pthread_cond_wait(&a->more, &a->lock);
			continue;
		}

		unsigned number = s->number;
		uint64_t at = s->to;
		ssize_t n;

		pthread_mutex_unlock(&a->lock);
		n = fetch(a->fd, part, UNIT, at);
		pthread_mutex_lock(&a->lock);
		if (s->number == number) {
			n = n > 0 ? n / UDF_BLOCK_SIZE * UDF_BLOCK_SIZE : 0;
			if (n <= 0)
				s->on = false;          // das Ende oder ein Kratzer: wer das braucht, liest selbst und erfährt es genau
			else {
				size_t k = (size_t)(at % ROOM), first = (size_t)n < ROOM - k ? (size_t)n : (size_t)(ROOM - k);

				memcpy(s->data + k, part, first);
				memcpy(s->data, part + first, (size_t)n - first);
				s->to += (uint64_t)n;
				if (s->to - s->from > ROOM)
					s->from = s->to - ROOM;
			}
		}
		pthread_cond_broadcast(&a->got);
	}
	pthread_mutex_unlock(&a->lock);
	free(part);
	return NULL;
}

static void start(ahead *a, uint64_t at)        // ab hier voraus; der Ring, der am längsten ruht, macht Platz
{
	stream *s = &a->s[0];

	for (int i = 1; i < STREAMS; i++)
		if (!a->s[i].on ? s->on || a->s[i].used < s->used : s->on && a->s[i].used < s->used)
			s = &a->s[i];
	if (!s->data) {
		void *p = mmap(NULL, ROOM, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);

		if (p == MAP_FAILED)
			return;
		s->data = p;
	}
	if (!a->run && pthread_create(&a->thread, NULL, filling, a))
		return;
	a->run = true;
	s->number++;
	s->from = s->to = s->at = at;
	s->want = 0;
	s->on = true;
	s->full = false;
	s->used = ++a->clock;
	s->last = now();
	pthread_cond_signal(&a->more);
}

static bool stored(ahead *a, uint64_t at, uint8_t *to, size_t size)     // aus dem Vorrat; wartet, wenn es gleich kommt
{
	for (;;) {
		stream *s = NULL;

		for (int i = 0; i < STREAMS; i++) {
			stream *x = &a->s[i];

			if (x->data && at >= x->from && (at + size <= x->to || (x->on && at <= x->to + NEAR)))
				s = x;
		}
		if (!s || a->stop)
			return false;
		s->used = ++a->clock;
		s->last = now();
		if (at + size <= s->to) {
			size_t k = (size_t)(at % ROOM), first = size < ROOM - k ? size : (size_t)(ROOM - k);

			memcpy(to, s->data + k, first);
			memcpy(to + first, s->data, size - first);
			s->at = at + size;
			if (!s->full || s->to - s->at < ROOM / 4 * 3 - BACK)
				pthread_cond_signal(&a->more);
			return true;
		}
		s->at = at;             // ein kleiner Sprung nach vorn: was davor liegt, braucht niemand mehr
		if (at + size > s->want)
			s->want = at + size;
		pthread_cond_signal(&a->more);
		pthread_cond_wait(&a->got, &a->lock);
	}
}

static void follow(ahead *a, uint64_t at, size_t size)          // liest da jemand der Reihe nach?
{
	int k = 0;

	for (int i = 0; i < 8; i++) {
		if (a->recent[i].next == at && a->recent[i].run) {
			k = i;
			break;
		}
		if (a->recent[i].used < a->recent[k].used)
			k = i;
	}
	if (a->recent[k].next != at || !a->recent[k].run)
		a->recent[k].run = 0;
	a->recent[k].next = at + size;
	a->recent[k].run += size;
	a->recent[k].used = ++a->clock;
	if (a->recent[k].run >= ENOUGH) {
		a->recent[k].run = 0;
		start(a, at + size);
	}
}

static int reading(udfread_block_input *in, uint32_t lba, void *buf, uint32_t count, int flags)
{
	ahead *a = (ahead *)in;
	uint64_t at = (uint64_t)lba * UDF_BLOCK_SIZE;
	size_t size = (size_t)count * UDF_BLOCK_SIZE;
	bool kept = a->drive && size <= NEAR;
	ssize_t n;

	(void)flags;
	if (kept) {
		pthread_mutex_lock(&a->lock);
		kept = stored(a, at, buf, size);
		pthread_mutex_unlock(&a->lock);
		if (kept)
			return (int)count;
	}
	n = fetch(a->fd, buf, size, at);
	if (n < UDF_BLOCK_SIZE)
		return n < 0 ? -1 : 0;
	if (a->drive && (size_t)n == size) {
		pthread_mutex_lock(&a->lock);
		follow(a, at, size);
		pthread_mutex_unlock(&a->lock);
	}
	return (int)(n / UDF_BLOCK_SIZE);
}

static uint32_t size(udfread_block_input *in)
{
	ahead *a = (ahead *)in;
	uint64_t blocks = 0;
	uint32_t block = 0;
	off_t end;

	if (ioctl(a->fd, DKIOCGETBLOCKCOUNT, &blocks) == 0 && ioctl(a->fd, DKIOCGETBLOCKSIZE, &block) == 0)
		return (uint32_t)(blocks * block / UDF_BLOCK_SIZE);
	end = lseek(a->fd, 0, SEEK_END);
	return end < 0 ? 0 : (uint32_t)(end / UDF_BLOCK_SIZE);
}

static int closing(udfread_block_input *in)
{
	ahead *a = (ahead *)in;
	int r;

	pthread_mutex_lock(&a->lock);
	a->stop = true;
	pthread_cond_broadcast(&a->more);
	pthread_cond_broadcast(&a->got);
	pthread_mutex_unlock(&a->lock);
	if (a->run)
		pthread_join(a->thread, NULL);
	for (int i = 0; i < STREAMS; i++)
		if (a->s[i].data)
			munmap(a->s[i].data, ROOM);
	pthread_mutex_destroy(&a->lock);
	pthread_cond_destroy(&a->more);
	pthread_cond_destroy(&a->got);
	r = close(a->fd);
	free(a);
	return r;
}

udfread_block_input *block_input_new(const char *path)
{
	ahead *a = calloc(1, sizeof(*a));
	struct stat st;

	if (!a)
		return NULL;
	if ((a->fd = open(path, O_RDONLY | O_CLOEXEC)) < 0) {
		free(a);
		return NULL;
	}
	a->drive = fstat(a->fd, &st) == 0 && (S_ISCHR(st.st_mode) || S_ISBLK(st.st_mode));
	pthread_mutex_init(&a->lock, NULL);
	pthread_cond_init(&a->more, NULL);
	pthread_cond_init(&a->got, NULL);
	a->input.close = closing;
	a->input.read = reading;
	a->input.size = size;
	return &a->input;
}

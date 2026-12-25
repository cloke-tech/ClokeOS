// hci_mux.c - teilt einen Controller zwischen NimBLE (Bluetooth LE) und dem klassischen Teil
//
// NimBLE rechnet damit, allein zu sein: Eine Bestätigung für einen fremden Befehl hält es für einen Controllerfehler und setzt
// ihn zurück (ble_hs_hci.c). Deshalb ist immer höchstens ein Befehl unterwegs, und Bestätigungen gehen nur an den, der gefragt hat.
// ACL-Daten und Ereignisse einer Verbindung gehen nach ihrer Nummer; welche klassisch sind, weiß der Lesethread aus Connection
// Complete. Alles, was LE nicht betrifft, geht an den klassischen Teil.

#include <errno.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

#include "pdbt.h"
#include "classic.h"

struct qcmd {
	struct qcmd *next;
	uint16_t op;
	hci_done done;
	void *ctx;
	uint8_t len, p[255];
};

struct answer {
	hci_done done;
	void *ctx;
	int status, len;
	uint8_t ret[256];
};

static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t freed = PTHREAD_COND_INITIALIZER;
static struct { bool busy, le; uint16_t op; hci_done done; void *ctx; } cur;
static uintptr_t seq;             // zählt gesendete Befehle, damit eine alte Frist keinen neuen trifft
static bool credit = true;        // der Controller nimmt noch einen Befehl
static int le_waiting;
static struct qcmd *head, **tail = &head;
static _Atomic uint8_t classic[0x1000 / 8];
bool mux_shared;

// Rechte in der Ereignismaske, die NimBLE nicht setzt: Suche, Verbindungen, Koppeln, Schlüssel, Modus
static const uint8_t evmask[8] = { 0xff, 0xff, 0xfb, 0xff, 0x07, 0xf8, 0xbf, 0x3d };

static bool
is_classic(uint16_t h)
{
	return h < 0x1000 && (atomic_load(&classic[h / 8]) >> (h % 8) & 1);
}

static void
set_classic(uint16_t h, bool on)
{
	if (h >= 0x1000)
		return;
	if (on)
		atomic_fetch_or(&classic[h / 8], (uint8_t)(1 << (h % 8)));
	else
		atomic_fetch_and(&classic[h / 8], (uint8_t)~(1 << (h % 8)));
}

static void
run_answer(void *arg)
{
	struct answer *a = arg;

	a->done(a->ctx, a->status, a->len > 0 ? a->ret : NULL, a->len);
	free(a);
}

static void
answer(hci_done done, void *ctx, int status, const uint8_t *ret, int len)
{
	struct answer *a = done != NULL ? calloc(1, sizeof(*a)) : NULL;

	if (a == NULL)
		return;
	*a = (struct answer){ .done = done, .ctx = ctx, .status = status, .len = len < 0 ? 0 : len > 256 ? 256 : len };
	if (a->len > 0)
		memcpy(a->ret, ret, (size_t)a->len);
	dispatch_async_f(btq, a, run_answer);
}

static void send_next(void);

static void
too_late(void *arg)
{
	pthread_mutex_lock(&lock);
	if (cur.busy && !cur.le && seq == (uintptr_t)arg) {
		pdbt_log("hci: no answer to command %04x\n", cur.op);
		answer(cur.done, cur.ctx, -ETIMEDOUT, NULL, 0);
		cur.busy = false;
		pthread_cond_broadcast(&freed);
		send_next();
	}
	pthread_mutex_unlock(&lock);
}

static void
credit_again(void *arg)
{
	pthread_mutex_lock(&lock);
	if (!credit && seq == (uintptr_t)arg) {
		credit = true;
		pthread_cond_broadcast(&freed);
		send_next();
	}
	pthread_mutex_unlock(&lock);
}

// der nächste klassische Befehl, wenn gerade keiner unterwegs ist und NimBLE nicht wartet; mit gehaltener Sperre
static void
send_next(void)
{
	while (!cur.busy && credit && le_waiting == 0 && head != NULL) {
		struct qcmd *c = head;
		uint8_t b[3 + 255] = { LOBYTE(c->op), HIBYTE(c->op), c->len };

		if ((head = c->next) == NULL)
			tail = &head;
		memcpy(b + 3, c->p, c->len);
		cur.busy = true;
		cur.le = false;
		cur.op = c->op;
		cur.done = c->done;
		cur.ctx = c->ctx;
		seq++;
		snoop(PDBT_H4_CMD, false, b, 3 + (size_t)c->len);
		int r = hci_raw_send(PDBT_H4_CMD, b, 3 + (size_t)c->len);
		if (r != 0) {
			cur.busy = false;
			answer(c->done, c->ctx, r, NULL, 0);
		} else
			bt_after(4000, (void *)seq, too_late);
		free(c);
	}
}

void
mux_cmd(uint16_t op, const void *p, int len, hci_done done, void *ctx)
{
	struct qcmd *c = calloc(1, sizeof(*c));

	if (c == NULL || len > 255) {
		free(c);
		answer(done, ctx, -EINVAL, NULL, 0);
		return;
	}
	c->op = op;
	c->done = done;
	c->ctx = ctx;
	c->len = (uint8_t)len;
	if (len > 0)
		memcpy(c->p, p, (size_t)len);
	pthread_mutex_lock(&lock);
	*tail = c;
	tail = &c->next;
	send_next();
	pthread_mutex_unlock(&lock);
}

static void
do_reset(void *arg)
{
	(void)arg;
	classic_reset();
}

// ein Befehl von NimBLE: wartet auf den, der unterwegs ist. NimBLE schickt selbst nie zwei auf einmal; ist noch einer von ihm offen,
// hat es ihn aufgegeben
int
mux_le_cmd(const void *cmd, size_t len)
{
	const uint8_t *c = cmd;
	uint16_t op = LE16(c);
	uint8_t copy[3 + 255];
	struct timespec left = { 3, 0 };

	if (len < 3 || len > sizeof(copy))
		return -EINVAL;
	memcpy(copy, cmd, len);
	if (op == 0x0c01 && len >= 11)            // Set Event Mask: beide Hosts zusammen
		for (int i = 0; i < 8; i++)
			copy[3 + i] |= evmask[i];
	pthread_mutex_lock(&lock);
	le_waiting++;
	while ((cur.busy && !cur.le) || !credit)
		if (pthread_cond_timedwait_relative_np(&freed, &lock, &left) == ETIMEDOUT)
			break;
	le_waiting--;
	if (op == 0x0c03) {                       // Reset: der klassische Teil fängt von vorn an
		for (struct qcmd *q = head, *n; q != NULL; q = n) {
			n = q->next;
			answer(q->done, q->ctx, -ECANCELED, NULL, 0);
			free(q);
		}
		head = NULL;
		tail = &head;
		for (int i = 0; i < (int)sizeof(classic); i++)
			atomic_store(&classic[i], 0);
		mux_shared = false;
		dispatch_async_f(btq, NULL, do_reset);
	}
	cur.busy = true;
	cur.le = true;
	cur.op = op;
	cur.done = NULL;
	seq++;
	snoop(PDBT_H4_CMD, false, copy, len);
	int r = hci_raw_send(PDBT_H4_CMD, copy, len);
	if (r != 0)
		cur.busy = false;
	pthread_mutex_unlock(&lock);
	return r;
}

// eine Bestätigung; true: sie gehört nicht NimBLE
static bool
acked(uint16_t op, uint8_t credits, int status, const uint8_t *ret, int len)
{
	bool ours = true;

	pthread_mutex_lock(&lock);
	credit = credits > 0;
	if (cur.busy && cur.op == op) {
		if (cur.le)
			ours = false;
		else
			answer(cur.done, cur.ctx, status, ret, len);
		cur.busy = false;
	}
	if (credit)
		pthread_cond_broadcast(&freed);
	else
		bt_after(1000, (void *)seq, credit_again);
	// NimBLEs Antwort muss vor unserem nächsten Befehl nicht verarbeitet sein, nur vor seiner Bestätigung
	send_next();
	pthread_mutex_unlock(&lock);
	return ours;
}

struct packet { int n; uint8_t b[]; };

static void
run_packet(void *arg)
{
	struct packet *p = arg;

	classic_packet(p->b, p->n);
	free(p);
}

static void
post(const uint8_t *b, int n)
{
	struct packet *p = malloc(sizeof(*p) + (size_t)n);

	if (p == NULL)
		return;
	p->n = n;
	memcpy(p->b, b, (size_t)n);
	dispatch_async_f(btq, p, run_packet);
}

int
mux_rx(uint8_t *b, int n)
{
	uint8_t *e = b + 1;

	snoop(b[0], true, b + 1, (size_t)n - 1);
	if (b[0] == PDBT_H4_ACL) {
		if (n < 5 || !is_classic(LE16(e) & 0x0fff))
			return n;
		post(b, n);
		return 0;
	}
	if (b[0] != PDBT_H4_EVT || n < 3)
		return n;
	switch (e[0]) {
	case 0x0e:                        // Command Complete
		if (n < 6)
			return 0;
		if (LE16(e + 3) == 0x1005 && n >= 13 && e[5] == 0) {
			// NimBLE fragt danach nur, wenn LE keine eigenen Puffer hat: Dann bekommt es zwei, den Rest der klassische Teil
			pthread_mutex_lock(&lock);
			if (cur.busy && cur.le && LE16(e + 9) > 4) {
				mux_shared = true;
				e[9] = 2;
				e[10] = 0;
			}
			pthread_mutex_unlock(&lock);
		}
		return acked(LE16(e + 3), e[2], n > 6 ? e[5] : 0, e + 5, n - 6) ? 0 : n;
	case 0x0f:                        // Command Status
		if (n < 7)
			return 0;
		return acked(LE16(e + 4), e[3], e[2], NULL, 0) ? 0 : n;
	case 0x3e:                        // LE
	case 0x10:                        // Hardwarefehler: NimBLE setzt zurück
	case 0x1a:
	case 0xff:
		return n;
	case 0x03:                        // Connection Complete, ACL
		if (n >= 14 && e[2] == 0 && e[11] == 1)
			set_classic(LE16(e + 3), true);
		break;
	case 0x05: {                      // Disconnection Complete
		uint16_t h = n >= 6 ? LE16(e + 3) & 0x0fff : 0xffff;
		if (!is_classic(h))
			return n;
		if (e[2] == 0)
			set_classic(h, false);
		break;
	}
	case 0x08:                        // Encryption Change
	case 0x30:                        // Encryption Key Refresh Complete
	case 0x0c:                        // Read Remote Version Complete
		if (n >= 6 && !is_classic(LE16(e + 3) & 0x0fff))
			return n;
		break;
	case 0x13: {                      // Number Of Completed Packets: kann beide betreffen
		uint8_t cl[256] = { PDBT_H4_EVT, 0x13, 0, 0 };
		int nc = 0, nl = 0;
		for (int i = 0; i < e[2] && 3 + 4 * (i + 1) < n; i++) {
			const uint8_t *p = e + 3 + 4 * i;
			if (is_classic(LE16(p) & 0x0fff))
				memcpy(cl + 4 + 4 * nc++, p, 4);
			else
				memmove(e + 3 + 4 * nl++, p, 4);
		}
		if (nc > 0) {
			cl[2] = (uint8_t)(1 + 4 * nc);
			cl[3] = (uint8_t)nc;
			post(cl, 4 + 4 * nc);
		}
		if (nl == 0)
			return 0;
		e[1] = (uint8_t)(1 + 4 * nl);
		e[2] = (uint8_t)nl;
		return 4 + 4 * nl;
	}
	}
	post(b, n);
	return 0;
}

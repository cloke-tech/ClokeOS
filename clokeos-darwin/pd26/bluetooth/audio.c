// audio.c - bringt den Ton von coreaudiod zum Kopfhörer
//
// Ein verbundener Kopfhörer ist in coreaudiod ein Ausgang wie jeder andere. coreaudiod gibt den Takt vor und legt je 512 Frames in einen
// gemeinsamen Ring; der Thread hier rechnet den Raumklang hinein und reicht sie an avdtp.c weiter. Spielt niemand, schläft er.

#include <math.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <mach/mach_vm.h>
#include <servers/bootstrap.h>

#include "../coreaudiod/PDAudioServer.h"
#include "classic.h"
#include "spatial.h"

#define PERIOD 512
const char *audio_test_file;               // für Tests: roher Ton (f32, Stereo) statt coreaudiod

static struct output {
	struct output *next;
	struct dev *d;
	int rate;
	atomic_bool gone;
	bool lost;
	struct pd_audio_output_ring *ring;
	size_t size;
	semaphore_t wake;
	mach_port_t session;
	uint32_t device;
	// btq schreibt, der Thread liest
	_Atomic float yaw, pitch;
	_Atomic int spatial;
	struct spatial s;
	float volume;                      // zuletzt an den Kopfhörer oder von ihm
} *outputs;

struct period { struct output *o; int n; float s[2 * PERIOD]; };

static struct output *
find(const struct dev *d)
{
	struct output *o = outputs;

	while (o != NULL && (o->d != d || atomic_load(&o->gone)))
		o = o->next;
	return o;
}

static void
send_period(void *arg)
{
	struct period *p = arg;

	if (!atomic_load(&p->o->gone))
		a2dp_pcm(p->o->d, p->s, p->n);
	free(p);
}

static void
started(void *arg)
{
	struct output *o = arg;

	if (!atomic_load(&o->gone))
		a2dp_play(o->d, true);
}

static void
stopped(void *arg)
{
	struct output *o = arg;

	if (!atomic_load(&o->gone))
		a2dp_play(o->d, false);
}

static void
volume_set(void *arg)
{
	struct output *o = arg;

	if (atomic_load(&o->gone) || o->ring == NULL)
		return;
	float v = o->ring->volume;
	if (fabsf(v - o->volume) < 0.004f)
		return;
	o->volume = v;
	avrcp_volume(o->d, v);
}

static void
again(struct dev *d)
{
	if (d->a.attached && find(d) == NULL)
		audio_attach(d);
}

// auf btq, nach allem, was der Thread noch geschickt hat
static void
finish(void *arg)
{
	struct output *o = arg, **q = &outputs;

	while (*q != NULL && *q != o)
		q = &(*q)->next;
	if (*q == o)
		*q = o->next;
	if (o->ring != NULL)
		mach_vm_deallocate(mach_task_self(), (mach_vm_address_t)(uintptr_t)o->ring, o->size);
	if (o->wake != MACH_PORT_NULL)
		mach_port_deallocate(mach_task_self(), o->wake);
	if (o->session != MACH_PORT_NULL)
		mach_port_deallocate(mach_task_self(), o->session);     // coreaudiod nimmt den Ausgang weg
	if (o->lost && !atomic_load(&o->gone)) {
		pdbt_log("audio: coreaudiod went away\n");
		dev_after(o->d, 1500, again);
	}
	free(o);
}

static void
out(struct output *o, const float *from, int n)
{
	struct period *p = malloc(sizeof(*p));

	if (p == NULL)
		return;
	p->o = o;
	p->n = n;
	memcpy(p->s, from, (size_t)n * 2 * sizeof(float));
	int mode = atomic_load(&o->spatial);
	spatial_run(&o->s, p->s, n, mode == 2 ? atomic_load(&o->yaw) : 0.0f, mode == 2 ? atomic_load(&o->pitch) : 0.0f, mode != 0);
	dispatch_async_f(btq, p, send_period);
}

static void *
feed(void *arg)
{
	struct output *o = arg;
	struct pd_audio_output_ring *r = o->ring;
	uint64_t at = r->writeFrame;
	uint32_t running = 0;
	float volume = -1.0f;
	float b[2 * PERIOD];

	for (;;) {
		if (running != r->running) {
			running = r->running;
			at = r->writeFrame;
			dispatch_async_f(btq, o, running ? started : stopped);
		}
		if (volume != r->volume) {
			volume = r->volume;
			dispatch_async_f(btq, o, volume_set);
		}
		uint64_t w = r->writeFrame;
		__sync_synchronize();
		if (w - at > r->frames)            // zu lange nicht drangekommen
			at = w - r->frames / 2;
		for (; w - at >= PERIOD; at += PERIOD) {
			for (int f = 0; f < PERIOD; f++) {
				const float *s = &r->data[((at + (uint64_t)f) % r->frames) * r->channels];
				b[2 * f] = s[0];
				b[2 * f + 1] = s[1];
			}
			out(o, b, PERIOD);
		}
		kern_return_t kr = semaphore_wait(o->wake);
		if (atomic_load(&o->gone))
			break;
		if (kr != KERN_SUCCESS && kr != KERN_ABORTED) {
			o->lost = true;
			break;
		}
	}
	dispatch_async_f(btq, o, finish);
	return NULL;
}

static void *
feed_file(void *arg)
{
	struct output *o = arg;
	FILE *f = fopen(audio_test_file, "r");
	mach_timebase_info_data_t tb;
	float b[2 * PERIOD];
	size_t n;

	mach_timebase_info(&tb);
	uint64_t next = mach_absolute_time(), step = (uint64_t)(1e9 * PERIOD / o->rate * tb.denom / tb.numer);
	dispatch_async_f(btq, o, started);
	mach_wait_until(next += (uint64_t)(3e8 * tb.denom / tb.numer));       // der Kopfhörer braucht einen Augenblick
	while (f != NULL && !atomic_load(&o->gone) && (n = fread(b, 8, PERIOD, f)) > 0) {
		out(o, b, (int)n);
		mach_wait_until(next += step);
	}
	dispatch_async_f(btq, o, stopped);
	if (f != NULL)
		fclose(f);
	while (!atomic_load(&o->gone))
		semaphore_wait(o->wake);
	dispatch_async_f(btq, o, finish);
	return NULL;
}

// den Ausgang in coreaudiod anmelden
static kern_return_t
add_output(struct output *o)
{
	const struct dev *d = o->d;
	mach_port_t server = MACH_PORT_NULL, reply = mig_get_reply_port();
	union {
		pd_audio_add_output_msg q;
		struct { pd_audio_add_output_reply r; mach_msg_trailer_t t; } a;
	} m;
	char s[18];
	kern_return_t kr = bootstrap_look_up(bootstrap_port, kPDAudioServerName, &server);

	if (kr != KERN_SUCCESS)
		return kr;
	memset(&m, 0, sizeof(m));
	m.q.header.msgh_bits = MACH_MSGH_BITS(MACH_MSG_TYPE_COPY_SEND, MACH_MSG_TYPE_MAKE_SEND_ONCE);
	m.q.header.msgh_remote_port = server;
	m.q.header.msgh_local_port = reply;
	m.q.header.msgh_size = sizeof(m.q);
	m.q.header.msgh_id = kPDAudioServerAddOutput;
	m.q.sampleRate = (uint32_t)o->rate;
	m.q.channels = 2;
	// gemeldete Verzögerung der Kopfhörer, sonst was üblich ist; dazu unsere eigene
	m.q.latencyFrames = (uint32_t)((d->a.delay > 0 ? d->a.delay / 10000.0 : 0.18) * o->rate) + 3 * PERIOD;
	m.q.flags = kPDAudioOutputTakesOver | (d->v.absvol ? kPDAudioOutputOwnVolume : 0);
	m.q.volume = d->v.absvol && d->v.volume >= 0 ? (float)d->v.volume / 127.0f : -1.0f;
	snprintf(m.q.uid, sizeof(m.q.uid), "bluetooth:%s", addr_text(d->addr, s));
	snprintf(m.q.name, sizeof(m.q.name), "%s", d->name[0] != 0 ? d->name : "Bluetooth");
	snprintf(m.q.manufacturer, sizeof(m.q.manufacturer), "Bluetooth");
	kr = mach_msg(&m.q.header, MACH_SEND_MSG | MACH_RCV_MSG | MACH_SEND_TIMEOUT | MACH_RCV_TIMEOUT, sizeof(m.q), sizeof(m.a), reply, 2000,
	    MACH_PORT_NULL);
	mach_port_deallocate(mach_task_self(), server);
	if (kr != KERN_SUCCESS) {
		mig_dealloc_reply_port(reply);
		return kr;
	}
	if (m.a.r.header.msgh_id != kPDAudioServerAddOutputReply || !(m.a.r.header.msgh_bits & MACH_MSGH_BITS_COMPLEX) || m.a.r.status != 0) {
		kr = m.a.r.header.msgh_size >= sizeof(m.a.r) && m.a.r.status != 0 ? m.a.r.status : KERN_NOT_SUPPORTED;
		mach_msg_destroy(&m.a.r.header);
		return kr;
	}
	mach_vm_address_t at = 0;
	kr = mach_vm_map(mach_task_self(), &at, m.a.r.ringSize, 0, VM_FLAGS_ANYWHERE, m.a.r.ring.name, 0, FALSE, VM_PROT_READ | VM_PROT_WRITE,
	    VM_PROT_READ | VM_PROT_WRITE, VM_INHERIT_NONE);
	mach_port_deallocate(mach_task_self(), m.a.r.ring.name);
	o->wake = m.a.r.wake.name;
	o->session = m.a.r.session.name;
	o->device = m.a.r.device;
	if (kr == KERN_SUCCESS) {
		o->ring = (struct pd_audio_output_ring *)(uintptr_t)at;
		o->size = m.a.r.ringSize;
		if (o->ring->channels != 2 || o->ring->frames < 2 * PERIOD ||
		    o->size < sizeof(*o->ring) + (size_t)o->ring->frames * 2 * sizeof(float))
			kr = KERN_NOT_SUPPORTED;
		else
			o->volume = o->ring->volume;       // die kennt der Kopfhörer schon oder bringt seine eigene mit
	}
	return kr;
}

void
audio_attach(struct dev *d)
{
	struct output *o;
	pthread_t t;
	pthread_attr_t attr;
	struct sched_param sp = { .sched_priority = 47 };
	kern_return_t kr = KERN_SUCCESS;

	if (find(d) != NULL || (o = calloc(1, sizeof(*o))) == NULL)
		return;
	o->d = d;
	o->rate = d->a.rate;
	o->volume = -1.0f;
	atomic_store(&o->spatial, d->spatial);
	spatial_init(&o->s, o->rate);
	if (audio_test_file != NULL)
		semaphore_create(mach_task_self(), &o->wake, SYNC_POLICY_FIFO, 0);
	else
		kr = add_output(o);
	if (kr != KERN_SUCCESS) {
		pdbt_log("audio: coreaudiod takes no output: %s (0x%x)\n", mach_error_string(kr), kr);
		atomic_store(&o->gone, true);
		finish(o);
		dev_after(d, 3000, again);
		return;
	}
	pthread_attr_init(&attr);
	pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
	if (pthread_attr_setschedpolicy(&attr, SCHED_RR) == 0)
		pthread_attr_setschedparam(&attr, &sp);
	void *(*fn)(void *) = audio_test_file != NULL ? feed_file : feed;
	int r = pthread_create(&t, &attr, fn, o);
	pthread_attr_destroy(&attr);
	if (r != 0 && pthread_create(&t, NULL, fn, o) != 0) {
		atomic_store(&o->gone, true);
		finish(o);
		return;
	}
	o->next = outputs;
	outputs = o;
}

void
audio_detach(struct dev *d)
{
	struct output *o = find(d);

	if (o == NULL)
		return;
	if (d->a.play)
		media_key(0x46);                   // nicht plötzlich aus den Lautsprechern weiterspielen
	d->a.play = false;
	atomic_store(&o->gone, true);
	semaphore_signal(o->wake);
}

void
audio_pose(struct dev *d)
{
	struct output *o = find(d);

	if (o == NULL)
		return;
	atomic_store(&o->yaw, d->p.yaw);
	atomic_store(&o->pitch, d->p.pitch);
}

void
audio_spatial(struct dev *d)
{
	struct output *o = find(d);

	if (o != NULL)
		atomic_store(&o->spatial, d->spatial);
}

void
audio_own_volume(struct dev *d, bool own)
{
	struct output *o = find(d);

	if (o != NULL && o->ring != NULL)
		o->ring->ownVolume = own;
}

void
audio_volume(struct dev *d, float v)
{
	struct output *o = find(d);
	mach_port_t server = MACH_PORT_NULL;

	if (o == NULL || o->ring == NULL)
		return;
	o->volume = v;
	if (bootstrap_look_up(bootstrap_port, kPDAudioServerName, &server) != KERN_SUCCESS)
		return;
	pd_audio_set_msg m = { .what = kPDAudioSetVolume, .device = o->device, .scalar = v };
	m.header.msgh_bits = MACH_MSGH_BITS(MACH_MSG_TYPE_COPY_SEND, 0);
	m.header.msgh_remote_port = server;
	m.header.msgh_size = sizeof(m);
	m.header.msgh_id = kPDAudioServerSet;
	mach_msg(&m.header, MACH_SEND_MSG | MACH_SEND_TIMEOUT, sizeof(m), 0, MACH_PORT_NULL, 100, MACH_PORT_NULL);
	mach_port_deallocate(mach_task_self(), server);
}

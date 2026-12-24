// play.c - ein Programm, das Ton abspielt, wie es PDs CoreAudio tut: play [Datei f32 Stereo] [Lautstärke] [Gerät wählen: Kennung]
// zeigt vorher, welche Ausgänge es gibt und welcher der voreingestellte ist
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <servers/bootstrap.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "../../coreaudiod/PDAudioServer.h"

static mach_port_t server;
static union { mach_msg_header_t h; pd_audio_connect_msg c; pd_audio_connect_reply cr; pd_audio_state_reply s; pd_audio_set_msg set; char b[sizeof(pd_audio_state_reply) + 256]; } m;

static int
call(mach_msg_id_t id, size_t size)
{
	mach_port_t r = mig_get_reply_port();
	m.h.msgh_bits = MACH_MSGH_BITS(MACH_MSG_TYPE_COPY_SEND, MACH_MSG_TYPE_MAKE_SEND_ONCE);
	m.h.msgh_remote_port = server;
	m.h.msgh_local_port = r;
	m.h.msgh_size = (mach_msg_size_t)size;
	m.h.msgh_id = id;
	return mach_msg(&m.h, MACH_SEND_MSG | MACH_RCV_MSG | MACH_RCV_TIMEOUT, (mach_msg_size_t)size, sizeof(m), r, 3000, MACH_PORT_NULL);
}

int
main(int argc, char **argv)
{
	mach_vm_address_t at = 0;
	uint32_t def = 0, pick = 0;

	if (bootstrap_look_up(bootstrap_port, kPDAudioServerName, &server) != 0 || call(kPDAudioServerGetState, sizeof(pd_audio_get_state_msg)) != 0)
		return puts("kein coreaudiod"), 1;
	def = m.s.defaultOutput;
	for (uint32_t i = 0; i < m.s.count; i++) {
		const struct pd_audio_device_info *d = &m.s.devices[i];
		printf("%s%s|%s|%u|%.2f|%s\n", d->id == def ? "*" : " ", d->uid, d->name, d->sampleRate, d->volume, d->flags & kPDAudioDeviceRunning ? "spielt" : "still");
		if (argc > 3 && strcmp(argv[3], d->uid) == 0)
			pick = d->id;
	}
	fflush(stdout);
	if (pick != 0) {
		m.set = (pd_audio_set_msg){ .what = kPDAudioSetDefaultOutput, .device = pick };
		call(kPDAudioServerSet, sizeof(pd_audio_set_msg));
	}
	if (argc > 2 && atof(argv[2]) >= 0) {
		m.set = (pd_audio_set_msg){ .what = kPDAudioSetVolume, .device = pick != 0 ? pick : def, .scalar = (float)atof(argv[2]) };
		call(kPDAudioServerSet, sizeof(pd_audio_set_msg));
	}
	if (argc < 2 || strcmp(argv[1], "-") == 0)
		return 0;
	memset(&m, 0, sizeof(m));
	if (call(kPDAudioServerConnect, sizeof(pd_audio_connect_msg)) != 0 || m.cr.status != 0)
		return puts("keine Verbindung"), 1;
	pd_audio_connect_reply r = m.cr;
	size_t size = round_page(pd_audio_ring_size(r.channels, r.ringFrames));
	if (mach_vm_map(mach_task_self(), &at, size, 0, VM_FLAGS_ANYWHERE, r.ring.name, 0, FALSE, 3, 3, VM_INHERIT_NONE) != 0)
		return puts("kein Ring"), 1;
	struct pd_audio_ring *k = (struct pd_audio_ring *)at;
	FILE *f = fopen(argv[1], "r");
	float b[2];
	int more = 1;
	while (more || k->writeFrame > k->readFrame) {
		while (more && k->writeFrame - k->readFrame < k->frames) {
			if (fread(b, 8, 1, f) != 1) { more = 0; break; }
			k->data[(k->writeFrame % k->frames) * k->channels] = b[0];
			k->data[(k->writeFrame % k->frames) * k->channels + 1] = b[1];
			__sync_synchronize();
			k->writeFrame++;
		}
		k->running = 1;
		mach_timespec_t t = { 1, 0 };
		if (semaphore_timedwait(r.wake.name, t) == KERN_OPERATION_TIMED_OUT && k->readFrame == 0)
			return puts("niemand holt den Ton ab"), 1;
	}
	k->running = 0;
	return 0;
}

// addout.c - Gegenprobe zur Anmeldung eines Ausgangs in coreaudiod: nur ein Dienst mit denselben Rechten darf das, sonst könnte
// jedes Programm mithören, was die anderen spielen.  addout [sekunden]: anmelden, Antwort zeigen, so lange bleiben
#include <mach/mach.h>
#include <mach/mig_errors.h>
#include <servers/bootstrap.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include "PDAudioServer.h"

int main(int argc, char **argv)
{
	mach_port_t server = MACH_PORT_NULL, reply = mig_get_reply_port();
	union {
		pd_audio_add_output_msg q;
		struct { pd_audio_add_output_reply r; mach_msg_trailer_t t; } a;
	} m = { 0 };
	kern_return_t kr = bootstrap_look_up(bootstrap_port, kPDAudioServerName, &server);

	if (kr != KERN_SUCCESS)
		return printf("uid %d: coreaudiod nicht erreichbar: %d\n", geteuid(), kr), 2;
	m.q.header.msgh_bits = MACH_MSGH_BITS(MACH_MSG_TYPE_COPY_SEND, MACH_MSG_TYPE_MAKE_SEND_ONCE);
	m.q.header.msgh_remote_port = server;
	m.q.header.msgh_local_port = reply;
	m.q.header.msgh_size = sizeof(m.q);
	m.q.header.msgh_id = kPDAudioServerAddOutput;
	m.q.sampleRate = 48000;
	m.q.channels = 2;
	m.q.flags = kPDAudioOutputTakesOver;
	m.q.volume = -1;
	snprintf(m.q.uid, sizeof(m.q.uid), "test:%d", geteuid());
	snprintf(m.q.name, sizeof(m.q.name), "Test %d", geteuid());
	snprintf(m.q.manufacturer, sizeof(m.q.manufacturer), "Test");
	kr = mach_msg(&m.q.header, MACH_SEND_MSG | MACH_RCV_MSG | MACH_SEND_TIMEOUT | MACH_RCV_TIMEOUT, sizeof(m.q), sizeof(m.a), reply, 2000, MACH_PORT_NULL);
	if (kr != KERN_SUCCESS)
		return printf("uid %d: keine Antwort: %x\n", geteuid(), kr), 2;
	int complex = (m.a.r.header.msgh_bits & MACH_MSGH_BITS_COMPLEX) != 0;
	printf("uid %d: Antwort %d, Puffer %s\n", geteuid(), complex ? 0 : m.a.r.status, complex ? "bekommen" : "nein");
	fflush(stdout);
	sleep(argc > 1 ? (unsigned)atoi(argv[1]) : 0);
	return complex ? 0 : 1;
}

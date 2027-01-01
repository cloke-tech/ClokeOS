/*
 * tux-audio: Ton der Linux-Programme an die Tonausgabe von ClokeOS (coreaudiod: Lautsprecher, USB, Bluetooth, Lautstärke der Menüleiste).
 *
 * tux-session startet es hinter parec: rohes PCM (s16le, 48000 Hz, 2 Kanäle) kommt auf der Standardeingabe, im Takt der Uhr des
 * Null-Sinks von PulseAudio. Dieser Takt und der des Ausgangs laufen auseinander, darum ein Ringpuffer mit Mindest- und Höchstfüllung.
 * Bei Stille hält der Ausgang an, damit Tonkarte und Rechner schlafen können.
 *
 * Ohne Ausgang geht der Ton in einer VM an TUX_AUDIO_HOST:TUX_AUDIO_PORT (tools/audio_sink.py auf dem Mac), auf einem echten Rechner
 * nirgendwohin: dort wäre 10.0.2.2 irgendein fremder Rechner im Netz.
 *
 *   tux-audio [-v]      -v: jede Sekunde eine Zeile (Spitzenwert, Füllung, Lücken)
 */
#include <AudioToolbox/AudioToolbox.h>
#include <CoreAudio/CoreAudio.h>
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <poll.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/sysctl.h>
#include <time.h>
#include <unistd.h>

#define RATE 48000
#define RING 32768            /* Frames, Zweierpotenz */
#define FILL (RATE / 25)      /* 40 ms sammeln, bevor es losgeht */
#define MOST (RATE / 5)       /* mehr als 200 ms: überspringen, sonst hinkt der Ton dem Bild nach */
#define QUIET (RATE * 2)      /* nach 2 s Stille anhalten */

static float ring[RING][2];
static _Atomic uint64_t head, tail;   /* geschrieben, gespielt */
static _Atomic bool filling = true;
static _Atomic unsigned gaps;
static AudioUnit unit;
static bool running;

static OSStatus render(void *arg, AudioUnitRenderActionFlags *flags, const AudioTimeStamp *ts, UInt32 bus, UInt32 frames, AudioBufferList *out) {
	float *o = out->mBuffers[0].mData;
	uint64_t t = atomic_load(&tail), h = atomic_load(&head);
	if (h - t > MOST) t = h - FILL;
	if (filling && h - t >= FILL) filling = false;
	UInt32 n = 0;
	if (!filling)
		for (; n < frames && t < h; n++, t++) o[2 * n] = ring[t % RING][0], o[2 * n + 1] = ring[t % RING][1];
	if (n < frames) {
		memset(o + 2 * n, 0, (frames - n) * 8);
		if (!filling) filling = true, gaps++;
	}
	atomic_store(&tail, t);
	return noErr;
}

static AudioDeviceID output(void) {
	AudioObjectPropertyAddress a = { kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal, 0 };
	AudioDeviceID d = 0;
	UInt32 size = sizeof d;
	return AudioObjectGetPropertyData(kAudioObjectSystemObject, &a, 0, NULL, &size, &d) == noErr ? d : 0;
}

static void unit_close(void) {
	if (!unit) return;
	if (running) AudioOutputUnitStop(unit);
	AudioUnitUninitialize(unit);
	AudioComponentInstanceDispose(unit);
	unit = NULL, running = false;
}

static bool unit_open(void) {
	AudioComponentDescription d = { kAudioUnitType_Output, kAudioUnitSubType_DefaultOutput, kAudioUnitManufacturer_Apple, 0, 0 };
	AudioStreamBasicDescription f = { RATE, kAudioFormatLinearPCM, kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, 8, 1, 8, 2, 32, 0 };
	AURenderCallbackStruct cb = { render, NULL };
	AudioComponent c = AudioComponentFindNext(NULL, &d);
	if (!c || AudioComponentInstanceNew(c, &unit) != noErr) return unit = NULL, false;
	if (AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &f, sizeof f) == noErr &&
	    AudioUnitSetProperty(unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &cb, sizeof cb) == noErr &&
	    AudioUnitInitialize(unit) == noErr) return true;
	unit_close();
	return false;
}

static bool in_vm(void) {
	int v = 0;
	size_t n = sizeof v;
	if (getenv("TUX_AUDIO_HOST")) return true;   /* ausdrücklich gewünscht */
	if (sysctlbyname("kern.hv_vmm_present", &v, &n, NULL, 0) == 0 && v) return true;
#ifdef __x86_64__
	unsigned a = 1, b, c, d;
	__asm__("cpuid" : "+a"(a), "=b"(b), "=c"(c), "=d"(d));
	return c >> 31;
#else
	return false;
#endif
}

static int host_open(void) {
	const char *h = getenv("TUX_AUDIO_HOST"), *p = getenv("TUX_AUDIO_PORT");
	struct sockaddr_in a = { .sin_family = AF_INET, .sin_port = htons(p ? atoi(p) : 8733) };
	int s, e = 0, on = 1;
	socklen_t n = sizeof e;
	if (inet_pton(AF_INET, h ? h : "10.0.2.2", &a.sin_addr) != 1 || (s = socket(AF_INET, SOCK_STREAM, 0)) < 0) return -1;
	fcntl(s, F_SETFD, FD_CLOEXEC);
	fcntl(s, F_SETFL, O_NONBLOCK);
	setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof on);
	if (connect(s, (struct sockaddr *)&a, sizeof a) == 0) return s;
	struct pollfd pf = { s, POLLOUT, 0 };
	if (errno == EINPROGRESS && poll(&pf, 1, 300) == 1 && getsockopt(s, SOL_SOCKET, SO_ERROR, &e, &n) == 0 && !e) return s;
	close(s);
	return -1;
}

int main(int argc, char **argv) {
	bool verbose = argc > 1 && !strcmp(argv[1], "-v"), vm = in_vm();
	int host = -1, peak = 0;
	unsigned quiet = QUIET, since = 0;
	time_t looked = 0;
	AudioDeviceID dev = 0;
	static int16_t in[2048][2];
	size_t have = 0;
	signal(SIGPIPE, SIG_IGN);
	for (;;) {
		ssize_t got = read(0, (char *)in + have, sizeof in - have);
		if (got < 0 && errno == EINTR) continue;
		if (got <= 0) break;
		have += got;
		unsigned n = have / 4;
		/* Ausgang suchen: Kopfhörer kommen und gehen, auch die Tonkarte kann später erscheinen als die Anmeldung */
		if (time(NULL) != looked) {
			looked = time(NULL);
			AudioDeviceID d = output();
			if (d != dev) {
				if (verbose || !dev || !d) fprintf(stderr, "tux-audio: Ausgang %u -> %u\n", dev, d);
				unit_close();
				dev = d;
			}
			if (dev && host >= 0) close(host), host = -1;
			if (!dev && vm && host < 0 && quiet < QUIET) host = host_open();
		}
		uint64_t h = atomic_load(&head);
		for (unsigned i = 0; i < n; i++) {
			int v = abs(in[i][0]) > abs(in[i][1]) ? abs(in[i][0]) : abs(in[i][1]);
			if (v > peak) peak = v;
			quiet = v > 1 ? 0 : quiet < QUIET ? quiet + 1 : quiet;
			ring[(h + i) % RING][0] = in[i][0] / 32768.f, ring[(h + i) % RING][1] = in[i][1] / 32768.f;
		}
		if (dev && quiet < QUIET) {
			atomic_store(&head, h + n);
			if (!running && (unit || unit_open())) {
				atomic_store(&tail, h), filling = true;
				running = AudioOutputUnitStart(unit) == noErr;
			}
		} else if (running) {
			AudioOutputUnitStop(unit);
			running = false;
		}
		/* der Empfänger auf dem Mac spielt im Takt der Daten: auch die Stille schicken, bei vollem Puffer verwerfen */
		if (host >= 0 && send(host, in, n * 4, 0) < 0 && errno != EAGAIN && errno != ENOBUFS) close(host), host = -1;
		have -= n * 4;
		if (have) memmove(in, (char *)in + n * 4, have);
		if ((since += n) >= RATE) {
			if (verbose) fprintf(stderr, "tux-audio: Spitze %d, Füllung %lld, Lücken %u, %s\n", peak, (long long)(atomic_load(&head) - atomic_load(&tail)),
			                     atomic_load(&gaps), running ? "spielt" : host >= 0 ? "zum Mac" : "still");
			since = 0, peak = 0;
		}
	}
	unit_close();
	return 0;
}

// tux – Grafikkarte: /dev/dri ist auf ClokeOS PureDarwins DRM (Linux-Treiber im Kernel, in einer VM PDDRMvirtio). Aufrufe und Strukturen sind die
// von Linux, nur die Nummer eines ioctl schreibt Darwin anders. Die Linux-Mesa bekommt so dieselbe Karte wie der Compositor, und ihre Puffer
// gehen als dma-buf ohne Umweg über den Speicher ins Fenster.
#include "tux.h"
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <unistd.h>

#define L_CLOEXEC 02000000
#define DRI_MAJOR 226   // so heißt DRM unter Linux, libdrm prüft es

// Hauptnummer der DRM-Geräte auf Darwin, -1 ohne Treiber
static int dri_major(void)
{
	static int m = -2;
	if (m == -2) {
		int v = -1;
		size_t n = sizeof v;
		m = sysctlbyname("kern.pd_dri.major", &v, &n, NULL, 0) == 0 ? v : -1;
	}
	return m;
}

// Jedes Öffnen bekommt auf Darwin eine eigene Nebennummer (Platz << 8 | Nummer der Karte), Linux kennt nur die Nummer der Karte
void tux_gpu_rdev(mode_t mode, unsigned *ma, unsigned *mi)
{
	if (S_ISCHR(mode) && dri_major() >= 0 && *ma == (unsigned)dri_major()) { *ma = DRI_MAJOR; *mi &= 0xff; }
}

// 'd' DRM, 'b' dma-buf, '>' sync_file. Linux: Bit 30 schreiben, Bit 31 lesen; Darwin andersherum, dazu ein eigenes Bit für "ohne Daten"
int tux_gpu_ioctl(int fd, uint32_t req, void *arg, long *ret)
{
	unsigned type = req >> 8 & 0xff;
	if (type != 'd' && type != 'b' && type != '>') return 0;
	unsigned long r = req & 0x1fffffff;
	if (!(req >> 30)) r |= IOC_VOID;
	if (req & 1u << 30) r |= IOC_IN;
	if (req & 1u << 31) r |= IOC_OUT;
	if (type == 'd' && (req & 0xff) == 0x2d) {   // PRIME_HANDLE_TO_FD {handle, flags, fd}: O_CLOEXEC hat eine andere Zahl
		uint32_t a[3];
		memcpy(a, arg, sizeof a);
		a[1] = (a[1] & ~(uint32_t)L_CLOEXEC) | (a[1] & L_CLOEXEC ? O_CLOEXEC : 0);
		int e = ioctl(fd, r, a);
		if (!e) ((uint32_t *)arg)[2] = a[2];
		*ret = e ? -tux_errno(errno) : 0;
		return 1;
	}
	int e = ioctl(fd, r, arg);
	*ret = e < 0 ? -tux_errno(errno) : e;
	if (e < 0 && tux_trace) fprintf(stderr, "tux: DRM-ioctl 0x%x -> %s\n", req, strerror(errno));
	return 1;
}

// Kann die Linux-Mesa die Karte nehmen? Der Compositor nennt in $XDG_RUNTIME_DIR/argon-gpu die, auf der er selbst zeichnet; rechnet er
// auf dem Prozessor (vorsichtiger Start, kein Treiber), gibt es die Datei nicht, und Programme sollen es ihm gleichtun.
int tux_gpu_usable(const char *runtime)
{
	char p[1100], node[128] = "";
	struct stat st;
	const char *off = getenv("TUX_GPU");   // TUX_GPU=0 oder die Datei /etc/tux-no-gpu im Linux-Baum: alles auf dem Prozessor
	snprintf(p, sizeof p, "%s/etc/tux-no-gpu", tux_root);
	if ((off && !strcmp(off, "0")) || !access(p, F_OK)) return 0;
	snprintf(p, sizeof p, "/var/run/user/%u/tux-input/sys/class/drm", getuid());   // ohne den Dienst tux-input findet Mesa keinen Treiber zur Karte
	if (access(p, F_OK)) return 0;
	snprintf(p, sizeof p, "%s/argon-gpu", runtime);
	FILE *f = fopen(p, "r");
	if (!f) return 0;
	if (fgets(node, sizeof node, f)) node[strcspn(node, "\n")] = 0;
	fclose(f);
	return !strncmp(node, "/dev/dri/", 9) && !stat(node, &st) && S_ISCHR(st.st_mode) && !access(node, R_OK | W_OK);
}

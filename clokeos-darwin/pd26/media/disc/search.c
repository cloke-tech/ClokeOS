// search.c - ClokeOS: wo libdvdread und libbluray nach Bibliotheken suchen, die der Nutzer selbst installiert hat (libdvdcss, libaacs,
// libbdplus, libmmbd von MakeMKV). ClokeOS bringt keine davon mit. discs.sh ersetzt damit deren Aufruf von dlopen.
#undef dlopen
#include <dlfcn.h>
#include <stdio.h>
#include <string.h>

void *cloke_disc_dlopen(const char *name, int mode)
{
	static const char *const places[] = { "/opt/homebrew/lib", "/usr/local/lib", "/Library/ClokeOS/Media", "/Applications/MakeMKV.app/Contents/lib" };
	void *h = name ? dlopen(name, mode) : NULL;
	const char *leaf = name ? strrchr(name, '/') : NULL;
	char path[1024];

	if (leaf)       // die eigenen Suchwege von libbluray
		return h;
	for (int i = 0; !h && name && i < 4; i++) {
		snprintf(path, sizeof(path), "%s/%s", places[i], name);
		h = dlopen(path, mode);
	}
	return h;
}

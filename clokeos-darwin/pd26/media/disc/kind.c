// kind.c - ClokeOS: was für eine Disc das ist und wie sie heißt, siehe disc.h
#include "disc.h"
#include <CoreFoundation/CoreFoundation.h>
#include <ctype.h>
#include <dirent.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/stat.h>
#include <udfread/udfread.h>

const struct disc_class *disc_class(int kind)
{
	static const struct disc_class *const all[] = { NULL, &disc_cd, &disc_dvd, &disc_bluray, NULL };

	return kind > 0 && kind < 5 ? all[kind] : NULL;
}

static int folder(const char *name)
{
	return !strcasecmp(name, "BDMV") ? DISC_BLURAY : !strcasecmp(name, "HVDVD_TS") ? DISC_HDDVD : !strcasecmp(name, "VIDEO_TS") ? DISC_DVD : DISC_NONE;
}

// Hybride Discs haben mehrere Ordner: das beste Bild gewinnt
static int better(int a, int b)
{
	static const int rank[] = { 0, 1, 2, 4, 3 };

	return rank[a] > rank[b] ? a : b;
}

int disc_kind(char *path, char *name, int size)
{
	struct stat st;
	int kind = DISC_NONE;
	char *slash;
	udfread *udf;

	name[0] = 0;
	while (strlen(path) > 1 && path[strlen(path) - 1] == '/')
		path[strlen(path) - 1] = 0;
	slash = strrchr(path, '/');
	if (stat(path, &st) == 0 && S_ISREG(st.st_mode) && slash) {
		const char *dot = strrchr(slash, '.');

		if (dot && !strcasecmp(dot, ".cue")) {
			snprintf(name, size, "%.*s", (int)(dot - slash - 1), slash + 1);
			return DISC_CD;
		}
		// VIDEO_TS.IFO, index.bdmv, eine Playlist: gemeint ist die ganze Disc
		while (dot && (!strcasecmp(dot, ".ifo") || !strcasecmp(dot, ".bdmv") || !strcasecmp(dot, ".mpls")) && !kind && (slash = strrchr(path, '/')) && slash != path) {
			kind = folder(slash + 1);
			*slash = 0;
		}
	} else if (slash && S_ISDIR(st.st_mode) && (kind = folder(slash + 1)))
		*slash = 0;
	if (kind == DISC_NONE && stat(path, &st) == 0 && S_ISDIR(st.st_mode)) {
		DIR *d = opendir(path);

		for (struct dirent *e; d && (e = readdir(d));)
			kind = better(folder(e->d_name), kind);
		if (d)
			closedir(d);
	}
	if (stat(path, &st) == 0 && S_ISDIR(st.st_mode)) {
		disc_pretty(strrchr(path, '/') ? strrchr(path, '/') + 1 : path, name, size);
		return kind;
	}
	if (S_ISCHR(st.st_mode) || S_ISBLK(st.st_mode)) {
		if (disc_cd_has(path, name, size))
			return DISC_CD;
	}
	if ((udf = udfread_init()) && udfread_open(udf, path) >= 0) {
		UDFDIR *d = udfread_opendir(udf, "/");
		struct udfread_dirent e;

		while (d && udfread_readdir(d, &e))
			kind = better(folder(e.d_name), kind);
		if (d)
			udfread_closedir(d);
		disc_pretty(udfread_get_volume_id(udf) ?: "", name, size);
	}
	udfread_close(udf);
	return kind;
}

void disc_pretty(const char *v, char *out, int size)
{
	static const char *const small[] = { "of", "the", "and", "in", "on", "at", "to", "a", "an", "for", "der", "die", "das", "und", "von", "im", "am", "zu", "de", "la", "le", "les", "du", "et", NULL };
	bool shout = true, wordy = false;
	int n = 0;

	for (const char *p = v; *p; p++) {
		shout = shout && !islower((unsigned char)*p);
		wordy |= isalpha((unsigned char)*p) != 0;
	}
	if (!wordy || !strcasecmp(v, "DVD_VIDEO") || !strcasecmp(v, "DVDVOLUME") || !strcasecmp(v, "UNDEFINED") || !strcasecmp(v, "NEW")) {
		out[0] = 0;
		return;
	}
	for (const char *p = v; *p && n < size - 1;) {
		int len = (int)strcspn(p, "_ "), keep = 0;
		char word[64];

		while (len == 0 && *p) {
			p++;
			len = (int)strcspn(p, "_ ");
		}
		if (!len)
			break;
		snprintf(word, sizeof(word), "%.*s", len, p);
		for (int i = 0; n && small[i]; i++)
			keep |= !strcasecmp(word, small[i]);
		if (n)
			out[n++] = ' ';
		for (int i = 0; word[i] && n < size - 1; i++)           // GROSS geschriebenes wird lesbar, "D1", "II" und "3D" bleiben
			out[n++] = shout && len > 2 && strspn(word, "IVX") != strlen(word) && (i || keep) ? (char)tolower((unsigned char)word[i]) : shout && keep ? (char)tolower((unsigned char)word[i]) : word[i];
		p += len;
	}
	out[n < size ? n : size - 1] = 0;
}

static const char codes[][4][4] = {     // ISO 639-1, -2/T, -2/B
	{ "de", "deu", "ger" }, { "en", "eng", "eng" }, { "fr", "fra", "fre" }, { "es", "spa", "spa" }, { "it", "ita", "ita" }, { "nl", "nld", "dut" }, { "pl", "pol", "pol" },
	{ "pt", "por", "por" }, { "ru", "rus", "rus" }, { "tr", "tur", "tur" }, { "ja", "jpn", "jpn" }, { "zh", "zho", "chi" }, { "ko", "kor", "kor" }, { "da", "dan", "dan" },
	{ "sv", "swe", "swe" }, { "no", "nor", "nor" }, { "fi", "fin", "fin" }, { "is", "isl", "ice" }, { "cs", "ces", "cze" }, { "sk", "slk", "slo" }, { "hu", "hun", "hun" },
	{ "ro", "ron", "rum" }, { "bg", "bul", "bul" }, { "hr", "hrv", "hrv" }, { "sr", "srp", "srp" }, { "sl", "slv", "slv" }, { "el", "ell", "gre" }, { "uk", "ukr", "ukr" },
	{ "he", "heb", "heb" }, { "iw", "heb", "heb" }, { "ar", "ara", "ara" }, { "fa", "fas", "per" }, { "hi", "hin", "hin" }, { "ta", "tam", "tam" }, { "te", "tel", "tel" },
	{ "th", "tha", "tha" }, { "vi", "vie", "vie" }, { "id", "ind", "ind" }, { "in", "ind", "ind" }, { "ms", "msa", "may" }, { "et", "est", "est" }, { "lv", "lav", "lav" },
	{ "lt", "lit", "lit" }, { "ca", "cat", "cat" }, { "eu", "eus", "baq" }, { "gl", "glg", "glg" }, { "ga", "gle", "gle" }, { "cy", "cym", "wel" }, { "mk", "mkd", "mac" },
	{ "sq", "sqi", "alb" }, { "hy", "hye", "arm" }, { "ka", "kat", "geo" }, { "la", "lat", "lat" }, { "af", "afr", "afr" }, { "bn", "ben", "ben" }, { "ur", "urd", "urd" },
};

const char *disc_lang2(const char *l)
{
	for (unsigned i = 0; i < sizeof(codes) / sizeof(codes[0]); i++)
		if (!strcasecmp(l, codes[i][0]) || !strcasecmp(l, codes[i][1]) || !strcasecmp(l, codes[i][2]))
			return !strcmp(codes[i][0], "iw") ? "he" : !strcmp(codes[i][0], "in") ? "id" : codes[i][0];
	return l;
}

const char *disc_lang3(const char *l)
{
	for (unsigned i = 0; i < sizeof(codes) / sizeof(codes[0]); i++)
		if (!strcasecmp(l, codes[i][0]) || !strcasecmp(l, codes[i][1]) || !strcasecmp(l, codes[i][2]))
			return codes[i][1];
	return l;
}

void disc_user_lang(char lang[3], char country[3])
{
	CFArrayRef list = CFLocaleCopyPreferredLanguages();
	CFLocaleRef here = CFLocaleCopyCurrent();
	CFStringRef c = here ? CFLocaleGetValue(here, kCFLocaleCountryCode) : NULL;
	char full[32] = "";

	strcpy(lang, "en");
	strcpy(country, "US");
	if (list && CFArrayGetCount(list) && CFStringGetCString(CFArrayGetValueAtIndex(list, 0), full, sizeof(full), kCFStringEncodingUTF8) && strcspn(full, "-_") == 2)
		snprintf(lang, 3, "%s", full);
	if (c)
		CFStringGetCString(c, country, 3, kCFStringEncodingUTF8);
	if (list)
		CFRelease(list);
	if (here)
		CFRelease(here);
}

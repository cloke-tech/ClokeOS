// Nachbau von NVIDIAs Verwaltungsbibliothek mit genau den Funktionen, die cloke-nvml benutzt, zum Testen ohne Karte. Jeder Aufruf, der
// etwas ändern würde, meldet sich auf der Fehlerausgabe. MOCK wählt die Karte: leer = Grafikkarte, "laptop" = ohne Leistungsgrenze und
// Mindesttakt, "user" = ohne Rechte, "none" = keine Karte, "old" = Karte ohne Taktzugaben
int dprintf(int, const char *, ...);
int strcmp(const char *, const char *);
char *strcpy(char *, const char *);
char *getenv(const char *);

enum { OK, INVALID = 2, NOT_SUPPORTED, NO_PERMISSION };
struct offset { unsigned int version; int type, pstate, offset, min, max; };
static struct { int persistence; unsigned int limit; int offsets[4]; } card = { 0, 320000, { 0 } };

static int is(const char *mode) { const char *m = getenv("MOCK"); return m && !strcmp(m, mode); }
static int change(const char *what, long a, long b, int laptop)
{
	if (is("user"))
		return NO_PERMISSION;
	if (laptop && is("laptop"))
		return NOT_SUPPORTED;
	dprintf(2, "mock %s %ld %ld\n", what, a, b);
	return OK;
}

int nvmlInit_v2(void) { return OK; }
int nvmlShutdown(void) { return OK; }
const char *nvmlErrorString(int r) { return r == NOT_SUPPORTED ? "Not Supported" : r == NO_PERMISSION ? "Insufficient Permissions" : "Invalid Argument"; }
int nvmlDeviceGetCount_v2(unsigned int *n) { *n = is("none") ? 0 : 1; return OK; }
int nvmlDeviceGetHandleByIndex_v2(unsigned int i, void **d) { *d = &card; return i ? INVALID : OK; }
int nvmlDeviceGetName(void *d, char *name, unsigned int size) { (void)d; if (size < 32) return INVALID; strcpy(name, "NVIDIA GeForce RTX 4080"); return OK; }
int nvmlDeviceGetPersistenceMode(void *d, int *on) { (void)d; *on = card.persistence; return OK; }
int nvmlDeviceSetPersistenceMode(void *d, int on) { (void)d; return change("persistence", on, 0, 0); }
int nvmlDeviceGetPowerManagementLimitConstraints(void *d, unsigned int *a, unsigned int *b) { (void)d; if (is("laptop")) return NOT_SUPPORTED; *a = 150000, *b = 400000; return OK; }
int nvmlDeviceGetPowerManagementDefaultLimit(void *d, unsigned int *v) { (void)d; if (is("laptop")) return NOT_SUPPORTED; *v = 320000; return OK; }
int nvmlDeviceGetPowerManagementLimit(void *d, unsigned int *v) { (void)d; if (is("laptop")) return NOT_SUPPORTED; *v = card.limit; return OK; }
int nvmlDeviceSetPowerManagementLimit(void *d, unsigned int v) { (void)d; return v < 150000 || v > 400000 ? INVALID : change("power", v, 0, 1); }
int nvmlDeviceGetPowerUsage(void *d, unsigned int *v) { (void)d; *v = 21500; return OK; }
int nvmlDeviceGetTemperature(void *d, int sensor, unsigned int *v) { (void)d; *v = 41; return sensor ? INVALID : OK; }
int nvmlDeviceGetClockInfo(void *d, int type, unsigned int *v) { (void)d; *v = type == 2 ? 405 : 210; return OK; }
int nvmlDeviceGetMaxClockInfo(void *d, int type, unsigned int *v) { (void)d; *v = type == 2 ? 11201 : 3105; return OK; }
int nvmlDeviceSetGpuLockedClocks(void *d, unsigned int a, unsigned int b) { (void)d; return a > b ? INVALID : change("locked", a, b, 1); }
int nvmlDeviceResetGpuLockedClocks(void *d) { (void)d; return change("unlocked", 0, 0, 1); }
int nvmlDeviceGetClockOffsets(void *d, struct offset *o)
{
	(void)d;
	if (o->version != 0x1000018 || (o->type != 0 && o->type != 2) || o->pstate != 0)
		return INVALID;
	if (is("old"))
		return NOT_SUPPORTED;
	o->offset = card.offsets[o->type], o->min = o->type ? -2000 : -1000, o->max = o->type ? 6000 : 1000;
	return OK;
}
int nvmlDeviceSetClockOffsets(void *d, struct offset *o)
{
	(void)d;
	if (o->version != 0x1000018 || o->offset < (o->type ? -2000 : -1000) || o->offset > (o->type ? 6000 : 1000))
		return INVALID;
	return change("offset", o->type, o->offset, 0);
}

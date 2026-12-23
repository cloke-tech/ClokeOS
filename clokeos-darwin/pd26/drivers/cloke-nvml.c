// cloke-nvml - Leistungseinstellungen einer NVIDIA-Karte über NVIDIAs offizielle Verwaltungsbibliothek NVML
//
//   cloke-nvml status                 je Karte eine Zeile "gpu <n> name=wert …"
//   cloke-nvml performance            Dauerbetrieb an, Leistungsgrenze aufs erlaubte Maximum, Grundtakt mindestens halbes Maximum
//   cloke-nvml standard               alles auf die Werte der Karte zurück, auch die Taktzugaben
//   cloke-nvml offset core|memory N   Takt um N MHz verschieben, nur innerhalb des Bereichs, den die Karte selbst nennt
//
// Ein Linux-Programm, weil NVML eine Linux-Bibliothek ist: Es läuft über elftrans mit der glibc aus /lib/x86_64-linux-gnu und lädt
// libnvidia-ml.so.1 aus NVIDIAs unverändertem Paket. Benutzt werden nur dokumentierte Funktionen; Sperren der Karte bleiben, wie sie sind. NVML
// vergisst alles beim Neustart, dauerhaft wird nur der Modus, den cloke-graphics sich merkt und nach jedem gelungenen Start neu setzt.
//
// Gebaut wird es auf dem Mac mit clang und ld.lld gegen dieselbe glibc (pd26/drivers/build.sh), deshalb stehen die paar Deklarationen hier.
typedef __SIZE_TYPE__ size_t;
int printf(const char *, ...) __attribute__((format(printf, 1, 2)));
int strcmp(const char *, const char *);
long strtol(const char *, char **, int);
void *dlopen(const char *, int);
void *dlsym(void *, const char *);
char *dlerror(void);
int __libc_start_main(int (*)(int, char **, char **), int, char **, void (*)(void), void (*)(void), void (*)(void), void *);
#define RTLD_NOW 2
#define NULL ((void *)0)

typedef struct device *nvmlDevice_t;
typedef int nvmlReturn_t;                       // 0 ist NVML_SUCCESS
enum { CLOCK_GRAPHICS = 0, CLOCK_MEM = 2 };     // nvmlClockType_t
struct clock_offset {                           // nvmlClockOffset_v1_t
	unsigned int version;
	int type, pstate, offset, min, max;
};
#define CLOCK_OFFSET_V1 ((unsigned int)(sizeof(struct clock_offset) | 1u << 24))

static struct {
	nvmlReturn_t (*Init_v2)(void);
	nvmlReturn_t (*Shutdown)(void);
	const char *(*ErrorString)(nvmlReturn_t);
	nvmlReturn_t (*DeviceGetCount_v2)(unsigned int *);
	nvmlReturn_t (*DeviceGetHandleByIndex_v2)(unsigned int, nvmlDevice_t *);
	nvmlReturn_t (*DeviceGetName)(nvmlDevice_t, char *, unsigned int);
	nvmlReturn_t (*DeviceGetPersistenceMode)(nvmlDevice_t, int *);
	nvmlReturn_t (*DeviceSetPersistenceMode)(nvmlDevice_t, int);
	nvmlReturn_t (*DeviceGetPowerManagementLimitConstraints)(nvmlDevice_t, unsigned int *, unsigned int *);
	nvmlReturn_t (*DeviceGetPowerManagementDefaultLimit)(nvmlDevice_t, unsigned int *);
	nvmlReturn_t (*DeviceGetPowerManagementLimit)(nvmlDevice_t, unsigned int *);
	nvmlReturn_t (*DeviceSetPowerManagementLimit)(nvmlDevice_t, unsigned int);
	nvmlReturn_t (*DeviceGetPowerUsage)(nvmlDevice_t, unsigned int *);
	nvmlReturn_t (*DeviceGetTemperature)(nvmlDevice_t, int, unsigned int *);
	nvmlReturn_t (*DeviceGetClockInfo)(nvmlDevice_t, int, unsigned int *);
	nvmlReturn_t (*DeviceGetMaxClockInfo)(nvmlDevice_t, int, unsigned int *);
	nvmlReturn_t (*DeviceSetGpuLockedClocks)(nvmlDevice_t, unsigned int, unsigned int);
	nvmlReturn_t (*DeviceResetGpuLockedClocks)(nvmlDevice_t);
	nvmlReturn_t (*DeviceGetClockOffsets)(nvmlDevice_t, struct clock_offset *);
	nvmlReturn_t (*DeviceSetClockOffsets)(nvmlDevice_t, struct clock_offset *);
} nvml;

static const char *const names[] = { "nvmlInit_v2", "nvmlShutdown", "nvmlErrorString", "nvmlDeviceGetCount_v2", "nvmlDeviceGetHandleByIndex_v2",
	"nvmlDeviceGetName", "nvmlDeviceGetPersistenceMode", "nvmlDeviceSetPersistenceMode", "nvmlDeviceGetPowerManagementLimitConstraints",
	"nvmlDeviceGetPowerManagementDefaultLimit", "nvmlDeviceGetPowerManagementLimit", "nvmlDeviceSetPowerManagementLimit", "nvmlDeviceGetPowerUsage",
	"nvmlDeviceGetTemperature", "nvmlDeviceGetClockInfo", "nvmlDeviceGetMaxClockInfo", "nvmlDeviceSetGpuLockedClocks",
	"nvmlDeviceResetGpuLockedClocks", "nvmlDeviceGetClockOffsets", "nvmlDeviceSetClockOffsets" };
_Static_assert(sizeof(names) == sizeof(nvml), "zu jeder Funktion ein Name");

static int failures;

// eine Einstellung melden; was eine Karte nicht kann (Notebooks haben oft keine Leistungsgrenze), ist kein Fehler
static void
report(unsigned int gpu, const char *what, nvmlReturn_t r, unsigned int value, const char *unit)
{
	if (r == 0)
		printf("set %u %s=%u%s\n", gpu, what, value, unit);
	else
		printf("skipped %u %s: %s\n", gpu, what, nvml.ErrorString(r));
	if (r != 0 && r != 3)           // NVML_ERROR_NOT_SUPPORTED
		failures++;
}

static void
show(unsigned int gpu, nvmlDevice_t d)
{
	static const struct { const char *name; int type; } clocks[] = { { "core", CLOCK_GRAPHICS }, { "memory", CLOCK_MEM } };
	unsigned int v, low, high;
	char name[96] = "NVIDIA";
	int on;

	nvml.DeviceGetName(d, name, sizeof(name));
	printf("gpu %u name=%s\n", gpu, name);
	if (nvml.DeviceGetPersistenceMode(d, &on) == 0)
		printf("gpu %u persistence=%d\n", gpu, on);
	if (nvml.DeviceGetPowerManagementLimitConstraints(d, &low, &high) == 0)
		printf("gpu %u power_min=%u\ngpu %u power_max=%u\n", gpu, low / 1000, gpu, high / 1000);
	if (nvml.DeviceGetPowerManagementDefaultLimit(d, &v) == 0)
		printf("gpu %u power_default=%u\n", gpu, v / 1000);
	if (nvml.DeviceGetPowerManagementLimit(d, &v) == 0)
		printf("gpu %u power_limit=%u\n", gpu, v / 1000);
	if (nvml.DeviceGetPowerUsage(d, &v) == 0)
		printf("gpu %u power=%u\n", gpu, v / 1000);
	if (nvml.DeviceGetTemperature(d, 0, &v) == 0)
		printf("gpu %u temperature=%u\n", gpu, v);
	for (int i = 0; i < 2; i++) {
		struct clock_offset o = { .version = CLOCK_OFFSET_V1, .type = clocks[i].type };

		if (nvml.DeviceGetClockInfo(d, clocks[i].type, &v) == 0)
			printf("gpu %u %s=%u\n", gpu, clocks[i].name, v);
		if (nvml.DeviceGetMaxClockInfo(d, clocks[i].type, &v) == 0)
			printf("gpu %u %s_max=%u\n", gpu, clocks[i].name, v);
		if (nvml.DeviceGetClockOffsets && nvml.DeviceGetClockOffsets(d, &o) == 0)
			printf("gpu %u %s_offset=%d\ngpu %u %s_offset_min=%d\ngpu %u %s_offset_max=%d\n", gpu, clocks[i].name, o.offset, gpu,
			    clocks[i].name, o.min, gpu, clocks[i].name, o.max);
	}
}

static void
set_offset(unsigned int gpu, nvmlDevice_t d, const char *name, int type, int mhz)
{
	struct clock_offset o = { .version = CLOCK_OFFSET_V1, .type = type };
	nvmlReturn_t r = nvml.DeviceGetClockOffsets && nvml.DeviceSetClockOffsets ? nvml.DeviceGetClockOffsets(d, &o) : 3;

	if (r == 0 && (mhz < o.min || mhz > o.max)) {
		printf("error %s: this card takes %d to %d MHz\n", name, o.min, o.max);
		failures++;
		return;
	}
	if (r == 0) {
		o.version = CLOCK_OFFSET_V1, o.type = type, o.pstate = 0, o.offset = mhz;
		r = nvml.DeviceSetClockOffsets(d, &o);
	}
	if (r == 0)
		printf("set %u %s_offset=%d MHz\n", gpu, name, mhz);
	else
		report(gpu, name, r, 0, "");
}

static void
performance(unsigned int gpu, nvmlDevice_t d)
{
	unsigned int low, high;
	nvmlReturn_t r;

	report(gpu, "persistence", nvml.DeviceSetPersistenceMode(d, 1), 1, "");
	if ((r = nvml.DeviceGetPowerManagementLimitConstraints(d, &low, &high)) == 0)
		r = nvml.DeviceSetPowerManagementLimit(d, high);
	report(gpu, "power_limit", r, high / 1000, " W");
	if ((r = nvml.DeviceGetMaxClockInfo(d, CLOCK_GRAPHICS, &high)) == 0)
		r = nvml.DeviceSetGpuLockedClocks(d, high / 2, high);
	report(gpu, "core_min", r, high / 2, " MHz");
}

static void
standard(unsigned int gpu, nvmlDevice_t d)
{
	unsigned int v = 0;
	nvmlReturn_t r;

	set_offset(gpu, d, "core", CLOCK_GRAPHICS, 0);
	set_offset(gpu, d, "memory", CLOCK_MEM, 0);
	report(gpu, "core_min", nvml.DeviceResetGpuLockedClocks(d), 0, "");
	if ((r = nvml.DeviceGetPowerManagementDefaultLimit(d, &v)) == 0)
		r = nvml.DeviceSetPowerManagementLimit(d, v);
	report(gpu, "power_limit", r, v / 1000, " W");
	report(gpu, "persistence", nvml.DeviceSetPersistenceMode(d, 0), 0, "");
}

static int
run(int argc, char **argv, char **envp)
{
	const char *op = argc > 1 ? argv[1] : "", *clock = argc > 2 ? argv[2] : "";
	int is_offset = argc == 4 && !strcmp(op, "offset") && (!strcmp(clock, "core") || !strcmp(clock, "memory"));
	unsigned int count = 0;
	nvmlReturn_t r;
	void *lib;

	(void)envp;
	if (!is_offset && (argc != 2 || (strcmp(op, "status") && strcmp(op, "performance") && strcmp(op, "standard")))) {
		printf("usage: cloke-nvml status | performance | standard | offset core|memory <MHz>\n");
		return 2;
	}
	if ((lib = dlopen("libnvidia-ml.so.1", RTLD_NOW)) == NULL) {
		printf("error %s\n", dlerror());
		return 1;
	}
	for (size_t i = 0; i < sizeof(names) / sizeof(names[0]); i++) {
		void *f = dlsym(lib, names[i]);

		// die Taktzugaben gibt es erst in neueren Fassungen
		if (f == NULL && i + 2 < sizeof(names) / sizeof(names[0])) {
			printf("error NVML has no %s\n", names[i]);
			return 1;
		}
		((void **)&nvml)[i] = f;
	}
	if ((r = nvml.Init_v2()) != 0) {
		printf("error %s\n", nvml.ErrorString(r));
		return 1;
	}
	if ((r = nvml.DeviceGetCount_v2(&count)) != 0 || count == 0)
		printf("error %s\n", r ? nvml.ErrorString(r) : "no NVIDIA card is running");
	for (unsigned int i = 0; i < count; i++) {
		nvmlDevice_t d;

		if ((r = nvml.DeviceGetHandleByIndex_v2(i, &d)) != 0) {
			printf("error card %u: %s\n", i, nvml.ErrorString(r));
			failures++;
		} else if (is_offset) {
			set_offset(i, d, clock, !strcmp(clock, "core") ? CLOCK_GRAPHICS : CLOCK_MEM, (int)strtol(argv[3], NULL, 10));
		} else if (!strcmp(op, "performance")) {
			performance(i, d);
		} else if (!strcmp(op, "standard")) {
			standard(i, d);
		} else {
			show(i, d);
		}
	}
	nvml.Shutdown();
	return count == 0 || failures ? 1 : 0;
}

__attribute__((used)) static void
start_c(long *sp)
{
	__libc_start_main(run, (int)sp[0], (char **)(sp + 1), NULL, NULL, NULL, sp);
}

__asm__(".text\n.globl _start\n_start:\n\txor %ebp, %ebp\n\tmov %rsp, %rdi\n\tand $-16, %rsp\n\tcall start_c\n\thlt\n");

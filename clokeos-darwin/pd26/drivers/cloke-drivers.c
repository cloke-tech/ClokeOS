// cloke-drivers - der Treiberwächter von ClokeOS
//
//   cloke-drivers boot      LaunchDaemon org.puredarwin.pdkext: lädt die Zusatztreiber (pdkext boot), gibt NVIDIAs Treiber frei und
//                           setzt nach einem gelungenen Start dessen Leistungsmodus
//   cloke-drivers status    was dieser Start getan hat und was gemerkt ist, als Zeilen "name=wert"
//   cloke-drivers retry     Abstürze vergessen, der nächste Start versucht es wieder
//   cloke-drivers off|on    Zusatztreiber dauerhaft auslassen oder wieder laden
//
// Ein Grafiktreiber, der beim Laden abstürzt oder den Bildschirm schwarz macht, würde sonst jeden Start verderben. Deshalb steht vor dem
// Laden "loading" auf der Platte, und erst ein Schreibtisch, der zwei Minuten steht, macht daraus "ok". Findet ein Start noch "loading"
// vor, kam der letzte nicht durch: einmal wird ohne den Treiber gestartet, dann noch einmal vorsichtig mit ihm (neuswc zeichnet
// dann mit dem Prozessor statt mit der Grafikkarte), danach bleibt er aus. Gelingt der vorsichtige Start, bleibt es bei dieser Art,
// bis jemand es ausdrücklich wieder anders versucht. Ein neuer Kernel oder eine andere Grafikkarte beginnt von vorn, ebenso ein
// anderer Rechner am selben Stick: Der Stand gilt je Rechner, Karten und Kernel.
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdarg.h>
#include <stdbool.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

extern char **environ;

#define STATE_DIR   "/var/db/clokeos-drivers"
// was dieser Start tut, für neuswc und die Einstellungen: "loading", dann "loaded", mit " careful" dahinter, oder "off <grund>"
#define RUN_FILE    "/var/run/cloke-drivers"
#define AUX_KC      "/Library/KernelCollections/AuxiliaryKernelExtensions.kc"
#define PDKEXT      "/usr/sbin/pdkext"
#define NVIDIA_BLOB "/usr/share/nvidia/580.196.07/nv-kernel.o_binary"
#define GRAPHICS    "/usr/bin/cloke-graphics"
#define PERF_FILE   STATE_DIR "/nvidia-perf"        // der gewählte Leistungsmodus, cloke-graphics schreibt ihn
#define GOOD_AFTER  120                             // Sekunden Schreibtisch, bis ein Start als gelungen gilt
#define PERF_AFTER  60                              // und so lange muss er danach mit dem Leistungsmodus stehen

enum phase { NEW, LOADING, LOADED, OK, HELD, SHORT, OFF, PHASES };
static const char *const phase_names[PHASES] = { "new", "loading", "loaded", "ok", "held", "short", "off" };

// ein Teil mit eigenem Stand: die Zusatzsammlung, NVIDIAs Treiber, der im Startkernel wartet, und dessen Leistungsmodus
struct unit {
	const char *name;
	enum phase phase;
	int failures;   // Starts in Folge, die nicht durchkamen
	int shorts;     // Starts in Folge, die sauber endeten, bevor sie als gelungen galten
	bool go;
};

enum { DRIVERS, NVIDIA, PERF, UNITS };
static struct unit units[UNITS] = { { .name = "drivers" }, { .name = "nvidia" }, { .name = "perf" } };
static char state_file[sizeof(STATE_DIR) + 32];
static volatile sig_atomic_t stopping;

static void
say(const char *fmt, ...)
{
	va_list ap;

	fputs("cloke-drivers: ", stdout);
	va_start(ap, fmt);
	vprintf(fmt, ap);
	va_end(ap);
	putchar('\n');
	fflush(stdout);
}

static uint64_t
hash(uint64_t h, const void *data, size_t len)
{
	for (const unsigned char *p = data; len > 0; len--)
		h = (h ^ *p++) * 0x100000001b3ull;
	return h;
}

static uint64_t
hash_property(uint64_t h, io_registry_entry_t entry, CFStringRef key)
{
	CFTypeRef value = IORegistryEntryCreateCFProperty(entry, key, kCFAllocatorDefault, 0);
	char text[256];

	if (value == NULL)
		return h;
	if (CFGetTypeID(value) == CFDataGetTypeID())
		h = hash(h, CFDataGetBytePtr(value), (size_t)CFDataGetLength(value));
	else if (CFGetTypeID(value) == CFStringGetTypeID() && CFStringGetCString(value, text, sizeof(text), kCFStringEncodingUTF8))
		h = hash(h, text, strlen(text));
	CFRelease(value);
	return h;
}

static bool
is_display(io_service_t device)
{
	CFTypeRef code = IORegistryEntryCreateCFProperty(device, CFSTR("class-code"), kCFAllocatorDefault, 0);
	bool yes = code && CFGetTypeID(code) == CFDataGetTypeID() && CFDataGetLength(code) >= 3 && CFDataGetBytePtr(code)[2] == 3;

	if (code)
		CFRelease(code);
	return yes;
}

// Rechner, Grafikkarten und Kernel bestimmen, welcher Stand gilt
static void
find_state_file(void)
{
	static const char *const names[] = { "kern.uuid", "hw.model" };
	uint64_t h = 0xcbf29ce484222325ull, cards = 0;
	io_iterator_t it;
	io_service_t device;
	char text[256];

	for (size_t i = 0; i < sizeof(names) / sizeof(names[0]); i++) {
		size_t len = sizeof(text);
		if (sysctlbyname(names[i], text, &len, NULL, 0) == 0)
			h = hash(h, text, len);
	}
	if ((device = IOServiceGetMatchingService(MACH_PORT_NULL, IOServiceMatching("IOPlatformExpertDevice"))) != 0) {
		h = hash_property(h, device, CFSTR("IOPlatformUUID"));
		h = hash_property(h, device, CFSTR("IOPlatformSerialNumber"));
		h = hash_property(h, device, CFSTR("model"));
		IOObjectRelease(device);
	}
	if (IOServiceGetMatchingServices(MACH_PORT_NULL, IOServiceMatching("IOPCIDevice"), &it) == KERN_SUCCESS) {
		while ((device = IOIteratorNext(it)) != 0) {
			// die Summe hängt nicht davon ab, in welcher Reihenfolge der Kernel die Karten nennt
			if (is_display(device)) {
				uint64_t card = hash_property(0xcbf29ce484222325ull, device, CFSTR("vendor-id"));
				card = hash_property(card, device, CFSTR("device-id"));
				card = hash_property(card, device, CFSTR("subsystem-vendor-id"));
				cards += hash_property(card, device, CFSTR("subsystem-id"));
			}
			IOObjectRelease(device);
		}
		IOObjectRelease(it);
	}
	h = hash(h, &cards, sizeof(cards));
	snprintf(state_file, sizeof(state_file), "%s/%016llx", STATE_DIR, (unsigned long long)h);
}

static void
read_state(void)
{
	FILE *f = fopen(state_file, "r");
	char name[32], phase[32];
	int failures, shorts;

	if (f == NULL)
		return;
	while (fscanf(f, "%31s %31s %d %d", name, phase, &failures, &shorts) == 4) {
		for (int u = 0; u < UNITS; u++) {
			if (strcmp(units[u].name, name) != 0)
				continue;
			for (int p = 0; p < PHASES; p++) {
				if (strcmp(phase_names[p], phase) == 0)
					units[u].phase = p;
			}
			units[u].failures = failures;
			units[u].shorts = shorts;
		}
	}
	fclose(f);
}

static void
settle(int fd)
{
	if (fcntl(fd, F_FULLFSYNC) != 0)
		fsync(fd);
}

// muss auf der Platte sein, bevor ein Treiber den Rechner anhalten kann
static bool
write_state(void)
{
	char temp[sizeof(state_file) + 8];
	int fd, dir;
	FILE *f;

	mkdir(STATE_DIR, 0755);
	snprintf(temp, sizeof(temp), "%s.neu", state_file);
	if ((fd = open(temp, O_WRONLY | O_CREAT | O_TRUNC, 0644)) < 0 || (f = fdopen(fd, "w")) == NULL) {
		say("cannot write %s: %s", temp, strerror(errno));
		if (fd >= 0)
			close(fd);
		return false;
	}
	for (int u = 0; u < UNITS; u++)
		fprintf(f, "%s %s %d %d\n", units[u].name, phase_names[units[u].phase], units[u].failures, units[u].shorts);
	fflush(f);
	settle(fd);
	fclose(f);
	if (rename(temp, state_file) != 0) {
		say("cannot write %s: %s", state_file, strerror(errno));
		return false;
	}
	if ((dir = open(STATE_DIR, O_RDONLY)) >= 0) {
		settle(dir);
		close(dir);
	}
	sync();
	return true;
}

static void
write_run_file(const char *text)
{
	int fd = open(RUN_FILE, O_WRONLY | O_CREAT | O_TRUNC, 0644);

	if (fd < 0)
		return;
	(void)!write(fd, text, strlen(text));
	(void)!write(fd, "\n", 1);
	close(fd);
}

static bool
boot_arg(const char *name, char *value, size_t size)
{
	char args[2048];
	size_t len = sizeof(args) - 1, n = strlen(name);

	if (value)
		value[0] = 0;
	if (sysctlbyname("kern.bootargs", args, &len, NULL, 0) != 0)
		return false;
	args[len] = 0;
	for (char *next = args, *word; (word = strsep(&next, " \t\n")) != NULL;) {
		if (strncmp(word, name, n) != 0 || (word[n] != 0 && word[n] != '='))
			continue;
		if (value && word[n] == '=')
			strlcpy(value, word + n + 1, size);
		return true;
	}
	return false;
}

// was der letzte Start hinterlassen hat, und was dieser daraus macht
static void
judge(struct unit *u, bool blame)
{
	if (u->phase == SHORT && u->shorts >= 2) {
		// zweimal hintereinander gleich nach dem Start ausgeschaltet: so endet ein schwarzer Bildschirm
		u->phase = LOADING;
		u->shorts = 0;
	}
	if (u->phase == LOADING || (u->phase == LOADED && blame)) {
		u->failures++;
		u->phase = HELD;
		u->go = false;
		say("%s: the last start did not come through (%d in a row)", u->name, u->failures);
		return;
	}
	if (u->phase == OFF)
		u->go = false;
	else if (u->phase == HELD)
		u->go = u->failures < 2;
	else
		u->go = true;
}

static int
run(const char *path, const char *arg, const char *more)
{
	char *args[] = { (char *)path, (char *)arg, (char *)more, NULL };
	pid_t pid;
	int status = 0;

	if (posix_spawn(&pid, path, NULL, NULL, args, environ) != 0)
		return -1;
	while (waitpid(pid, &status, 0) < 0 && errno == EINTR)
		;
	return WIFEXITED(status) ? WEXITSTATUS(status) : -1;
}

static bool
release_nvidia(bool on)
{
	io_service_t loader = IOServiceGetMatchingService(MACH_PORT_NULL, IOServiceMatching("PDNVLoader"));
	kern_return_t kr;

	if (loader == 0)
		return false;
	kr = IORegistryEntrySetCFProperty(loader, CFSTR("Release"), on ? kCFBooleanTrue : kCFBooleanFalse);
	IOObjectRelease(loader);
	if (kr != KERN_SUCCESS)
		say("nvidia: the loader did not take the release (0x%x)", kr);
	return kr == KERN_SUCCESS;
}

static bool
has_nvidia_card(void)
{
	CFMutableDictionaryRef match = IOServiceMatching("IOPCIDevice");
	io_iterator_t it;
	io_service_t device;
	bool found = false;

	if (IOServiceGetMatchingServices(MACH_PORT_NULL, match, &it) != KERN_SUCCESS)
		return false;
	while ((device = IOIteratorNext(it)) != 0) {
		CFTypeRef vendor = IORegistryEntryCreateCFProperty(device, CFSTR("vendor-id"), kCFAllocatorDefault, 0);

		if (vendor && CFGetTypeID(vendor) == CFDataGetTypeID() && CFDataGetLength(vendor) >= 2 &&
		    CFDataGetBytePtr(vendor)[0] == 0xde && CFDataGetBytePtr(vendor)[1] == 0x10 && is_display(device))
			found = true;
		if (vendor)
			CFRelease(vendor);
		IOObjectRelease(device);
	}
	IOObjectRelease(it);
	return found;
}

static pid_t
process_id(const char *comm)
{
	int mib[3] = { CTL_KERN, KERN_PROC, KERN_PROC_ALL };
	struct kinfo_proc *procs;
	size_t len = 0;
	pid_t pid = 0;

	if (sysctl(mib, 3, NULL, &len, NULL, 0) != 0)
		return 0;
	len += 16 * sizeof(*procs);
	if ((procs = malloc(len)) == NULL)
		return 0;
	if (sysctl(mib, 3, procs, &len, NULL, 0) == 0) {
		for (size_t i = 0; i < len / sizeof(*procs) && pid == 0; i++) {
			if (strcmp(procs[i].kp_proc.p_comm, comm) == 0)
				pid = procs[i].kp_proc.p_pid;
		}
	}
	free(procs);
	return pid;
}

static void
on_term(int sig)
{
	(void)sig;
	stopping = 1;
}

static bool
performance_wanted(void)
{
	char mode[16] = "";
	FILE *f = fopen(PERF_FILE, "r");

	if (f) {
		if (fscanf(f, "%15s", mode) != 1)
			mode[0] = 0;
		fclose(f);
	}
	return strcmp(mode, "performance") == 0;
}

// wartet, bis derselbe Schreibtisch lange genug steht; false, wenn vorher heruntergefahren wird
static bool
wait_for_desktop(int seconds)
{
	pid_t desktop = 0;
	time_t since = 0;

	while (!stopping) {
		struct timespec now;
		pid_t pid = process_id("neuswc");

		clock_gettime(CLOCK_MONOTONIC, &now);
		if (pid == 0 || pid != desktop) {
			desktop = pid;
			since = now.tv_sec;
		} else if (now.tv_sec - since >= seconds) {
			return true;
		}
		sleep(2);
	}
	return false;
}

static void
conclude(struct unit *u, bool good, bool careful)
{
	u->phase = good ? OK : SHORT;
	u->shorts = good ? 0 : u->shorts + 1;
	if (good && !careful)
		u->failures = 0;
}

static int
boot(void)
{
	struct sigaction term = { .sa_handler = on_term };
	char mode[16] = "";
	bool nvidia, safe = boot_arg("-noaux", NULL, 0), recorded, careful;

	sigaction(SIGTERM, &term, NULL);
	unlink(RUN_FILE);
	find_state_file();
	read_state();
	nvidia = boot_arg("pdnv", mode, sizeof(mode)) && strtol(mode, NULL, 0) > 0;

	// abgesicherter Start: nichts laden, und am gemerkten Stand ändert er nichts
	if (safe) {
		say("-noaux, starting without extra drivers");
		write_run_file("off safe mode");
		if (nvidia)
			release_nvidia(false);
		return 0;
	}

	// kam NVIDIAs Treiber nicht durch, trägt er die Schuld und nicht die Sammlung, die vor ihm fertig geladen war
	bool nvidia_failed = units[NVIDIA].phase == LOADING || (units[NVIDIA].phase == SHORT && units[NVIDIA].shorts >= 2);
	judge(&units[DRIVERS], !nvidia_failed);
	judge(&units[NVIDIA], true);
	judge(&units[PERF], true);
	careful = units[DRIVERS].failures > 0;

	if (access(AUX_KC, R_OK) != 0) {
		units[DRIVERS].go = false;
		write_run_file("off none installed");
	} else if (!units[DRIVERS].go) {
		say("starting without the extra drivers (%s)", units[DRIVERS].phase == OFF ? "switched off" : "they failed before");
		write_run_file(units[DRIVERS].phase == OFF ? "off switched off" : "off failed before");
		write_state();
	} else {
		units[DRIVERS].phase = LOADING;
		recorded = write_state();
		if (!recorded)
			say("no record of this start, a crash cannot be noticed");
		// neuswc wartet schon auf den Treiber und muss es wissen, bevor er da ist
		write_run_file(careful ? "loading careful" : "loading");
		if (run(PDKEXT, "boot", NULL) != 0)
			say("pdkext reported an error");
		units[DRIVERS].phase = LOADED;
		write_state();
		write_run_file(careful ? "loaded careful" : "loaded");
	}

	if (nvidia) {
		// pdnvforce lässt den Kernelteil auch ohne passende Karte laden, zum Testen in einer VM
		if ((!has_nvidia_card() && !boot_arg("pdnvforce", NULL, 0)) || access(NVIDIA_BLOB, R_OK) != 0)
			units[NVIDIA].go = false;
		else if (units[NVIDIA].go) {
			units[NVIDIA].phase = LOADING;
			write_state();
		}
		say("nvidia: %s", units[NVIDIA].go ? "released" : "held back");
		release_nvidia(units[NVIDIA].go);
	} else {
		units[NVIDIA].go = false;
	}
	if (!units[DRIVERS].go && !units[NVIDIA].go)
		return 0;

	bool good = wait_for_desktop(GOOD_AFTER);
	if (units[DRIVERS].go)
		conclude(&units[DRIVERS], good, careful);
	if (units[NVIDIA].go)
		conclude(&units[NVIDIA], good, false);
	write_state();
	say(good ? "this start is good" : "shut down before this start counted as good");
	if (!good || !units[NVIDIA].go || !units[PERF].go || !performance_wanted())
		return 0;

	// NVIDIAs Verwaltungsbibliothek vergisst den Leistungsmodus bei jedem Start. Hält der Rechner damit an, zählt das für den Modus allein
	units[PERF].phase = LOADING;
	write_state();
	if (run(GRAPHICS, "perf", "apply") != 0)
		say("nvidia: the performance mode could not be set completely");
	conclude(&units[PERF], wait_for_desktop(PERF_AFTER), false);
	write_state();
	return 0;
}

// der Treiber einer Karte und ob er schon ein Bild liefert: die Klassen unter ihr im Register
static void
walk_driver(io_registry_entry_t entry, int depth, char *driver, size_t size, bool *picture)
{
	io_iterator_t it;
	io_registry_entry_t child;

	if (depth > 6 || IORegistryEntryGetChildIterator(entry, kIOServicePlane, &it) != KERN_SUCCESS)
		return;
	while ((child = IOIteratorNext(it)) != 0) {
		io_name_t name = "";

		IOObjectGetClass(child, name);
		if (strncmp(name, "PDDRMFramebuffer", 16) == 0)
			*picture = true;
		else if (driver[0] == 0 && (strncmp(name, "PDDRM", 5) == 0 || strcmp(name, "PDNVGPU") == 0 || strcmp(name, "IOVirtIOGPU") == 0))
			strlcpy(driver, name, size);
		walk_driver(child, depth + 1, driver, size, picture);
		IOObjectRelease(child);
	}
	IOObjectRelease(it);
}

static unsigned
id_property(io_service_t device, CFStringRef key)
{
	CFTypeRef value = IORegistryEntryCreateCFProperty(device, key, kCFAllocatorDefault, 0);
	unsigned id = 0;

	if (value && CFGetTypeID(value) == CFDataGetTypeID() && CFDataGetLength(value) >= 2)
		id = CFDataGetBytePtr(value)[0] | (unsigned)CFDataGetBytePtr(value)[1] << 8;
	if (value)
		CFRelease(value);
	return id;
}

static void
print_cards(void)
{
	io_iterator_t it;
	io_service_t device;

	if (IOServiceGetMatchingServices(MACH_PORT_NULL, IOServiceMatching("IOPCIDevice"), &it) != KERN_SUCCESS)
		return;
	while ((device = IOIteratorNext(it)) != 0) {
		if (is_display(device)) {
			char driver[64] = "", text[256] = "";
			bool picture = false;
			CFTypeRef value = IORegistryEntryCreateCFProperty(device, CFSTR("PDDRMStatus"), kCFAllocatorDefault, 0);

			if (value && CFGetTypeID(value) == CFStringGetTypeID())
				CFStringGetCString(value, text, sizeof(text), kCFStringEncodingUTF8);
			if (value)
				CFRelease(value);
			walk_driver(device, 0, driver, sizeof(driver), &picture);
			printf("card=%04x:%04x|%s|%d|%s\n", id_property(device, CFSTR("vendor-id")), id_property(device, CFSTR("device-id")),
			    driver, picture, text);
		}
		IOObjectRelease(device);
	}
	IOObjectRelease(it);
}

static int
status(void)
{
	char line[128] = "";
	FILE *f = fopen(RUN_FILE, "r");

	if (f) {
		if (fgets(line, sizeof(line), f))
			line[strcspn(line, "\n")] = 0;
		fclose(f);
	}
	find_state_file();
	read_state();
	printf("start=%s\n", line);
	for (int u = 0; u < UNITS; u++)
		printf("%s=%s\n%s_failures=%d\n", units[u].name, phase_names[units[u].phase], units[u].name, units[u].failures);
	print_cards();
	return 0;
}

static int
forget(enum phase phase)
{
	find_state_file();
	read_state();
	for (int u = 0; u < UNITS; u++) {
		if (phase == NEW && units[u].phase == OFF)
			continue;
		if (u == DRIVERS || phase == NEW)
			units[u].phase = phase;
		units[u].failures = units[u].shorts = 0;
	}
	return write_state() ? 0 : 1;
}

int
main(int argc, char **argv)
{
	const char *op = argc == 2 ? argv[1] : "";

	if (!strcmp(op, "boot"))
		return boot();
	if (!strcmp(op, "status"))
		return status();
	if (!strcmp(op, "retry"))
		return forget(NEW);
	if (!strcmp(op, "off"))
		return forget(OFF);
	if (!strcmp(op, "on")) {
		find_state_file();
		read_state();
		units[DRIVERS].phase = NEW;
		units[DRIVERS].failures = units[DRIVERS].shorts = 0;
		return write_state() ? 0 : 1;
	}
	fputs("usage: cloke-drivers status|retry|on|off\n", stderr);
	return 2;
}

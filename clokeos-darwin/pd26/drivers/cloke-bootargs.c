// cloke-bootargs - die Startoptionen des Kernels für den nächsten Start lesen und ändern (nur root schreibt)
//
//   cloke-bootargs show                     die Zeile, mit der dieses System beim nächsten Mal startet
//   cloke-bootargs set "<optionen>"         die ganze Zeile ersetzen
//   cloke-bootargs edit +name=wert -name …  einzelne Optionen setzen oder entfernen, der Rest bleibt
//   cloke-bootargs kernel <datei>           den Kernel daneben ersetzen (Softwareupdate)
//
// Die Zeile steht in boot-args.txt neben dem Startprogramm. Ein installiertes System liest sie aus EFI/ClokeOS (und trägt dort die Kennung
// seiner ext4-Partition), ein Stick oder Abbild aus EFI/BOOT. Gesucht wird auf dem Datenträger, von dem das System läuft: Ein Stick darf nicht
// die Startoptionen der eingebauten Platte ändern.
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <errno.h>
#include <fcntl.h>
#include <spawn.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <sys/wait.h>
#include <unistd.h>

extern char **environ;

#define ESP_TYPE   "C12A7328-F81F-11D2-BA4B-00A0C93EC93B"
#define DATA_TYPE  "EBD0A0A2-B9E5-4433-87C0-68B6B72699C7"   // so hat der Installer von 4.0 Alpha 1 die EFI-Partition hinterlassen
#define OWN_MOUNT  "/var/run/cloke-efi"
#define LINE_MAX_  1000             // XNU nimmt höchstens 1024 Zeichen

static char running[2048], uuid[80];

static _Noreturn void
fail(const char *what, const char *detail)
{
	fprintf(stderr, "cloke-bootargs: %s%s%s\n", what, detail ? ": " : "", detail ? detail : "");
	exit(1);
}

static bool
media_string(io_registry_entry_t media, CFStringRef key, char *out, size_t size)
{
	CFTypeRef value = IORegistryEntryCreateCFProperty(media, key, kCFAllocatorDefault, 0);
	bool ok = value && CFGetTypeID(value) == CFStringGetTypeID() &&
	          CFStringGetCString(value, out, (CFIndex)size, kCFStringEncodingUTF8);

	if (value)
		CFRelease(value);
	return ok;
}

static int
media_number(io_registry_entry_t media, CFStringRef key)
{
	CFTypeRef value = IORegistryEntryCreateCFProperty(media, key, kCFAllocatorDefault, 0);
	int n = -1;

	if (value && CFGetTypeID(value) == CFNumberGetTypeID())
		CFNumberGetValue(value, kCFNumberIntType, &n);
	if (value)
		CFRelease(value);
	return n;
}

// "disk0s2" gehört zu "disk0"
static size_t
disk_length(const char *bsd)
{
	const char *s = strchr(bsd + (strncmp(bsd, "disk", 4) == 0 ? 4 : 0), 's');

	return s ? (size_t)(s - bsd) : strlen(bsd);
}

struct esp {
	char bsd[32];
	int pass;
};

static int
find_esps(struct esp *found, int max)
{
	struct stat root;
	char name[32], root_name[32] = "", content[80];
	io_iterator_t it;
	io_service_t media;
	int n = 0;

	if (stat("/", &root) != 0)
		return 0;
	for (int pass = 0; pass < 2; pass++) {
		if (IOServiceGetMatchingServices(MACH_PORT_NULL, IOServiceMatching("IOMedia"), &it) != KERN_SUCCESS)
			return n;
		while ((media = IOIteratorNext(it)) != 0) {
			if (!media_string(media, CFSTR("BSD Name"), name, sizeof(name))) {
				;
			} else if (pass == 0) {
				if (media_number(media, CFSTR("BSD Major")) == major(root.st_dev) &&
				    media_number(media, CFSTR("BSD Minor")) == minor(root.st_dev))
					strlcpy(root_name, name, sizeof(root_name));
			} else if (n < max && media_string(media, CFSTR("Content"), content, sizeof(content))) {
				size_t len = disk_length(name);
				bool same = root_name[0] && len == disk_length(root_name) && !strncmp(name, root_name, len);
				bool efi = strcasecmp(content, ESP_TYPE) == 0;

				if (efi || (same && strcasecmp(content, DATA_TYPE) == 0)) {
					strlcpy(found[n].bsd, name, sizeof(found[n].bsd));
					found[n++].pass = !same ? 2 : !efi;
				}
			}
			IOObjectRelease(media);
		}
		IOObjectRelease(it);
	}
	return n;
}

static int
run(char *const args[])
{
	pid_t pid;
	int status = -1;

	if (posix_spawn(&pid, args[0], NULL, NULL, args, environ) != 0)
		return -1;
	while (waitpid(pid, &status, 0) < 0 && errno == EINTR)
		;
	return WIFEXITED(status) ? WEXITSTATUS(status) : -1;
}

// PureDarwin hängt EFI-Partitionen selbst unter /Volumes ein, eine zweite Einhängung lehnt der Kernel ab
static bool
mount_esp(const char *bsd, char *where, size_t size, bool *own)
{
	char device[48];
	struct statfs *mounts;
	int n = getmntinfo(&mounts, MNT_NOWAIT);

	snprintf(device, sizeof(device), "/dev/%s", bsd);
	*own = false;
	for (int i = 0; i < n; i++) {
		if (strcmp(mounts[i].f_mntfromname, device) == 0) {
			strlcpy(where, mounts[i].f_mntonname, size);
			return true;
		}
	}
	mkdir(OWN_MOUNT, 0755);
	strlcpy(where, OWN_MOUNT, size);
	*own = run((char *const[]){ "/sbin/mount", "-t", "msdos", device, OWN_MOUNT, NULL }) == 0;
	return *own;
}

static bool
read_line(const char *path, char *out, size_t size)
{
	int fd = open(path, O_RDONLY);
	ssize_t n;

	if (fd < 0)
		return false;
	n = read(fd, out, size - 1);
	close(fd);
	if (n < 0)
		return false;
	out[n] = 0;
	out[strcspn(out, "\r\n")] = 0;
	return true;
}

static bool
write_line(const char *path, const char *line)
{
	char backup[PATH_MAX], old[2048];
	size_t n = strlen(line);
	bool ok;
	int fd;

	// die alte Zeile bleibt daneben liegen, falls ein Start mit der neuen misslingt
	if (read_line(path, old, sizeof(old)) && strcmp(old, line) != 0) {
		snprintf(backup, sizeof(backup), "%.*s.old", (int)(strlen(path) - 4), path);
		if ((fd = open(backup, O_WRONLY | O_CREAT | O_TRUNC, 0644)) >= 0) {
			(void)!write(fd, old, strlen(old));
			fsync(fd);
			close(fd);
		}
	}
	if ((fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0644)) < 0)
		return false;
	ok = write(fd, line, n) == (ssize_t)n && fsync(fd) == 0;
	close(fd);
	return ok;
}

static char *
load(const char *path, off_t *size)
{
	struct stat info;
	char *data = NULL;
	off_t done = 0;
	ssize_t n;
	int fd = open(path, O_RDONLY);

	if (fd < 0)
		return NULL;
	if (fstat(fd, &info) == 0 && info.st_size > 0 && (data = malloc((size_t)info.st_size)) != NULL) {
		while (done < info.st_size && (n = read(fd, data + done, (size_t)(info.st_size - done))) > 0)
			done += n;
		if (done != info.st_size) {
			free(data);
			data = NULL;
		}
	}
	close(fd);
	*size = done;
	return data;
}

static bool
store(const char *path, const char *data, off_t size)
{
	off_t done = 0;
	ssize_t n;
	bool ok;
	int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0644);

	if (fd < 0)
		return false;
	while (done < size && (n = write(fd, data + done, (size_t)(size - done < 1 << 20 ? size - done : 1 << 20))) > 0)
		done += n;
	ok = done == size && fsync(fd) == 0;
	return close(fd) == 0 && ok;
}

// Kein Platz für zwei Kernel (USB-Stick, EFI-Partition von Windows): an Ort und Stelle ersetzen. Der alte bleibt so lange im
// Speicher und kommt zurück, falls das Schreiben scheitert
static bool
replace_kernel(const char *from, const char *path)
{
	off_t old_size = 0, new_size = 0;
	char *old = load(path, &old_size), *new = old ? load(from, &new_size) : NULL;
	bool ok = new != NULL && store(path, new, new_size);

	if (new != NULL && !ok && !store(path, old, old_size))
		fprintf(stderr, "cloke-bootargs: the previous kernel could not be restored\n");
	free(old);
	free(new);
	return ok;
}

// den Kernel ersetzen: erst ganz daneben schreiben, dann umbenennen. Bricht der Strom vorher weg, startet der alte
static const char *
write_kernel(const char *from, const char *line_path)
{
	static char message[PATH_MAX + 128], buffer[1 << 20];
	char path[PATH_MAX], fresh[PATH_MAX];
	int dir = (int)(strrchr(line_path, '/') - line_path), in, out;
	struct statfs volume;
	struct stat info, old;
	off_t done = 0, room;
	ssize_t n = 0;

	snprintf(path, sizeof(path), "%.*s/kernel", dir, line_path);
	snprintf(fresh, sizeof(fresh), "%.*s/kernel.new", dir, line_path);
	if ((in = open(from, O_RDONLY)) < 0 || fstat(in, &info) != 0)
		return "cannot read the new kernel";
	unlink(fresh);
	if (statfs(line_path, &volume) == 0 && (room = (off_t)volume.f_bavail * volume.f_bsize) < info.st_size) {
		close(in);
		if (stat(path, &old) != 0 || room + old.st_size < info.st_size)
			snprintf(message, sizeof(message), "%s has no room for the new kernel", volume.f_mntonname);
		else if (replace_kernel(from, path))
			return NULL;
		else
			snprintf(message, sizeof(message), "cannot replace %s", path);
		return message;
	}
	if ((out = open(fresh, O_WRONLY | O_CREAT | O_TRUNC, 0644)) >= 0) {
		while ((n = read(in, buffer, sizeof(buffer))) > 0 && write(out, buffer, (size_t)n) == n)
			done += n;
		if (fsync(out) != 0)
			n = -1;
		close(out);
	}
	close(in);
	if (out < 0 || n != 0 || done != info.st_size || rename(fresh, path) != 0) {
		snprintf(message, sizeof(message), "cannot write %s: %s", path, strerror(errno));
		unlink(fresh);
		return message;
	}
	return NULL;
}

static bool
option_is(const char *word, const char *name, size_t len)
{
	return strncmp(word, name, len) == 0 && (word[len] == 0 || word[len] == '=');
}

// eine Option der Form "+name=wert" oder "-name" auf die Zeile anwenden; Optionen mit eigenem Strich ("-v") gehen als "+-v"
static void
edit_line(char *line, size_t size, const char *change)
{
	char result[2048] = "", copy[2048];
	const char *option = change + 1;
	size_t len = strcspn(option, "=");
	bool placed = change[0] == '-';

	if ((change[0] != '+' && change[0] != '-') || len == 0)
		fail("not an option", change);
	strlcpy(copy, line, sizeof(copy));
	for (char *next = copy, *word; (word = strsep(&next, " \t")) != NULL;) {
		if (word[0] == 0)
			continue;
		if (option_is(word, option, len)) {
			if (placed)
				continue;
			word = (char *)option;
			placed = true;
		}
		if (result[0])
			strlcat(result, " ", sizeof(result));
		strlcat(result, word, sizeof(result));
	}
	if (!placed) {
		if (result[0])
			strlcat(result, " ", sizeof(result));
		strlcat(result, option, sizeof(result));
	}
	strlcpy(line, result, size);
}

static void
check_line(const char *line)
{
	if (strlen(line) > LINE_MAX_)
		fail("the options are too long", NULL);
	for (const char *p = line; *p; p++) {
		if (*p < ' ' || *p > '~')
			fail("the options contain a character the kernel cannot take", NULL);
	}
	// ohne die Kennung fände ein installiertes System seine Platte nicht mehr
	if (uuid[0] && strstr(line, uuid) == NULL)
		fail("this system needs its option", uuid);
}

int
main(int argc, char **argv)
{
	static const char *const places[] = { "EFI/ClokeOS/boot-args.txt", "EFI/BOOT/boot-args.txt" };
	const char *op = argc > 1 ? argv[1] : "";
	bool show = !strcmp(op, "show") && argc == 2, set = !strcmp(op, "set") && argc == 3, edit = !strcmp(op, "edit") && argc > 2;
	bool kernel = !strcmp(op, "kernel") && argc == 3;
	size_t len = sizeof(running) - 1;
	struct esp esps[16];
	int n, done = 0;

	if (!show && !set && !edit && !kernel) {
		fputs("usage: cloke-bootargs show | set \"<options>\" | edit +name[=value] -name ... | kernel <file>\n", stderr);
		return 2;
	}
	if (geteuid() != 0)
		fail("needs root", NULL);
	if (sysctlbyname("kern.bootargs", running, &len, NULL, 0) == 0) {
		const char *at = strstr(running, "ext4-uuid=");

		if (at)
			snprintf(uuid, sizeof(uuid), "%.*s", (int)strcspn(at, " \t\n"), at);
	}

	n = find_esps(esps, 16);
	// erst der eigene Datenträger; ein installiertes System erkennt seine Zeile auch auf einem anderen an der Kennung
	for (int pass = 0; pass < 3 && done == 0; pass++) {
		for (int i = 0; i < n; i++) {
			char where[PATH_MAX], path[PATH_MAX], line[2048];
			bool own;

			if (esps[i].pass != pass || (pass > 0 && !uuid[0]))
				continue;
			if (!mount_esp(esps[i].bsd, where, sizeof(where), &own))
				continue;
			for (int p = 0; p < 2; p++) {
				snprintf(path, sizeof(path), "%s/%s", where, places[p]);
				if (!read_line(path, line, sizeof(line)) || (uuid[0] ? strstr(line, uuid) == NULL : p == 0))
					continue;
				if (set)
					strlcpy(line, argv[2], sizeof(line));
				for (int a = 2; edit && a < argc; a++)
					edit_line(line, sizeof(line), argv[a]);
				if (show) {
					if (done == 0)
						puts(line);
				} else if (kernel) {
					const char *error = write_kernel(argv[2], path);

					if (error) {
						if (own)
							unmount(where, 0);
						fail(error, NULL);
					}
				} else {
					check_line(line);
					if (!write_line(path, line)) {
						if (own)
							unmount(where, 0);
						fail("cannot write", path);
					}
				}
				done++;
			}
			if (own)
				unmount(where, 0);
		}
	}
	if (done == 0)
		fail("no start options found for this system", NULL);
	sync();
	return 0;
}

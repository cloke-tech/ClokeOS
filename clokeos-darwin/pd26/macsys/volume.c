// Datenträger auswerfen, aushängen und einhängen (für open --eject und Disks):
//   clokeos-volume eject   <Volume oder /dev/diskN>     alles aushängen und die Disc oder den Stick auswerfen
//   clokeos-volume unmount <Volume oder /dev/diskNsM>   nur dieses Volume
//   clokeos-volume mount   </dev/diskNsM>               nach /Volumes
//
// DiskArbitration verlangt dafür von jedem außer root ein Kennwort. Auf dem Mac darf, wer vor dem Rechner sitzt, das mit
// allem tun, was er auch abziehen könnte. Das erlaubt dieses Programm (setuid root), und nur das: allein dem, der am
// Bildschirm angemeldet ist, nur Wechselmedien und externe Geräte, nie die Platte, von der das System läuft.
//   Ende 0: geschafft   1: wird noch benutzt oder geht nicht   2: nicht erlaubt oder kein solcher Datenträger
#include <DiskArbitration/DiskArbitration.h>
#include <IOKit/IOKitLib.h>
#include <ctype.h>
#include <errno.h>
#include <limits.h>
#include <mach/error.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <unistd.h>

static DAReturn answer;

static void done(DADiskRef disk, DADissenterRef why, void *context)
{
    answer = why ? DADissenterGetStatus(why) : kDAReturnSuccess;
    CFRunLoopStop(CFRunLoopGetCurrent());
}

static int wait_for(const char *what)
{
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, 60, false);           // ein voller Stick schreibt erst noch alles weg
    if (answer) fprintf(stderr, "clokeos-volume: %s failed (%x)\n", what, answer);
    return answer != 0;
}

// aus /dev/rdisk3s1 wird disk3s1, und disk3 für den ganzen Datenträger
static int names(const char *device, char *name, char *whole, size_t size)
{
    size_t n = 4;
    if (!strncmp(device, "/dev/", 5)) device += 5;
    if (*device == 'r') device++;
    if (strncmp(device, "disk", 4) || !isdigit(device[4]) || strlen(device) >= size) return 0;
    while (isdigit(device[n])) n++;
    if (device[n + strspn(device + n, "s0123456789")]) return 0;
    snprintf(name, size, "%s", device);
    snprintf(whole, size, "%.*s", (int)n, device);
    return 1;
}

static int is(CFDictionaryRef about, CFStringRef key)
{
    CFTypeRef v = CFDictionaryGetValue(about, key);
    return v && CFGetTypeID(v) == CFBooleanGetTypeID() ? CFBooleanGetValue(v) : -1;
}

static int refuse(const char *why)
{
    fprintf(stderr, "clokeos-volume: %s\n", why);
    return 2;
}

// Sitzt dieser Benutzer am Bildschirm? loginwindow trägt das im Kern ein. Wem /dev/console gehört, sagt es nicht: das wechselt
// nur mit einer Anmeldung an der seriellen Konsole.
static int at_screen(uid_t uid)
{
    io_registry_entry_t top = IORegistryGetRootEntry(MACH_PORT_NULL);
    CFArrayRef users = top ? IORegistryEntryCreateCFProperty(top, CFSTR("IOConsoleUsers"), NULL, 0) : NULL;
    int found = 0;

    for (CFIndex i = 0; users && CFGetTypeID(users) == CFArrayGetTypeID() && i < CFArrayGetCount(users); i++) {
        CFDictionaryRef user = CFArrayGetValueAtIndex(users, i);
        int64_t id = -1;
        if (CFGetTypeID(user) != CFDictionaryGetTypeID()) continue;
        CFTypeRef number = CFDictionaryGetValue(user, CFSTR("kCGSSessionUserIDKey")), on = CFDictionaryGetValue(user, CFSTR("kCGSSessionOnConsoleKey"));
        if (number && CFGetTypeID(number) == CFNumberGetTypeID() && CFNumberGetValue(number, kCFNumberSInt64Type, &id) && id == (int64_t)uid &&
            on && CFGetTypeID(on) == CFBooleanGetTypeID() && CFBooleanGetValue(on)) found = 1;
    }
    if (users) CFRelease(users);
    if (top) IOObjectRelease(top);
    return found;
}

int main(int argc, char **argv)
{
    char path[PATH_MAX], name[32], whole[32], system[32], root[32];
    struct statfs fs;
    struct stat top;

    const char *order = argc == 3 ? argv[1] : "", *what = argc == 3 ? argv[2] : "";
    int eject = !strcmp(order, "eject"), unmount = !strcmp(order, "unmount");
    if (!eject && !unmount && strcmp(order, "mount")) return refuse("usage: clokeos-volume eject|unmount|mount <volume or /dev/diskN>");
    if (getuid() != 0 && !at_screen(getuid())) return refuse("only for the user at the screen");
    // mount nennt die Quelle des Systems nur "root_device"
    const char *boot = stat("/", &top) ? NULL : devname(top.st_dev, S_IFBLK);
    if (!boot || !names(boot, system, root, sizeof root)) return refuse("cannot tell which disk the system runs from");
    if (strncmp(what, "/dev/", 5)) {
        // nur ein Volume selbst, nicht irgendein Ordner darauf
        if (!realpath(what, path) || statfs(path, &fs) || strcmp(fs.f_mntonname, path)) return refuse("not a volume");
        snprintf(path, sizeof path, "%s", fs.f_mntfromname);
    } else snprintf(path, sizeof path, "%s", what);
    if (!names(path, name, whole, sizeof name)) return refuse("not a disk");
    if (!strcmp(whole, root)) return refuse("the system runs from this disk");

    DASessionRef session = DASessionCreate(NULL);
    DADiskRef disk = session ? DADiskCreateFromBSDName(NULL, session, eject ? whole : name) : NULL;
    CFDictionaryRef about = disk ? DADiskCopyDescription(disk) : NULL;
    if (!about) return refuse("no such disk");
    int loose = is(about, kDADiskDescriptionMediaRemovableKey) == 1 || is(about, kDADiskDescriptionMediaEjectableKey) == 1;
    if (!loose && is(about, kDADiskDescriptionDeviceInternalKey) != 0) return refuse("a built-in disk");

    DASessionScheduleWithRunLoop(session, CFRunLoopGetCurrent(), kCFRunLoopDefaultMode);
    answer = kDAReturnBusy;
    if (!eject && !unmount) {
        DADiskMount(disk, NULL, kDADiskMountOptionDefault, done, NULL);
        return wait_for(order);
    }
    DADiskUnmount(disk, eject ? kDADiskUnmountOptionWhole : kDADiskUnmountOptionDefault, done, NULL);
    if (wait_for("unmount")) return 1;
    if (!eject) return 0;
    // wer die Disc noch liest, hat es jetzt erfahren und lässt sie gleich los
    for (int i = 0; i < 8; i++) {
        answer = kDAReturnBusy;
        DADiskEject(disk, kDADiskEjectOptionDefault, done, NULL);
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 60, false);
        if (answer != kDAReturnBusy && answer != (DAReturn)unix_err(EBUSY)) break;
        usleep(400000);
    }
    // ein USB-Stick hat keine Schublade, er ist jetzt zum Abziehen bereit
    if (answer) fprintf(stderr, "clokeos-volume: eject failed (%x)\n", answer);
    return answer && is(about, kDADiskDescriptionMediaEjectableKey) == 1;
}

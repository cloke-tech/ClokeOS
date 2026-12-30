/* Eingebauter Bildschirm: Helligkeit und Ein/Aus über PureDarwins PDDisplayPanel (Kernel ab 30.12.2026).
 *
 * Mehrere Treiber können denselben Bildschirm anbieten, der der Grafikkarte und der der Firmware (ACPI); es gilt der mit der höchsten
 * PanelPriority. Setzen dürfen root und wer gerade angemeldet ist. Die Helligkeitstasten bedient der Kernel selbst.
 *
 *   double v = ClokePanelLevel();         0 bis 1, -1 ohne regelbaren Bildschirm
 *   ClokePanelSetLevel(.5);
 *   ClokePanelPower(false);
 *   ClokePanelWatch(changed);             ruft changed() im Hauptlauf, bei jeder Änderung und wenn ein Bildschirm dazukommt
 *   ClokePanelKeySeed()                   zählt jeden Druck auf eine Helligkeitstaste
 *
 * Header-only, C oder Objective-C, braucht IOKit und CoreFoundation. */
#pragma once
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <stdbool.h>

static inline int64_t ClokePanelNumber(io_service_t s, CFStringRef key)
{
    CFTypeRef v = IORegistryEntryCreateCFProperty(s, key, kCFAllocatorDefault, 0);
    int64_t n = 0;

    if (v == NULL)
        return 0;
    if (CFGetTypeID(v) == CFNumberGetTypeID())
        CFNumberGetValue((CFNumberRef)v, kCFNumberSInt64Type, &n);
    else if (CFGetTypeID(v) == CFBooleanGetTypeID())
        n = CFBooleanGetValue((CFBooleanRef)v);
    CFRelease(v);
    return n;
}

/* der Bildschirm, der das kann (PanelHasLevel, PanelCanPowerOff), oder 0; der Aufrufer gibt ihn frei */
static inline io_service_t ClokePanel(CFStringRef can)
{
    io_service_t s, best = IO_OBJECT_NULL;
    int64_t rank = 0;
    io_iterator_t it;

    if (IOServiceGetMatchingServices(MACH_PORT_NULL, IOServiceMatching("PDDisplayPanel"), &it) != KERN_SUCCESS)
        return IO_OBJECT_NULL;
    while ((s = IOIteratorNext(it)) != IO_OBJECT_NULL) {
        int64_t p = ClokePanelNumber(s, CFSTR("PanelPriority"));

        if (ClokePanelNumber(s, can) && (best == IO_OBJECT_NULL || p > rank)) {
            if (best != IO_OBJECT_NULL)
                IOObjectRelease(best);
            best = s;
            rank = p;
        } else {
            IOObjectRelease(s);
        }
    }
    IOObjectRelease(it);
    return best;
}

static inline bool ClokePanelCall(io_service_t s, uint32_t method, uint64_t value)
{
    io_connect_t c;
    bool ok;

    if (s == IO_OBJECT_NULL || IOServiceOpen(s, mach_task_self(), 0, &c) != KERN_SUCCESS)
        return false;
    ok = IOConnectCallScalarMethod(c, method, &value, 1, NULL, NULL) == KERN_SUCCESS;
    IOServiceClose(c);
    return ok;
}

static inline double ClokePanelLevel(void)
{
    io_service_t s = ClokePanel(CFSTR("PanelHasLevel"));
    int64_t range;
    double v = -1;

    if (s == IO_OBJECT_NULL)
        return -1;
    range = ClokePanelNumber(s, CFSTR("PanelRange"));
    if (range > 0)
        v = (double)ClokePanelNumber(s, CFSTR("PanelLevel")) / range;
    IOObjectRelease(s);
    return v;
}

/* ganz dunkel ist kein Bild mehr, darum bleibt ein Rest */
static inline bool ClokePanelSetLevel(double v)
{
    io_service_t s = ClokePanel(CFSTR("PanelHasLevel"));
    bool ok;

    if (s == IO_OBJECT_NULL)
        return false;
    v = v < .02 ? .02 : v > 1 ? 1 : v;
    ok = ClokePanelCall(s, 0, (uint64_t)(v * ClokePanelNumber(s, CFSTR("PanelRange")) + .5));
    IOObjectRelease(s);
    return ok;
}

static inline bool ClokePanelPower(bool on)
{
    io_service_t s = ClokePanel(CFSTR("PanelCanPowerOff"));
    bool ok = ClokePanelCall(s, 1, on);

    if (s != IO_OBJECT_NULL)
        IOObjectRelease(s);
    return ok;
}

static inline int64_t ClokePanelKeySeed(void)
{
    io_service_t s = ClokePanel(CFSTR("PanelHasLevel"));
    int64_t n;

    if (s == IO_OBJECT_NULL)
        return 0;
    n = ClokePanelNumber(s, CFSTR("PanelKeySeed"));
    IOObjectRelease(s);
    return n;
}

/* ein Beobachter je Programm */
static IONotificationPortRef ClokePanelPort __attribute__((unused));
static void (*ClokePanelChanged)(void) __attribute__((unused));

static inline void ClokePanelMessage(void *context, io_service_t s, uint32_t type, void *argument)
{
    (void)context, (void)s, (void)type, (void)argument;
    ClokePanelChanged();
}

static inline void ClokePanelArrived(void *context, io_iterator_t it)
{
    io_service_t s;

    (void)context;
    while ((s = IOIteratorNext(it)) != IO_OBJECT_NULL) {
        io_object_t interest;   /* bleibt, solange das Programm läuft: ein eingebauter Bildschirm geht nicht weg */

        IOServiceAddInterestNotification(ClokePanelPort, s, kIOGeneralInterest, ClokePanelMessage, NULL, &interest);
        IOObjectRelease(s);
    }
    ClokePanelChanged();
}

static inline bool ClokePanelWatch(void (*changed)(void))
{
    io_iterator_t it;

    ClokePanelChanged = changed;
    ClokePanelPort = IONotificationPortCreate(MACH_PORT_NULL);
    if (ClokePanelPort == NULL)
        return false;
    CFRunLoopAddSource(CFRunLoopGetMain(), IONotificationPortGetRunLoopSource(ClokePanelPort), kCFRunLoopCommonModes);
    if (IOServiceAddMatchingNotification(ClokePanelPort, kIOFirstMatchNotification, IOServiceMatching("PDDisplayPanel"),
                                         ClokePanelArrived, NULL, &it) != KERN_SUCCESS)
        return false;
    ClokePanelArrived(NULL, it);    /* der erste Durchgang schaltet die Meldung scharf */
    return true;
}

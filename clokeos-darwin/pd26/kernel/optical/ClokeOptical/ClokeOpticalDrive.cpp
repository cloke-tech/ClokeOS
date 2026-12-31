// ClokeOS: a drive for CD, DVD, HD DVD and Blu-ray discs, see ClokeOpticalDrive.h.
// The numbers of the commands, sense codes and profiles are from MMC-6 and SPC-4.
//
// Two threads: one carries out reads in the order they come, the other looks after the tray. Looking after the tray must
// not wait for a read (a scratched disc keeps the drive busy for many seconds) and telling IOKit about a new disc must not
// happen on the thread that disc is then read with.
#include <IOKit/IOLib.h>
#include <IOKit/IOKitKeys.h>
#include <IOKit/IOMessage.h>
#include <IOKit/storage/IOBlockStorageDriver.h>
#include <IOKit/storage/IOStorageDeviceCharacteristics.h>
#include <kern/thread.h>
#include <libkern/OSByteOrder.h>
#include <sys/sysctl.h>
#include "ClokeOpticalDrive.h"

#define super IOBDBlockStorageDevice
OSDefineMetaClassAndStructors(ClokeOpticalDrive, IOBDBlockStorageDevice);

#define Log(fmt, ...) IOLog("[ClokeOptical] " fmt "\n", ##__VA_ARGS__)

enum
{
    kTestUnitReady = 0x00, kRequestSense = 0x03, kInquiry = 0x12, kStartStop = 0x1b, kPreventAllow = 0x1e,
    kReadCapacity = 0x25, kRead10 = 0x28, kReadSubChannel = 0x42, kReadTOC = 0x43, kGetConfiguration = 0x46,
    kGetEvent = 0x4a, kReadDiscInfo = 0x51, kReadTrackInfo = 0x52, kModeSense10 = 0x5a, kSendKey = 0xa3,
    kReportKey = 0xa4, kReadStructure = 0xad, kSetSpeed = 0xbb, kReadCD = 0xbe,

    kRecovered = 1, kNotReady = 2, kMediumError = 3, kHardwareError = 4, kIllegal = 5, kAttention = 6, kProtected = 7,
    kAborted = 0xb,
};

// Drives spin a disc up only when they need it, that takes up to half a minute with a dirty or multi layer disc
static const UInt32 kSpinUp = 30000, kShort = 10000, kReadTime = 45000, kMechanics = 60000;
// one command at a time over USB, so the size of a read is a compromise: large enough for a UHD disc (16 MB/s), small
// enough for old USB bridges, which take 128 KiB at most
static const UInt64 kMaxRead = 128 * 1024;

static const char kStateEmpty[] = "Empty", kStateReading[] = "Reading", kStateReady[] = "Ready",
                  kStateUnreadable[] = "Unreadable";

// ClokeOS: kern.pd_asleep, set by cloke-powerd while the computer sleeps
static bool computerSleeps(void)
{
    int on = 0;
    size_t size = sizeof(on);
    return sysctlbyname("kern.pd_asleep", &on, &size, NULL, 0) == 0 && on != 0;
}

static void put16(UInt8 *p, UInt32 v) { p[0] = v >> 8; p[1] = v; }
static void put32(UInt8 *p, UInt32 v) { put16(p, v >> 16); put16(p + 2, v & 0xffff); }
static UInt32 get16(const UInt8 *p) { return (UInt32)p[0] << 8 | p[1]; }
static UInt32 get32(const UInt8 *p) { return get16(p) << 16 | get16(p + 2); }

// ---- commands ----

void ClokeOpticalDrive::clear(ClokeSCSICommand *c, UInt8 op, UInt8 length, UInt32 timeout)
{
    bzero(c, sizeof(*c));
    c->cdb[0] = op;
    c->cdbLength = length;
    c->in = true;
    c->timeout = timeout;
}

IOReturn ClokeOpticalDrive::meaning(const Sense *s)
{
    switch (s->key) {
    case 0:              return kIOReturnIOError;            // it refused and would not say why
    case kRecovered:     return kIOReturnSuccess;
    case kNotReady:      return s->code == 0x3a ? kIOReturnNoMedia : kIOReturnNotReady;
    // 6f: copy protection, the sector needs an authentication first. The storage driver above knows this answer and keeps
    // it out of the log
    case kIllegal:       return s->code == 0x6f ? kIOReturnNotPermitted : kIOReturnUnsupported;
    case kAttention:     return kIOReturnNotReady;
    case kProtected:     return kIOReturnNotWritable;
    default:             return kIOReturnIOError;
    }
}

// One command, once. If the drive refuses, sense says why; key 0 is trouble with the connection.
IOReturn ClokeOpticalDrive::run(ClokeSCSICommand *c, Sense *sense)
{
    Sense s = { 0, 0, 0 };
    IOLockLock(fCommandLock);
    c->moved = 0;
    c->status = 0;
    IOReturn r = fLink->callPlatformFunction(fFunction, false, c, NULL, NULL, NULL);
    if (r == kIOReturnSuccess && c->status) {
        ClokeSCSICommand ask;
        clear(&ask, kRequestSense, 6, kShort);
        ask.cdb[4] = 18;
        ask.buffer = fSenseMem;
        ask.length = 18;
        UInt8 *d = (UInt8 *)fSenseMem->getBytesNoCopy();
        bzero(d, 18);
        if (fLink->callPlatformFunction(fFunction, false, &ask, NULL, NULL, NULL) == kIOReturnSuccess &&
            !ask.status) {
            if ((d[0] & 0x7e) == 0x72) s = { (UInt8)(d[1] & 15), d[2], d[3] };
            else s = { (UInt8)(d[2] & 15), d[12], d[13] };
        }
        r = meaning(&s);
    }
    IOLockUnlock(fCommandLock);
    if (sense) *sense = s;
    return r;
}

// A command that needs the disc. Waits up to patience for a drive that is still starting the disc and tries again what is
// worth another try. A disc that was changed or taken out ends it, the watcher then finds out what is going on.
IOReturn ClokeOpticalDrive::perform(ClokeSCSICommand *c, UInt32 patience, Sense *sense)
{
    Sense s = { 0, 0, 0 };
    IOReturn r;
    int again = 3;

    for (;;) {
        r = run(c, &s);
        if (r == kIOReturnSuccess || r == kIOReturnNoDevice || fStopping) break;
        if (s.key == kNotReady && s.code == 4 && patience >= 250) {
            IOSleep(250);
            patience -= 250;
            continue;
        }
        if (s.key == kNotReady && s.code == 0x3a) {
            lookNow(true);
            break;
        }
        if (s.key == kAttention && s.code == 0x28 && fPresent) {
            lookNow(true);
            r = kIOReturnNoMedia;
            break;
        }
        // the drive has tried a bad sector often enough itself
        if (s.key == kMediumError && again > 1) again = 1;
        if (s.key == kIllegal || s.key == kNotReady || s.key == kProtected || again-- <= 0) break;
    }
    if (sense) *sense = s;
    return r;
}

// a command whose answer goes into memory of the kernel
IOReturn ClokeOpticalDrive::fetch(ClokeSCSICommand *c, void *into, UInt32 length, UInt32 patience, Sense *sense)
{
    IOBufferMemoryDescriptor *mem = IOBufferMemoryDescriptor::inTaskWithOptions(kernel_task, kIODirectionInOut, length);
    if (!mem) return kIOReturnNoMemory;
    bzero(mem->getBytesNoCopy(), length);
    c->buffer = mem;
    c->length = length;
    IOReturn r = patience ? perform(c, patience, sense) : run(c, sense);
    if (r == kIOReturnSuccess) bcopy(mem->getBytesNoCopy(), into, length);
    mem->release();
    return r;
}

// the same for whoever called one of the ioctls
IOReturn ClokeOpticalDrive::fetchFor(ClokeSCSICommand *c, IOMemoryDescriptor *buffer, UInt16 *actual)
{
    if (actual) *actual = 0;
    if (!fPresent) return kIOReturnNoMedia;
    UInt32 length = buffer ? (UInt32)IOMin(buffer->getLength(), 0xffff) : 0;
    if (!length) return kIOReturnBadArgument;
    IOBufferMemoryDescriptor *mem = IOBufferMemoryDescriptor::inTaskWithOptions(kernel_task, kIODirectionInOut, length);
    if (!mem) return kIOReturnNoMemory;
    bzero(mem->getBytesNoCopy(), length);
    c->buffer = mem;
    c->length = length;
    IOReturn r = perform(c, kSpinUp);
    if (r == kIOReturnSuccess) r = buffer->prepare(kIODirectionIn);
    if (r == kIOReturnSuccess) {
        if (buffer->writeBytes(0, mem->getBytesNoCopy(), length) != length) r = kIOReturnVMError;
        buffer->complete(kIODirectionIn);
        if (actual) *actual = (UInt16)c->moved;
    }
    mem->release();
    return r;
}

// ---- the drive ----

static void trimmed(char *to, const UInt8 *from, int length)
{
    memcpy(to, from, length);
    to[length] = 0;
    for (int i = 0; i < length; i++) if (to[i] && (to[i] < 32 || to[i] > 126)) to[i] = ' ';
    for (int i = length - 1; i >= 0 && (to[i] == ' ' || !to[i]); i--) to[i] = 0;
}

void ClokeOpticalDrive::identify()
{
    UInt8 d[36];
    ClokeSCSICommand c;
    clear(&c, kInquiry, 6, kShort);
    c.cdb[4] = sizeof(d);
    strlcpy(fProduct, "Optical Drive", sizeof(fProduct));
    if (fetch(&c, d, sizeof(d), 0) != kIOReturnSuccess) return;
    trimmed(fVendor, d + 8, 8);
    trimmed(fProduct, d + 16, 16);
    trimmed(fRevision, d + 32, 4);
}

// What the drive reads, for the family above it and for the system's information
void ClokeOpticalDrive::capabilities()
{
    static const UInt32 kSize = 4 + 4 + 4 + 64 * 4;
    UInt8 *d = (UInt8 *)IOMalloc(kSize);
    bool cd = false, dvd = false, bd = false, hd = false;
    ClokeSCSICommand c;

    if (!d) return;
    clear(&c, kGetConfiguration, 10, kShort);
    c.cdb[1] = 2;                                           // only the feature that lists the profiles
    put16(c.cdb + 7, kSize);
    // the first commands after plugging in only get to hear that the drive was just started
    if (fetch(&c, d, kSize, kShort) == kIOReturnSuccess && get16(d + 8) == 0) {
        UInt32 end = IOMin(IOMin(4 + get32(d), 12 + d[11]), kSize);
        for (UInt32 i = 12; i + 4 <= end; i += 4) {
            UInt32 p = get16(d + i);
            cd  |= p >= 0x08 && p <= 0x0a;
            dvd |= p >= 0x10 && p <= 0x2b;
            bd  |= p >= 0x40 && p <= 0x43;
            hd  |= p >= 0x50 && p <= 0x5a;
        }
    }
    IOFree(d, kSize);
    if (!cd && !dvd && !bd && !hd) cd = dvd = true;         // an old drive that does not know the question

    // the family above us is chosen by this name; each one knows the discs of the ones before it
    setProperty(kIOBlockStorageDeviceTypeKey, bd ? kIOBlockStorageDeviceTypeBD :
                dvd || hd ? kIOBlockStorageDeviceTypeDVD : kIOBlockStorageDeviceTypeCDROM);
    OSArray *reads = OSArray::withCapacity(4);
    if (reads) {
        const struct { bool can; const char *name; } all[] = { { cd, "CD" }, { dvd, "DVD" }, { hd, "HD DVD" }, { bd, "Blu-ray" } };
        for (const auto &a : all) {
            OSString *s = a.can ? OSString::withCString(a.name) : NULL;
            if (s) { reads->setObject(s); s->release(); }
        }
        setProperty("Reads", reads);
        reads->release();
    }
}

bool ClokeOpticalDrive::start(IOService *provider)
{
    if (!super::start(provider)) return false;
    fLink = provider;
    fLink->retain();
    fFunction = OSSymbol::withCStringNoCopy(kClokeSCSICommandFunction);
    fCommandLock = IOLockAlloc();
    fLock = IOLockAlloc();
    fSenseMem = IOBufferMemoryDescriptor::inTaskWithOptions(kernel_task, kIODirectionInOut, 18);
    if (!fFunction || !fCommandLock || !fLock || !fSenseMem) return false;
    fEvents = true;

    // Apple's USB SuperDrive answers other computers only after this
    OSNumber *vendor = OSDynamicCast(OSNumber, provider->getProperty("idVendor"));
    OSNumber *product = OSDynamicCast(OSNumber, provider->getProperty("idProduct"));
    if (vendor && product && vendor->unsigned32BitValue() == 0x05ac && product->unsigned32BitValue() == 0x1500) {
        ClokeSCSICommand c;
        clear(&c, 0xea, 7, kShort);
        c.cdb[6] = 1;
        run(&c, NULL);
    }

    identify();
    capabilities();

    OSDictionary *about = OSDictionary::withCapacity(3);
    if (about) {
        const struct { const char *key, *value; } all[] = { { kIOPropertyVendorNameKey, fVendor },
            { kIOPropertyProductNameKey, fProduct }, { kIOPropertyProductRevisionLevelKey, fRevision } };
        for (const auto &a : all) {
            OSString *s = OSString::withCString(a.value);
            if (s) { about->setObject(a.key, s); s->release(); }
        }
        setProperty(kIOPropertyDeviceCharacteristicsKey, about);
        about->release();
    }
    setProperty(kIOMaximumByteCountReadKey, kMaxRead, 64);
    setProperty(kIOMaximumByteCountWriteKey, kMaxRead, 64);
    setProperty(kIOMaximumBlockCountReadKey, kMaxRead / 2048, 64);
    setProperty(kIOMaximumBlockCountWriteKey, kMaxRead / 2048, 64);
    setState(kStateEmpty);
    Log("%s %s (%s)", fVendor, fProduct, fRevision);

    void (*const loops[])(void *, wait_result_t) = { serveThread, watchThread };
    for (const auto &loop : loops) {
        thread_t t;
        IOLockLock(fLock);
        fThreads++;
        IOLockUnlock(fLock);
        retain();                                           // until the thread is done
        if (kernel_thread_start(loop, this, &t) == KERN_SUCCESS) {
            thread_deallocate(t);
            continue;
        }
        threadDone();
        stop(provider);
        return false;
    }
    registerService();
    return true;
}

bool ClokeOpticalDrive::willTerminate(IOService *provider, IOOptionBits options)
{
    if (fLock) {
        IOLockLock(fLock);
        fStopping = true;
        fPresent = false;
        IOLockWakeup(fLock, &fFirst, false);
        IOLockWakeup(fLock, &fLook, false);
        IOLockUnlock(fLock);
    }
    return super::willTerminate(provider, options);
}

void ClokeOpticalDrive::stop(IOService *provider)
{
    if (fLock) {
        IOLockLock(fLock);
        fStopping = true;
        fPresent = false;
        IOLockWakeup(fLock, &fFirst, false);
        IOLockWakeup(fLock, &fLook, false);
        while (fThreads) IOLockSleep(fLock, &fThreads, THREAD_UNINT);
        IOLockUnlock(fLock);
    }
    super::stop(provider);
}

void ClokeOpticalDrive::free()
{
    OSSafeReleaseNULL(fLink);
    OSSafeReleaseNULL(fFunction);
    OSSafeReleaseNULL(fSenseMem);
    if (fCommandLock) IOLockFree(fCommandLock);
    if (fLock) IOLockFree(fLock);
    super::free();
}

void ClokeOpticalDrive::threadDone()
{
    IOLockLock(fLock);
    fThreads--;
    IOLockWakeup(fLock, &fThreads, false);
    IOLockUnlock(fLock);
    release();
}

// ---- the tray ----

void ClokeOpticalDrive::setState(const char *state)
{
    if (state == fState) return;
    fState = state;
    setProperty("Disc State", state);
}

void ClokeOpticalDrive::lookNow(bool changed)
{
    IOLockLock(fLock);
    fLook = true;
    if (changed) fChanged = true;
    IOLockWakeup(fLock, &fLook, false);
    IOLockUnlock(fLock);
}

void ClokeOpticalDrive::watchThread(void *me, wait_result_t)
{
    ((ClokeOpticalDrive *)me)->watchLoop();
    ((ClokeOpticalDrive *)me)->threadDone();
    thread_terminate(current_thread());
}

void ClokeOpticalDrive::watchLoop()
{
    IOLockLock(fLock);
    while (!fStopping) {
        IOLockUnlock(fLock);
        // nobody changes a disc while the computer sleeps, and asking would wake it up again and again
        bool asleep = computerSleeps();
        if (!asleep) look();
        // an empty drive every second, one with a disc less often. A disc on its way in is worth looking more closely
        UInt32 ms = asleep ? 5000 : fState == kStateReading ? 300 : fPresent && fEvents ? 2000 : 1000;
        AbsoluteTime deadline;
        clock_interval_to_deadline(ms, kMillisecondScale, &deadline);
        IOLockLock(fLock);
        while (!fLook && !fStopping &&
               IOLockSleepDeadline(fLock, &fLook, deadline, THREAD_UNINT) != THREAD_TIMED_OUT) {}
        fLook = false;
    }
    IOLockUnlock(fLock);
}

// What happened to the tray since the last question: 1 the button wants the disc out, 2 a new disc, 3 no disc any more, 4
// another disc, 0 nothing. -1: the drive does not know the question. status: bit 0 the tray is open, bit 1 a disc is in
int ClokeOpticalDrive::trayEvent(UInt8 *status)
{
    UInt8 d[8];
    ClokeSCSICommand c;
    Sense s;
    clear(&c, kGetEvent, 10, kShort);
    c.cdb[1] = 1;
    c.cdb[4] = 1 << 4;
    put16(c.cdb + 7, sizeof(d));
    IOReturn r = fetch(&c, d, sizeof(d), 0, &s);
    if (r != kIOReturnSuccess) return s.key == kIllegal ? -1 : 0;
    if (c.moved < 8 || (d[2] & 0x87) != 4) return -1;
    *status = d[5];
    return d[4] & 15;
}

void ClokeOpticalDrive::look()
{
    ClokeSCSICommand c;
    Sense s = { 0, 0, 0 };
    IOReturn r = kIOReturnError;

    IOLockLock(fLock);
    bool changed = fChanged;
    fChanged = false;
    IOLockUnlock(fLock);

    // as long as nothing happened to it, a disc that plays is left alone
    if (fPresent && fEvents && !changed) {
        UInt8 status = 2;
        int event = trayEvent(&status);
        if (event == 0 && (status & 2)) return;
        if (event < 0) fEvents = false;
        if (event == 1) {
            // only a locked drive asks. We never lock it, but another system may have
            leave();
            doEjectMedia();
            return;
        }
        changed = event == 2 || event == 4;
    }

    clear(&c, kTestUnitReady, 6, kShort);
    for (int i = 0; i < 6; i++) {
        r = run(&c, &s);
        if (r == kIOReturnSuccess || s.key != kAttention) break;
        if (s.code == 0x28) changed = true;
    }
    if (fStopping || r == kIOReturnNoDevice) return;

    if (r == kIOReturnSuccess) {
        if (fPresent && changed) leave();
        if (!fPresent) {
            // the drive still has the arrival of this very disc to report, that is no news any more
            UInt8 status = 0;
            for (int i = 0, event = 1; i < 4 && event && fEvents; i++) {
                event = trayEvent(&status);
                if (event < 0) fEvents = false;
            }
            arrive();
        }
    } else if (s.key == kNotReady && s.code == 4) {
        if (fPresent) leave();
        setState(kStateReading);
    } else if (s.key == kNotReady && s.code == 0x3a) {
        if (fPresent) leave();
        setState(kStateEmpty);
    } else if (s.key == kNotReady || s.key == kMediumError || s.key == kIllegal) {
        // 30: a disc this drive cannot read, such as a Blu-ray disc in a DVD drive
        if (fPresent) leave();
        setState(kStateUnreadable);
    }
}

bool ClokeOpticalDrive::load(Disc *d)
{
    UInt8 b[34];
    ClokeSCSICommand c;
    bzero(d, sizeof(*d));

    clear(&c, kGetConfiguration, 10, kShort);
    c.cdb[1] = 2;
    put16(c.cdb + 7, 8);
    UInt32 profile = fetch(&c, b, 8, kSpinUp) == kIOReturnSuccess ? get16(b + 6) : 0;
    switch (profile) {
    case 0x08: d->type = kCDMediaTypeROM; break;
    case 0x09: d->type = kCDMediaTypeR; break;
    case 0x0a: d->type = kCDMediaTypeRW; break;
    case 0x10: d->type = kDVDMediaTypeROM; break;
    case 0x11: case 0x15: case 0x16: d->type = kDVDMediaTypeR; break;
    case 0x12: d->type = kDVDMediaTypeRAM; break;
    case 0x13: case 0x14: case 0x17: d->type = kDVDMediaTypeRW; break;
    case 0x1a: case 0x2a: d->type = kDVDMediaTypePlusRW; break;
    case 0x1b: case 0x2b: d->type = kDVDMediaTypePlusR; break;
    case 0x40: d->type = kBDMediaTypeROM; break;
    case 0x41: case 0x42: d->type = kBDMediaTypeR; break;
    case 0x43: d->type = kBDMediaTypeRE; break;
    case 0x50: d->type = kDVDMediaTypeHDROM; break;
    case 0x51: case 0x58: d->type = kDVDMediaTypeHDR; break;
    case 0x52: d->type = kDVDMediaTypeHDRAM; break;
    case 0x53: case 0x5a: d->type = kDVDMediaTypeHDRW; break;
    }

    // an unwritten disc has no size
    clear(&c, kReadDiscInfo, 10, kShort);
    put16(c.cdb + 7, 34);
    d->blank = fetch(&c, b, 34, kSpinUp) == kIOReturnSuccess && c.moved > 2 && (b[2] & 3) == 0;

    clear(&c, kReadCapacity, 10, kReadTime);
    d->blockSize = 2048;
    if (!d->blank && fetch(&c, b, 8, kSpinUp) == kIOReturnSuccess && get32(b)) d->blocks = get32(b) + 1;

    // the end of the last track. A drive that will not say how large an audio CD is knows this, and one that does not
    // say what kind of disc it has shows it by knowing it at all
    if (!d->blank && (!d->type || (!d->blocks && d->type <= kCDMediaTypeMax))) {
        clear(&c, kReadTOC, 10, kReadTime);
        c.cdb[6] = 0xaa;
        put16(c.cdb + 7, 12);
        bool toc = fetch(&c, b, 12, kSpinUp) == kIOReturnSuccess && b[6] == 0xaa;
        if (toc && !d->blocks) d->blocks = get32(b + 8);
        if (!d->type) d->type = toc && d->blocks < 500000 ? kCDMediaTypeROM : kDVDMediaTypeROM;
    }
    return d->blank || d->blocks;
}

void ClokeOpticalDrive::arrive()
{
    Disc d;
    setState(kStateReading);
    if (!load(&d)) {
        if (!fStopping) setState(kStateUnreadable);
        return;
    }
    IOLockLock(fLock);
    fDisc = d;
    if (!fStopping) fPresent = true;
    IOLockUnlock(fLock);
    if (!fPresent) return;
    setState(kStateReady);
    Log("%s disc, type %x, %u blocks%s", fProduct, d.type, d.blocks, d.blank ? ", empty" : "");
    messageClients(kIOMessageMediaStateHasChanged, (void *)(uintptr_t)kIOMediaStateOnline);
}

void ClokeOpticalDrive::leave()
{
    fPresent = false;
    fSpeed = 0;
    messageClients(kIOMessageMediaStateHasChanged, (void *)(uintptr_t)kIOMediaStateOffline);
}

IOReturn ClokeOpticalDrive::doEjectMedia(void)
{
    ClokeSCSICommand c;
    Sense s;
    fPresent = false;
    clear(&c, kPreventAllow, 6, kShort);
    run(&c, NULL);
    clear(&c, kStartStop, 6, kMechanics);
    c.cdb[4] = 2;                                           // the disc out, whether it turns or not
    IOReturn r = perform(&c, kShort, &s);
    if (s.key == kNotReady && s.code == 0x3a) r = kIOReturnSuccess;
    if (r != kIOReturnSuccess) Log("eject refused, %x/%02x/%02x", s.key, s.code, s.detail);
    lookNow(false);                                         // still in: the watcher brings the disc back
    return r;
}

// ---- reading ----

IOReturn ClokeOpticalDrive::submit(Request *from)
{
    Request *q = (Request *)IOMalloc(sizeof(*q));
    if (!q) return kIOReturnNoMemory;
    *q = *from;
    q->next = NULL;
    IOLockLock(fLock);
    bool ok = fPresent && !fStopping;
    if (ok) {
        if (fFirst) fLast->next = q;
        else fFirst = q;
        fLast = q;
        IOLockWakeup(fLock, &fFirst, true);
    }
    IOLockUnlock(fLock);
    if (!ok) {
        IOFree(q, sizeof(*q));
        return kIOReturnNoMedia;
    }
    return kIOReturnSuccess;
}

void ClokeOpticalDrive::serveThread(void *me, wait_result_t)
{
    ((ClokeOpticalDrive *)me)->serveLoop();
    ((ClokeOpticalDrive *)me)->threadDone();
    thread_terminate(current_thread());
}

void ClokeOpticalDrive::serveLoop()
{
    IOLockLock(fLock);
    for (;;) {
        Request *q = fFirst;
        if (!q) {
            if (fStopping) break;
            IOLockSleep(fLock, &fFirst, THREAD_UNINT);
            continue;
        }
        fFirst = q->next;
        IOLockUnlock(fLock);
        serve(q);
        IOFree(q, sizeof(*q));
        IOLockLock(fLock);
    }
    IOLockUnlock(fLock);
}

void ClokeOpticalDrive::serve(Request *q)
{
    ClokeSCSICommand c;
    Sense s = { 0, 0, 0 };
    UInt32 length = (UInt32)q->buffer->getLength();
    IOReturn r = fPresent ? q->buffer->prepare() : kIOReturnNoMedia;

    if (r == kIOReturnSuccess) {
        clear(&c, q->raw ? kReadCD : kRead10, q->raw ? 12 : 10, kReadTime);
        put32(c.cdb + 2, q->block);
        if (q->raw) {
            c.cdb[1] = q->kind << 2;
            c.cdb[6] = q->count >> 16;
            put16(c.cdb + 7, q->count & 0xffff);
            c.cdb[9] = q->area & ~(kCDSectorAreaSubChannel | kCDSectorAreaSubChannelQ);
            c.cdb[10] = q->area & kCDSectorAreaSubChannel ? 1 : q->area & kCDSectorAreaSubChannelQ ? 2 : 0;
        } else {
            put16(c.cdb + 7, q->count);
        }
        c.buffer = q->buffer;
        c.length = length;
        c.exact = true;
        r = perform(&c, kSpinUp, &s);
        if (r == kIOReturnSuccess && c.moved != length) r = kIOReturnUnderrun;
        q->buffer->complete();
        // whoever looks for a file system on an audio CD, or for the edge of a disc, gets refused and that is all right
        if (r != kIOReturnSuccess && r != kIOReturnNoMedia && r != kIOReturnNotPermitted && r != kIOReturnNoDevice &&
            r != kIOReturnUnsupported)
            Log("read of %u at %u failed, %x/%02x/%02x, %08x", q->count, q->block, s.key, s.code, s.detail, r);
    }
    IOStorage::complete(&q->completion, r, r == kIOReturnSuccess ? length : 0);
}

// Once a completion was called its owner is gone, so from there on only success may come back (see the disk driver)
IOReturn ClokeOpticalDrive::doAsyncReadWrite(IOMemoryDescriptor *buffer, UInt64 block, UInt64 nblks,
                                             IOStorageAttributes *attributes, IOStorageCompletion *completion)
{
    if (!buffer || !nblks || nblks > 0xffff || !completion) return kIOReturnBadArgument;
    if (buffer->getDirection() & kIODirectionOut) return kIOReturnNotWritable;
    if (block + nblks > 0xffffffffULL || buffer->getLength() != nblks * fDisc.blockSize) return kIOReturnBadArgument;
    Request q = { NULL, buffer, (UInt32)block, (UInt32)nblks, false, 0, 0, *completion };
    return submit(&q);
}

IOReturn ClokeOpticalDrive::doAsyncReadCD(IOMemoryDescriptor *buffer, UInt32 block, UInt32 nblks, CDSectorArea sectorArea,
                                          CDSectorType sectorType, IOStorageCompletion completion)
{
    if (!buffer || !nblks || buffer->getLength() % nblks) return kIOReturnBadArgument;
    Request q = { NULL, buffer, block, nblks, true, (UInt8)sectorArea, (UInt8)sectorType, completion };
    return submit(&q);
}

// ---- answers ----

IOReturn ClokeOpticalDrive::doSynchronize(UInt64, UInt64, IOStorageSynchronizeOptions) { return kIOReturnSuccess; }
IOReturn ClokeOpticalDrive::doFormatMedia(UInt64) { return kIOReturnUnsupported; }
UInt32 ClokeOpticalDrive::doGetFormatCapacities(UInt64 *, UInt32) const { return 0; }
char *ClokeOpticalDrive::getVendorString(void) { return fVendor; }
char *ClokeOpticalDrive::getProductString(void) { return fProduct; }
char *ClokeOpticalDrive::getRevisionString(void) { return fRevision; }
char *ClokeOpticalDrive::getAdditionalDeviceInfoString(void) { return (char *)""; }
IOReturn ClokeOpticalDrive::reportEjectability(bool *is) { *is = true; return kIOReturnSuccess; }
IOReturn ClokeOpticalDrive::reportRemovability(bool *is) { *is = true; return kIOReturnSuccess; }
IOReturn ClokeOpticalDrive::reportWriteProtection(bool *is) { *is = true; return kIOReturnSuccess; }

IOReturn ClokeOpticalDrive::reportBlockSize(UInt64 *size)
{
    *size = fDisc.blockSize ? fDisc.blockSize : 2048;
    return kIOReturnSuccess;
}

IOReturn ClokeOpticalDrive::reportMaxValidBlock(UInt64 *block)
{
    *block = fDisc.blocks ? fDisc.blocks - 1 : 0;
    return kIOReturnSuccess;
}

IOReturn ClokeOpticalDrive::reportMediaState(bool *present, bool *changed)
{
    if (present) *present = fPresent;
    if (changed) *changed = false;
    return kIOReturnSuccess;
}

UInt32 ClokeOpticalDrive::getMediaType(void) { return fPresent && fDisc.type ? fDisc.type : (UInt32)kCDMediaTypeUnknown; }

// ---- CD ----

IOReturn ClokeOpticalDrive::readTOC(IOMemoryDescriptor *buffer) { return readTOC(buffer, kCDTOCFormatTOC, 1, 1, NULL); }

IOReturn ClokeOpticalDrive::readTOC(IOMemoryDescriptor *buffer, CDTOCFormat format, UInt8 msf, UInt8 track, UInt16 *actual)
{
    ClokeSCSICommand c;
    clear(&c, kReadTOC, 10, kReadTime);
    c.cdb[1] = msf ? 2 : 0;
    c.cdb[2] = format & 15;
    c.cdb[6] = track;
    put16(c.cdb + 7, (UInt32)IOMin(buffer ? buffer->getLength() : 0, 0xffff));
    return fetchFor(&c, buffer, actual);
}

IOReturn ClokeOpticalDrive::readDiscInfo(IOMemoryDescriptor *buffer, UInt16 *actual)
{
    ClokeSCSICommand c;
    clear(&c, kReadDiscInfo, 10, kReadTime);
    put16(c.cdb + 7, (UInt32)IOMin(buffer ? buffer->getLength() : 0, 0xffff));
    return fetchFor(&c, buffer, actual);
}

IOReturn ClokeOpticalDrive::readTrackInfo(IOMemoryDescriptor *buffer, UInt32 address, CDTrackInfoAddressType addressType,
                                          UInt16 *actual)
{
    ClokeSCSICommand c;
    clear(&c, kReadTrackInfo, 10, kReadTime);
    c.cdb[1] = addressType & 3;
    put32(c.cdb + 2, address);
    put16(c.cdb + 7, (UInt32)IOMin(buffer ? buffer->getLength() : 0, 0xffff));
    return fetchFor(&c, buffer, actual);
}

// format 2: the catalog number of the disc, 3: the recording code of a track
IOReturn ClokeOpticalDrive::readMCN(CDMCN mcn)
{
    UInt8 d[24];
    ClokeSCSICommand c;
    if (!fPresent) return kIOReturnNoMedia;
    clear(&c, kReadSubChannel, 10, kReadTime);
    c.cdb[1] = 2;
    c.cdb[2] = 0x40;
    c.cdb[3] = 2;
    put16(c.cdb + 7, sizeof(d));
    IOReturn r = fetch(&c, d, sizeof(d), kSpinUp);
    if (r != kIOReturnSuccess) return r;
    if (!(d[8] & 0x80)) return kIOReturnNotFound;
    memcpy(mcn, d + 9, kCDMCNMaxLength);
    mcn[kCDMCNMaxLength] = 0;
    return kIOReturnSuccess;
}

IOReturn ClokeOpticalDrive::readISRC(UInt8 track, CDISRC isrc)
{
    UInt8 d[24];
    ClokeSCSICommand c;
    if (!fPresent) return kIOReturnNoMedia;
    clear(&c, kReadSubChannel, 10, kReadTime);
    c.cdb[1] = 2;
    c.cdb[2] = 0x40;
    c.cdb[3] = 3;
    c.cdb[6] = track;
    put16(c.cdb + 7, sizeof(d));
    IOReturn r = fetch(&c, d, sizeof(d), kSpinUp);
    if (r != kIOReturnSuccess) return r;
    if (!(d[8] & 0x80)) return kIOReturnNotFound;
    memcpy(isrc, d + 9, kCDISRCMaxLength);
    isrc[kCDISRCMaxLength] = 0;
    return kIOReturnSuccess;
}

IOReturn ClokeOpticalDrive::getSpeed(UInt16 *speed)
{
    UInt8 d[32];
    ClokeSCSICommand c;
    if (!fSpeed) {
        clear(&c, kModeSense10, 10, kShort);
        c.cdb[1] = 8;
        c.cdb[2] = 0x2a;
        put16(c.cdb + 7, sizeof(d));
        if (fetch(&c, d, sizeof(d), kShort) == kIOReturnSuccess && (d[8] & 0x3f) == 0x2a) fSpeed = get16(d + 8 + 14);
    }
    *speed = fSpeed;
    return fSpeed ? kIOReturnSuccess : kIOReturnUnsupported;
}

IOReturn ClokeOpticalDrive::setSpeed(UInt16 speed)
{
    ClokeSCSICommand c;
    if (!fPresent) return kIOReturnNoMedia;
    clear(&c, kSetSpeed, 12, kReadTime);
    put16(c.cdb + 2, speed);
    put16(c.cdb + 4, 0xffff);
    IOReturn r = perform(&c, kSpinUp);
    if (r == kIOReturnSuccess) fSpeed = speed;
    return r;
}

// ---- DVD and Blu-ray ----

IOReturn ClokeOpticalDrive::readDiscStructure(IOMemoryDescriptor *buffer, UInt8 format, UInt32 address, UInt8 layer,
                                              UInt8 grantID, UInt8 type)
{
    ClokeSCSICommand c;
    clear(&c, kReadStructure, 12, kReadTime);
    c.cdb[1] = type & 15;
    put32(c.cdb + 2, address);
    c.cdb[6] = layer;
    c.cdb[7] = format;
    put16(c.cdb + 8, (UInt32)IOMin(buffer ? buffer->getLength() : 0, 0xffff));
    c.cdb[10] = grantID << 6;
    return fetchFor(&c, buffer, NULL);
}

IOReturn ClokeOpticalDrive::readDVDStructure(IOMemoryDescriptor *buffer, const DVDStructureFormat format,
                                             const UInt32 address, const UInt8 layer, const UInt8 agid)
{
    return readDiscStructure(buffer, format, address, layer, agid, 0);
}

IOReturn ClokeOpticalDrive::splitTrack(UInt32) { return kIOReturnUnsupported; }

// The two halves of the handshake a program that is allowed to read a protected disc has with the drive. This only carries
// the messages; ClokeOS has no keys and does not decrypt anything
IOReturn ClokeOpticalDrive::reportKey(IOMemoryDescriptor *buffer, const DVDKeyClass keyClass, const UInt32 lba,
                                      const UInt8 agid, const DVDKeyFormat keyFormat)
{
    return reportKey(buffer, keyClass, lba, 0, agid, keyFormat);
}

IOReturn ClokeOpticalDrive::reportKey(IOMemoryDescriptor *buffer, const DVDKeyClass keyClass, const UInt32 lba,
                                      const UInt8 blockCount, const UInt8 agid, const DVDKeyFormat keyFormat)
{
    ClokeSCSICommand c;
    clear(&c, kReportKey, 12, kReadTime);
    put32(c.cdb + 2, lba);
    c.cdb[6] = blockCount;
    c.cdb[7] = keyClass;
    c.cdb[10] = agid << 6 | (keyFormat & 0x3f);
    if (keyFormat == kDVDKeyFormatAGID_Invalidate) {
        if (!fPresent) return kIOReturnNoMedia;
        return perform(&c, kShort);
    }
    put16(c.cdb + 8, (UInt32)IOMin(buffer ? buffer->getLength() : 0, 0xffff));
    return fetchFor(&c, buffer, NULL);
}

IOReturn ClokeOpticalDrive::sendKey(IOMemoryDescriptor *buffer, const DVDKeyClass keyClass, const UInt8 agid,
                                    const DVDKeyFormat keyFormat)
{
    ClokeSCSICommand c;
    if (!fPresent) return kIOReturnNoMedia;
    UInt32 length = buffer ? (UInt32)IOMin(buffer->getLength(), 0xffff) : 0;
    if (!length) return kIOReturnBadArgument;
    IOBufferMemoryDescriptor *mem = IOBufferMemoryDescriptor::inTaskWithOptions(kernel_task, kIODirectionInOut, length);
    if (!mem) return kIOReturnNoMemory;
    IOReturn r = buffer->prepare(kIODirectionOut);
    if (r == kIOReturnSuccess) {
        if (buffer->readBytes(0, mem->getBytesNoCopy(), length) != length) r = kIOReturnVMError;
        buffer->complete(kIODirectionOut);
    }
    if (r == kIOReturnSuccess) {
        clear(&c, kSendKey, 12, kReadTime);
        c.in = false;
        c.cdb[7] = keyClass;
        put16(c.cdb + 8, length);
        c.cdb[10] = agid << 6 | (keyFormat & 0x3f);
        c.buffer = mem;
        c.length = length;
        r = perform(&c, kSpinUp);
    }
    mem->release();
    return r;
}

// ClokeOS: a drive that is a program. Only for tests: QEMU's optical drive knows neither audio CDs nor Blu-ray profiles nor
// scratches. While a program has /dev/clokedrive open, the system has one more optical drive; every command ClokeOptical
// sends can be read there and is answered by writing (drive.c next to this folder does that).
//   read:   struct Question, then the data of a command that writes
//   write:  struct Answer, then the data of a command that reads
#include <IOKit/IOBufferMemoryDescriptor.h>
#include <IOKit/IOLib.h>
#include <IOKit/IOService.h>
#include <miscfs/devfs/devfs.h>
#include <sys/conf.h>
#include <sys/errno.h>
#include <sys/uio.h>
#include "ClokeSCSICommand.h"

struct Question { UInt32 tag, length; UInt8 cdb[16], cdbLength, in, pad[2]; };
struct Answer { UInt32 tag, moved; UInt8 status, pad[3]; };

static const UInt32 kLargest = 128 * 1024;
static IOLock *gLock;
static ClokeSCSICommand *gCommand;                          // under way
static UInt32 gTag;
static bool gBusy, gTaken, gDone, gOpen;
static UInt8 *gData;
static IOService *gRoot, *gNub;

class ClokeTestNub : public IOService
{
    OSDeclareDefaultStructors(ClokeTestNub);
public:
    IOReturn callPlatformFunction(const OSSymbol *name, bool wait, void *command, void *b, void *c, void *d) override;
};
OSDefineMetaClassAndStructors(ClokeTestNub, IOService);

class ClokeTestDrive : public IOService
{
    OSDeclareDefaultStructors(ClokeTestDrive);
public:
    bool start(IOService *provider) override;
};
OSDefineMetaClassAndStructors(ClokeTestDrive, IOService);

IOReturn ClokeTestNub::callPlatformFunction(const OSSymbol *name, bool wait, void *command, void *b, void *d, void *e)
{
    if (!command || !name->isEqualTo(kClokeSCSICommandFunction))
        return IOService::callPlatformFunction(name, wait, command, b, d, e);
    ClokeSCSICommand *c = (ClokeSCSICommand *)command;
    if (c->length > kLargest) return kIOReturnBadArgument;

    IOReturn r = kIOReturnNoDevice;
    AbsoluteTime deadline;
    IOLockLock(gLock);
    while (gBusy && gOpen) IOLockSleep(gLock, &gBusy, THREAD_UNINT);
    if (gOpen) {
        gBusy = true;
        gTaken = gDone = false;
        c->moved = 0;
        c->status = 0;
        gCommand = c;
        gTag++;
        if (!c->in && c->length) c->buffer->readBytes(c->offset, gData, c->length);
        IOLockWakeup(gLock, &gCommand, false);
        clock_interval_to_deadline(c->timeout, kMillisecondScale, &deadline);
        r = kIOReturnTimeout;
        while (!gDone && gOpen)
            if (IOLockSleepDeadline(gLock, &gDone, deadline, THREAD_UNINT) == THREAD_TIMED_OUT) break;
        if (gDone) r = !c->status && c->exact && c->moved != c->length ? kIOReturnUnderrun : kIOReturnSuccess;
        else if (!gOpen) r = kIOReturnNoDevice;
        gCommand = NULL;
        gBusy = false;
        IOLockWakeup(gLock, &gBusy, false);
    }
    IOLockUnlock(gLock);
    return r;
}

static int testOpen(dev_t, int, int, struct proc *)
{
    IOLockLock(gLock);
    bool ok = !gOpen;
    gOpen = true;
    IOLockUnlock(gLock);
    if (!ok) return EBUSY;
    ClokeTestNub *nub = new ClokeTestNub;
    if (!nub || !nub->init(NULL)) return ENOMEM;
    nub->setProperty(kClokeSCSITypeKey, kClokeSCSITypeOptical, 32);
    nub->setName("clokedrive");
    nub->attach(gRoot);
    nub->start(gRoot);
    gNub = nub;
    nub->registerService(kIOServiceAsynchronous);
    return 0;
}

static int testClose(dev_t, int, int, struct proc *)
{
    IOLockLock(gLock);
    gOpen = false;
    IOLockWakeup(gLock, &gDone, false);
    IOLockWakeup(gLock, &gBusy, false);
    IOLockWakeup(gLock, &gCommand, false);
    IOLockUnlock(gLock);
    IOService *nub = gNub;
    gNub = NULL;
    if (nub) {
        nub->terminate(kIOServiceRequired);
        nub->release();
    }
    return 0;
}

static int testRead(dev_t, struct uio *uio, int)
{
    Question q;
    int e = 0;
    IOLockLock(gLock);
    while (gOpen && (!gCommand || gTaken))
        if (IOLockSleep(gLock, &gCommand, THREAD_ABORTSAFE) != THREAD_AWAKENED) { e = EINTR; break; }
    if (!e && !gOpen) e = ENXIO;
    if (!e) {
        bzero(&q, sizeof(q));
        q.tag = gTag;
        q.length = gCommand->length;
        bcopy(gCommand->cdb, q.cdb, sizeof(q.cdb));
        q.cdbLength = gCommand->cdbLength;
        q.in = gCommand->in;
        gTaken = true;
        e = uiomove((caddr_t)&q, sizeof(q), uio);
        if (!e && !q.in && q.length) e = uiomove((caddr_t)gData, (int)q.length, uio);
    }
    IOLockUnlock(gLock);
    return e;
}

static int testWrite(dev_t, struct uio *uio, int)
{
    Answer a;
    int e = uiomove((caddr_t)&a, sizeof(a), uio);
    if (e) return e;
    if (a.moved > kLargest) return EINVAL;
    IOLockLock(gLock);
    // too late: whoever asked has given up
    if (gCommand && gTaken && a.tag == gTag) {
        if (gCommand->in && a.moved) {
            e = uiomove((caddr_t)gData, (int)a.moved, uio);
            if (!e) gCommand->buffer->writeBytes(gCommand->offset, gData, IOMin(a.moved, gCommand->length));
        }
        gCommand->moved = IOMin(a.moved, gCommand->length);
        gCommand->status = a.status;
        gDone = true;
        IOLockWakeup(gLock, &gDone, false);
    } else {
        uio_update(uio, uio_resid(uio));
    }
    IOLockUnlock(gLock);
    return e;
}

static struct cdevsw gSwitch = {
    testOpen, testClose, testRead, testWrite, eno_ioctl, eno_stop, eno_reset, NULL, eno_select, eno_mmap, eno_strat,
    eno_getc, eno_putc, 0
};

bool ClokeTestDrive::start(IOService *provider)
{
    if (!IOService::start(provider)) return false;
    gLock = IOLockAlloc();
    gData = (UInt8 *)IOMalloc(kLargest);
    int major = cdevsw_add(-1, &gSwitch);
    if (!gLock || !gData || major < 0) return false;
    gRoot = this;
    devfs_make_node(makedev(major, 0), DEVFS_CHAR, UID_ROOT, GID_WHEEL, 0600, "clokedrive");
    IOLog("[ClokeTestDrive] /dev/clokedrive\n");
    return true;
}

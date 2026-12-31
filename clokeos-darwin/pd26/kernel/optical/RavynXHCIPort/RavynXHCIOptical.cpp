// ClokeOS: see RavynXHCIOptical.h
#include <IOKit/IOLib.h>
#include <IOKit/storage/IOStorageProtocolCharacteristics.h>
#include "RavynXHCIOptical.h"

#define super IOService
OSDefineMetaClassAndStructors(RavynXHCIOptical, IOService);

static const UInt32 kLargest = 128 * 1024;

RavynXHCIOptical *RavynXHCIOptical::ifOptical(RavynXHCIPort *port, UInt32 index, UInt16 vendor, UInt16 product)
{
    RavynXHCIOptical *me = new RavynXHCIOptical;
    if (!me || !me->init(NULL)) return NULL;
    me->fPort = port;
    me->fIndex = index;
    me->fFunction = OSSymbol::withCStringNoCopy(kClokeSCSICommandFunction);
    me->fCommandLock = IOLockAlloc();

    // INQUIRY is answered by every device at any time
    IOBufferMemoryDescriptor *mem = IOBufferMemoryDescriptor::inTaskWithOptions(kernel_task, kIODirectionInOut, 36);
    bool optical = false;
    if (me->fFunction && me->fCommandLock && mem) {
        ClokeSCSICommand c;
        bzero(&c, sizeof(c));
        c.cdb[0] = 0x12;
        c.cdb[4] = 36;
        c.cdbLength = 6;
        c.in = true;
        c.buffer = mem;
        c.length = 36;
        c.timeout = 10000;
        optical = me->command(&c) == kIOReturnSuccess && !c.status && c.moved >= 5 &&
                  (*(UInt8 *)mem->getBytesNoCopy() & 0x1f) == kClokeSCSITypeOptical;
    }
    OSSafeReleaseNULL(mem);
    if (!optical) {
        me->release();
        return NULL;
    }

    me->setProperty(kClokeSCSITypeKey, kClokeSCSITypeOptical, 32);
    me->setProperty("idVendor", vendor, 32);
    me->setProperty("idProduct", product, 32);
    OSDictionary *how = OSDictionary::withCapacity(2);
    OSString *usb = OSString::withCString(kIOPropertyPhysicalInterconnectTypeUSB);
    OSString *outside = OSString::withCString(kIOPropertyExternalKey);
    if (how && usb && outside) {
        how->setObject(kIOPropertyPhysicalInterconnectTypeKey, usb);
        how->setObject(kIOPropertyPhysicalInterconnectLocationKey, outside);
        me->setProperty(kIOPropertyProtocolCharacteristicsKey, how);
    }
    OSSafeReleaseNULL(how);
    OSSafeReleaseNULL(usb);
    OSSafeReleaseNULL(outside);
    me->setName("usboptical");
    return me;
}

void RavynXHCIOptical::free()
{
    OSSafeReleaseNULL(fFunction);
    OSSafeReleaseNULL(fCBW);
    OSSafeReleaseNULL(fCSW);
    OSSafeReleaseNULL(fData);
    if (fCommandLock) IOLockFree(fCommandLock);
    super::free();
}

void RavynXHCIOptical::retire()
{
    IOLockLock(fCommandLock);
    fGone = true;
    IOLockUnlock(fCommandLock);
}

IOReturn RavynXHCIOptical::callPlatformFunction(const OSSymbol *name, bool wait, void *command_, void *b, void *c, void *d)
{
    if (name == fFunction && command_) return command((ClokeSCSICommand *)command_);
    return super::callPlatformFunction(name, wait, command_, b, c, d);
}

IOReturn RavynXHCIOptical::command(ClokeSCSICommand *c)
{
    if (!c->cdbLength || c->cdbLength > sizeof(c->cdb) || c->length > kLargest || (c->length && !c->buffer))
        return kIOReturnBadArgument;
    IOLockLock(fCommandLock);
    IOReturn r = fGone ? kIOReturnNoDevice : exchange(c);
    IOLockUnlock(fCommandLock);
    return r;
}

// command, data, status. Anything but a proper status ends in a reset, or the device would take the next command for a part
// of this one
IOReturn RavynXHCIOptical::exchange(ClokeSCSICommand *c)
{
    RavynXHCIPort::MSCDevice &m = fPort->fMSC[fIndex];
    if (!m.valid || !fPort->fSlots[m.slotId].bulkInRingMem || !fPort->fSlots[m.slotId].bulkOutRingMem)
        return kIOReturnNoDevice;

    c->moved = 0;
    c->status = 0;
    UInt32 tag = ++fTag;
    UInt8 cc = 0;
    IOBufferMemoryDescriptor *mem = fPort->botBuffer(&fCBW, sizeof(USBBOTCommandBlockWrapper), sizeof(USBBOTCommandBlockWrapper));
    if (!mem) return kIOReturnNoMemory;
    USBBOTCommandBlockWrapper *cbw = (USBBOTCommandBlockWrapper *)mem->getBytesNoCopy();
    bzero(cbw, sizeof(*cbw));
    cbw->dCBWSignature = BOT_CBW_SIGNATURE;
    cbw->dCBWTag = tag;
    cbw->dCBWDataTransferLength = c->length;
    cbw->bmCBWFlags = c->in ? 0x80 : 0;
    // a drive that calls its command set ATAPI expects every command in 12 bytes
    cbw->bCBWCBLength = m.atapi && c->cdbLength < 12 ? 12 : c->cdbLength;
    bcopy(c->cdb, cbw->CBWCB, c->cdbLength);
    bool ok = fPort->bulkTransfer(m.slotId, m.bulkOutEp, false, mem, sizeof(*cbw), 5000, NULL, &cc);
    fPort->botBufferDone(&fCBW, mem);
    if (!ok) {
        fPort->botResetRecovery(fIndex);
        return cc ? kIOReturnIOError : kIOReturnTimeout;
    }

    IOBufferMemoryDescriptor *data = NULL;
    UInt32 moved = 0;
    if (c->length) {
        data = fPort->botBuffer(&fData, kLargest, c->length);
        if (!data) {
            fPort->botResetRecovery(fIndex);
            return kIOReturnNoMemory;
        }
        if (!c->in) c->buffer->readBytes(c->offset, data->getBytesNoCopy(), c->length);
        ok = fPort->bulkTransfer(m.slotId, c->in ? m.bulkInEp : m.bulkOutEp, c->in, data, c->length, c->timeout, &moved, &cc);
        if (!ok && cc != TRB_CC_STALL) {
            fPort->botBufferDone(&fData, data);
            fPort->botResetRecovery(fIndex);
            return cc ? kIOReturnIOError : kIOReturnTimeout;
        }
        if (!ok) moved = 0;                                 // refused half way, the status says so
    }

    IOReturn r = kIOReturnIOError;
    bool inStep = false;
    IOBufferMemoryDescriptor *status = fPort->botBuffer(&fCSW, sizeof(USBBOTCommandStatusWrapper), sizeof(USBBOTCommandStatusWrapper));
    if (status) {
        USBBOTCommandStatusWrapper *csw = (USBBOTCommandStatusWrapper *)status->getBytesNoCopy();
        UInt32 got = 0;
        ok = false;
        for (int i = 0; i < 2 && !ok; i++) {
            bzero(csw, sizeof(*csw));
            ok = fPort->bulkTransfer(m.slotId, m.bulkInEp, true, status, sizeof(*csw), c->timeout, &got, &cc);
            if (!ok && cc != TRB_CC_STALL) break;
        }
        if (!ok && !cc) r = kIOReturnTimeout;
        if (ok && got == sizeof(*csw) && csw->dCSWSignature == BOT_CSW_SIGNATURE && csw->dCSWTag == tag &&
            csw->bCSWStatus < 2) {
            inStep = true;
            r = kIOReturnSuccess;
            c->status = csw->bCSWStatus ? 2 : 0;
            if (csw->dCSWDataResidue <= c->length && c->length - csw->dCSWDataResidue < moved)
                moved = c->length - csw->dCSWDataResidue;
            if (!c->status && c->exact && moved != c->length) r = kIOReturnUnderrun;
        }
        fPort->botBufferDone(&fCSW, status);
    }
    if (!inStep) fPort->botResetRecovery(fIndex);
    if (r == kIOReturnSuccess && !c->status) {
        if (c->in && moved) c->buffer->writeBytes(c->offset, data->getBytesNoCopy(), moved);
        c->moved = moved;
    }
    fPort->botBufferDone(&fData, data);
    return r;
}

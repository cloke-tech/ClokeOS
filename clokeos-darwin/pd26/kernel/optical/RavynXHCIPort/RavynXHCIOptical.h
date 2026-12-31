// ClokeOS: the connection of an optical drive that hangs on the xHCI controller. It passes the commands of ClokeOptical on
// as bulk-only transfers and knows nothing about discs. It has a lock and buffers of its own: a drive that is busy with a
// scratched disc for half a minute must not hold up the stick the system runs from.
#ifndef RAVYN_XHCI_OPTICAL_H
#define RAVYN_XHCI_OPTICAL_H

#include "RavynXHCIPort.h"
#include "ClokeSCSICommand.h"

class RavynXHCIOptical : public IOService
{
    OSDeclareDefaultStructors(RavynXHCIOptical);

public:
    // asks the device what it is; NULL unless it is an optical drive. index: its entry in the port's fMSC
    static RavynXHCIOptical *ifOptical(RavynXHCIPort *port, UInt32 index, UInt16 vendor, UInt16 product);
    // the device is gone: waits for the command under way, later ones fail
    void retire();
    IOReturn callPlatformFunction(const OSSymbol *name, bool wait, void *command, void *, void *, void *) override;
    void free() override;

private:
    RavynXHCIPort *fPort;
    UInt32 fIndex, fTag;
    const OSSymbol *fFunction;
    IOLock *fCommandLock;
    IOBufferMemoryDescriptor *fCBW, *fCSW, *fData;
    bool fGone;

    IOReturn command(ClokeSCSICommand *c);
    IOReturn exchange(ClokeSCSICommand *c);
};

#endif

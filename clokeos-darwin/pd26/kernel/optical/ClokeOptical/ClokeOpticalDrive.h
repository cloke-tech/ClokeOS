// ClokeOS: a drive for CD, DVD, HD DVD and Blu-ray discs. It speaks MMC (the command set all of them share) to the drive
// and offers IOKit the storage device the CD, DVD and Blu-ray families expect, so /dev/rdiskN with their ioctls works as on
// macOS. The connection to the drive is somebody else's (ClokeSCSICommand.h).
#ifndef CLOKE_OPTICAL_DRIVE_H
#define CLOKE_OPTICAL_DRIVE_H

#include <IOKit/IOBufferMemoryDescriptor.h>
#include <IOKit/IOLocks.h>
#include <IOKit/storage/IOBDBlockStorageDevice.h>
#include "ClokeSCSICommand.h"

class ClokeOpticalDrive : public IOBDBlockStorageDevice
{
    OSDeclareDefaultStructors(ClokeOpticalDrive);

public:
    bool start(IOService *provider) override;
    bool willTerminate(IOService *provider, IOOptionBits options) override;
    void stop(IOService *provider) override;
    void free() override;

    // any drive
    IOReturn doAsyncReadWrite(IOMemoryDescriptor *buffer, UInt64 block, UInt64 nblks,
                              IOStorageAttributes *attributes, IOStorageCompletion *completion) override;
    IOReturn doSynchronize(UInt64 block, UInt64 nblks, IOStorageSynchronizeOptions options = 0) override;
    IOReturn doEjectMedia(void) override;
    IOReturn doFormatMedia(UInt64 byteCapacity) override;
    UInt32   doGetFormatCapacities(UInt64 *capacities, UInt32 capacitiesMaxCount) const override;
    char *getVendorString(void) override;
    char *getProductString(void) override;
    char *getRevisionString(void) override;
    char *getAdditionalDeviceInfoString(void) override;
    IOReturn reportBlockSize(UInt64 *blockSize) override;
    IOReturn reportEjectability(bool *isEjectable) override;
    IOReturn reportMaxValidBlock(UInt64 *maxBlock) override;
    IOReturn reportMediaState(bool *mediaPresent, bool *changedState = 0) override;
    IOReturn reportRemovability(bool *isRemovable) override;
    IOReturn reportWriteProtection(bool *isWriteProtected) override;

    // CD
    IOReturn doAsyncReadCD(IOMemoryDescriptor *buffer, UInt32 block, UInt32 nblks, CDSectorArea sectorArea,
                           CDSectorType sectorType, IOStorageCompletion completion) override;
    UInt32   getMediaType(void) override;
    IOReturn readISRC(UInt8 track, CDISRC isrc) override;
    IOReturn readMCN(CDMCN mcn) override;
    IOReturn readTOC(IOMemoryDescriptor *buffer) override;
    IOReturn readTOC(IOMemoryDescriptor *buffer, CDTOCFormat format, UInt8 msf, UInt8 trackSessionNumber,
                     UInt16 *actualByteCount) override;
    IOReturn getSpeed(UInt16 *kilobytesPerSecond) override;
    IOReturn setSpeed(UInt16 kilobytesPerSecond) override;
    IOReturn readDiscInfo(IOMemoryDescriptor *buffer, UInt16 *actualByteCount) override;
    IOReturn readTrackInfo(IOMemoryDescriptor *buffer, UInt32 address, CDTrackInfoAddressType addressType,
                           UInt16 *actualByteCount) override;

    // DVD
    IOReturn reportKey(IOMemoryDescriptor *buffer, const DVDKeyClass keyClass, const UInt32 lba, const UInt8 agid,
                       const DVDKeyFormat keyFormat) override;
    IOReturn reportKey(IOMemoryDescriptor *buffer, const DVDKeyClass keyClass, const UInt32 lba, const UInt8 blockCount,
                       const UInt8 agid, const DVDKeyFormat keyFormat) override;
    IOReturn sendKey(IOMemoryDescriptor *buffer, const DVDKeyClass keyClass, const UInt8 agid,
                     const DVDKeyFormat keyFormat) override;
    IOReturn readDVDStructure(IOMemoryDescriptor *buffer, const DVDStructureFormat format, const UInt32 address,
                              const UInt8 layer, const UInt8 agid) override;

    // Blu-ray
    IOReturn readDiscStructure(IOMemoryDescriptor *buffer, UInt8 format, UInt32 address, UInt8 layer, UInt8 grantID,
                               UInt8 type) override;
    IOReturn splitTrack(UInt32 address) override;

private:
    // why a drive refused a command
    struct Sense { UInt8 key, code, detail; };

    struct Request
    {
        Request            *next;
        IOMemoryDescriptor *buffer;
        UInt32              block, count;
        bool                raw;            // READ CD instead of READ
        UInt8               area, kind;
        IOStorageCompletion completion;
    };

    // what is in the drive
    struct Disc { UInt32 type, blocks, blockSize; bool blank; };

    IOService *fLink;                       // the connection, kept until the last command is back
    const OSSymbol *fFunction;
    IOBufferMemoryDescriptor *fSenseMem;
    IOLock *fCommandLock;                   // a command and the question why it failed belong together
    IOLock *fLock;                          // guards everything below
    Request *fFirst, *fLast;
    UInt32 fThreads;
    bool fStopping, fLook;                  // fLook: do not wait for the next round, look at the drive now
    bool fPresent, fChanged;
    bool fEvents;                           // the drive reports what happened to its tray
    Disc fDisc;
    const char *fState;
    UInt16 fSpeed;
    char fVendor[9], fProduct[17], fRevision[5];

    static void clear(ClokeSCSICommand *c, UInt8 op, UInt8 length, UInt32 timeout);
    static IOReturn meaning(const Sense *s);
    IOReturn run(ClokeSCSICommand *c, Sense *sense);
    IOReturn perform(ClokeSCSICommand *c, UInt32 patience, Sense *sense = NULL);
    IOReturn fetch(ClokeSCSICommand *c, void *into, UInt32 length, UInt32 patience, Sense *sense = NULL);
    IOReturn fetchFor(ClokeSCSICommand *c, IOMemoryDescriptor *buffer, UInt16 *actual);

    void identify();
    void capabilities();
    IOReturn submit(Request *q);
    void serve(Request *q);
    void serveLoop();
    void watchLoop();
    void look();
    bool changedDisc();
    int  trayEvent(UInt8 *status);
    bool load(Disc *d);
    void arrive();
    void leave();
    void setState(const char *state);
    void lookNow(bool changed);
    static void serveThread(void *me, wait_result_t);
    static void watchThread(void *me, wait_result_t);
    void threadDone();
};

#endif

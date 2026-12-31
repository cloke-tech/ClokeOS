// ClokeOS: one SCSI command on its way from the driver of a drive to the connection the drive hangs on (USB, SATA).
//
// The connection is an IOService that carries the peripheral device type from INQUIRY as kClokeSCSITypeKey and runs
//     provider->callPlatformFunction(kClokeSCSICommandFunction, false, ClokeSCSICommand *, NULL, NULL, NULL)
// to completion. It returns success as soon as the drive answered; whether the drive did what it was told is in status.
// Neither side links against the other, so a connection works without the driver and the driver with any connection.
// optical.py puts a copy of this file next to every source that needs it.
#ifndef CLOKE_SCSI_COMMAND_H
#define CLOKE_SCSI_COMMAND_H

#include <IOKit/IOMemoryDescriptor.h>
#include <IOKit/IOReturn.h>

#define kClokeSCSICommandFunction "ClokeSCSICommand"
#define kClokeSCSITypeKey         "SCSI Peripheral Type"
#define kClokeSCSITypeOptical     5

struct ClokeSCSICommand
{
    UInt8   cdb[16];
    UInt8   cdbLength;
    bool    in;                     // the data comes from the drive
    bool    exact;                  // all of length is expected; anything less is an error of the connection
    UInt8   status;                 // back: 0 done, 2 refused (REQUEST SENSE says why)
    IOMemoryDescriptor *buffer;     // prepared; NULL without data
    UInt64  offset;                 // in buffer
    UInt32  length;
    UInt32  moved;                  // back: bytes that really came or went
    UInt32  timeout;                // milliseconds
};

#endif

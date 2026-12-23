// RunTool.m - ein Werkzeug im Hintergrund starten und seine Zeilen lesen, für die Seiten „Softwareupdate“ und „Grafik“

#import "RunTool.h"
#include <errno.h>
#include <unistd.h>

void CKRunTool(NSArray *argv, void (^line)(NSString *), void (^done)(int))
{
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
        NSTask *t = [[[NSTask alloc] init] autorelease];
        NSPipe *out = [NSPipe pipe];
        NSMutableData *buffer = [NSMutableData data];
        int status = -1;

        [t setLaunchPath:argv[0]];
        [t setArguments:[argv subarrayWithRange:NSMakeRange(1, [argv count] - 1)]];
        [t setStandardOutput:out];
        @try {
            int fd = [[out fileHandleForReading] fileDescriptor];
            char piece[4096];
            ssize_t n;

            [t launch];
            // read statt availableData, damit jede Zeile sofort kommt
            while ((n = read(fd, piece, sizeof(piece))) > 0 || (n < 0 && errno == EINTR)) {
                const char *bytes;
                NSUInteger start = 0, length;

                if (n < 0)
                    continue;
                [buffer appendBytes:piece length:(NSUInteger)n];
                bytes = [buffer bytes], length = [buffer length];
                for (NSUInteger i = 0; i < length; i++) {
                    if (bytes[i] != '\n')
                        continue;
                    NSString *one = [[NSString alloc] initWithBytes:bytes + start length:i - start encoding:NSUTF8StringEncoding];

                    dispatch_async(dispatch_get_main_queue(), ^{ line(one ?: @""); [one release]; });
                    start = i + 1;
                }
                [buffer replaceBytesInRange:NSMakeRange(0, start) withBytes:NULL length:0];
            }
            [t waitUntilExit];
            status = [t terminationStatus];
        } @catch (NSException *e) {
            status = -1;
        }
        dispatch_async(dispatch_get_main_queue(), ^{ done(status); });
        [pool release];
    });
}

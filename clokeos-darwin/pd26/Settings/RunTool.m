// RunTool.m - ein Werkzeug im Hintergrund starten und seine Zeilen lesen, für die Seiten „Softwareupdate“ und „Grafik“

#import "RunTool.h"
#import "clokerun.h"

void CKRunTool(NSArray *argv, void (^line)(NSString *), void (^done)(int))
{
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
        NSMutableData *buffer = [NSMutableData data];
        // jede Zeile geht weiter, sobald sie da ist
        int status = ClokeRunToolReading(argv[0], [argv subarrayWithRange:NSMakeRange(1, [argv count] - 1)], NO, ^(const char *piece, size_t size) {
            const char *bytes;
            NSUInteger start = 0, length;

            [buffer appendBytes:piece length:size];
            bytes = [buffer bytes], length = [buffer length];
            for (NSUInteger i = 0; i < length; i++) {
                if (bytes[i] != '\n')
                    continue;
                NSString *one = [[NSString alloc] initWithBytes:bytes + start length:i - start encoding:NSUTF8StringEncoding];

                dispatch_async(dispatch_get_main_queue(), ^{ line(one ?: @""); [one release]; });
                start = i + 1;
            }
            [buffer replaceBytesInRange:NSMakeRange(0, start) withBytes:NULL length:0];
        });
        dispatch_async(dispatch_get_main_queue(), ^{ done(status); });
        [pool release];
    });
}

// Die Discs in den Laufwerken, wie clokeos-discs (macsys/discs.c) sie aufschreibt:
//   device "/dev/rdisk2"   kind "cd", "dvd", "bluray", "hddvd" oder "data"   name (kann leer sein)   volume "/Volumes/…" oder ""
#import <Foundation/Foundation.h>

static inline NSString *ClokeDiscFolder(void) { return [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Caches/org.clokeos.discs"]; }

static inline NSArray *ClokeDiscs(void)
{
    NSString *list = [NSString stringWithContentsOfFile:[ClokeDiscFolder() stringByAppendingPathComponent:@"list"] encoding:NSUTF8StringEncoding error:NULL];
    NSMutableArray *all = [NSMutableArray array];
    for (NSString *line in [list componentsSeparatedByString:@"\n"]) {
        NSArray *f = [line componentsSeparatedByString:@"\t"];
        if ([f count] < 4 || ![f[0] hasPrefix:@"disk"]) continue;
        NSString *device = [@"/dev/r" stringByAppendingString:f[0]];
        if ([[NSFileManager defaultManager] fileExistsAtPath:device])           // die Liste kann von der letzten Sitzung sein
            [all addObject:@{ @"device": device, @"kind": f[1], @"name": f[2], @"volume": f[3] }];
    }
    return all;
}

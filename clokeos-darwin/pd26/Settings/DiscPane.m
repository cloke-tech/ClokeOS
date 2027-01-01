// DiscPane.m - ClokeOS: die Seite „CDs & DVDs“: was beim Einlegen von selbst startet, und die Discs in den Laufwerken.
// Gestartet wird von clokeos-discs (macsys/discs.c), das die Werte bei jeder neuen Disc liest.

#import "SettingsKit.h"
#import "clokediscs.h"
#import <dispatch/dispatch.h>
#import <notify.h>

#define DISCS @"org.clokeos.discs"

static NSArray *inserted;       // wie ClokeDiscs()

@implementation SettingsView (DiscPane)

- (void)loadDiscs
{
    static int token;

    [inserted release];
    inserted = [ClokeDiscs() retain];
    if (token == 0)             // die Ansicht lebt so lange wie das Programm
        notify_register_dispatch("org.clokeos.discs", &token, dispatch_get_main_queue(), ^(int t) {
            [inserted release];
            inserted = [ClokeDiscs() retain];
            [self display];
        });
}

- (NSDictionary *)playRow:(NSString *)label key:(NSString *)key
{
    id value = PDPref(DISCS, key);

    return [self switchRow:label sub:nil on:value == nil || [value boolValue] toggle:^(BOOL on) { PDSetPref(DISCS, key, @(on)); }];
}

- (CGFloat)drawDiscsAt:(CGFloat)y
{
    NSDictionary *kinds = @{ @"cd": T(@"Music CD"), @"dvd": T(@"Video DVD"), @"bluray": T(@"Blu-ray disc"), @"hddvd": T(@"HD DVD"), @"data": T(@"Data disc") };
    NSMutableArray *rows = [NSMutableArray array];

    y = [self title:T(@"Play Automatically When Inserted") at:y];
    y = [self card:@[ [self playRow:T(@"Music CDs") key:@"PlayMusicCD"], [self playRow:T(@"Video DVDs") key:@"PlayDVD"],
                      [self playRow:T(@"Blu-ray discs") key:@"PlayBluRay"], [self playRow:T(@"HD DVDs") key:@"PlayHDDVD"] ] at:y];
    y = [self card:@[ [self switchRow:T(@"Play films in full screen") sub:T(@"When a film starts from a disc.") on:[PDPref(DISCS, @"FullScreen") boolValue]
                               toggle:^(BOOL on) { PDSetPref(DISCS, @"FullScreen", @(on)); }] ] at:y];

    y = [self title:T(@"Inserted Discs") at:y];
    for (NSDictionary *d in inserted) {
        NSString *kind = kinds[d[@"kind"]] ?: kinds[@"data"], *device = d[@"device"];
        NSMutableArray *acts = [NSMutableArray array];

        if (![d[@"kind"] isEqualToString:@"data"])
            [acts addObject:action(T(@"Play"), YES, ^{ CKRunTool(@[ @"/usr/bin/open", @"-a", @"Player", device ], nil, nil); })];
        [acts addObject:action(T(@"Eject"), YES, ^{
            CKRunTool(@[ @"/usr/bin/open", @"--eject", device ], nil, ^(int status) {
                if (status != 0)
                    [self setMessage:T(@"The disc is still in use.")];
            });
        })];
        [rows addObject:[self itemRow:[d[@"name"] length] ? d[@"name"] : kind sub:kind icon:nil actions:acts]];
    }
    if ([rows count] == 0)
        [rows addObject:[self textRow:T(@"There is no disc in a drive.")]];
    y = [self card:rows at:y];
    return [self noticeAt:y];
}

@end

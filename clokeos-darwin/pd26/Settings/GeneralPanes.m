// GeneralPanes.m - ClokeOS: „Allgemein“ und seine Unterseiten Info, Speicher, Datum & Uhrzeit, Teilen und Anmeldeobjekte

#import "SettingsKit.h"
#import "AccountSheet.h"
#include <dirent.h>
#include <fts.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <unistd.h>
uint32_t notify_post(const char *name);

#define ZONES @"/var/db/timezone/zoneinfo"
#define NTP_CONF "/etc/ntp.conf"
#define REMOTE_LOGIN "/etc/ssh/remote-login"

// Zeichen, Farbe und Größe je Bereich der Seite „Speicher“
enum { StoreApps, StoreFiles, StoreAppData, StoreTrash, StoreSystem, StoreOther, StoreKinds };
static double stored[StoreKinds];
static BOOL storeCounting, storeKnown;

static NSArray *loginItems;         // Programmpfade
static NSDictionary *zones;         // Region → Städte
static BOOL remoteLogin, automaticTime;

@implementation SettingsView (GeneralPanes)

- (CGFloat)drawGeneralAt:(CGFloat)y
{
    y = [self card:@[ [self row:104 draw:^(NSRect r) {
        NSDictionary *a = attrs(@"Inter-SemiBold", 17, ink()), *b = attrs(@"Inter-Regular", 12, faint());
        NSRect tile = NSMakeRect(NSMinX(r) + INSET + 2, NSMidY(r) - 32, 64, 64);

        CLDrawTile(tile, CLTileColor(@"gray"), @"settings", glassNow());
        [T(@"General") drawAtPoint:NSMakePoint(NSMaxX(tile) + 18, NSMidY(r) - 30) withAttributes:a];
        CGFloat ty = NSMidY(r) - 5;
        for (NSString *line in wrapped(T(@"Software updates, storage, date and time, login items and what this computer shares."), b, NSMaxX(r) - NSMaxX(tile) - 36)) {
            [line drawAtPoint:NSMakePoint(NSMaxX(tile) + 18, ty) withAttributes:b];
            ty += 16;
        }
    }] ] at:y];
    y = [self card:@[ [self pageRow:@"about" value:clokeVersionString()], [self pageRow:@"update" value:nil], [self pageRow:@"storage" value:nil] ] at:y];
    y = [self card:@[ [self pageRow:@"clock" value:nil], [self pageRow:@"login" value:nil], [self pageRow:@"sharing" value:nil] ] at:y];
    return [self card:@[ [self pageRow:@"boot" value:nil], [self pageRow:@"session" value:nil] ] at:y];
}

#pragma mark Info

- (CGFloat)drawAboutAt:(CGFloat)y
{
    NSString *version = clokeVersionString();
    struct statfs fs;
    NSString *disk = statfs("/", &fs) == 0 ? [NSString stringWithFormat:T(@"%1$@ available of %2$@"), byteString((double)fs.f_bavail * fs.f_bsize), byteString((double)fs.f_blocks * fs.f_bsize)] : @"";

    y = [self card:@[ [self row:128 draw:^(NSRect r) {
        NSRect tile = NSMakeRect(NSMinX(r) + INSET + 6, NSMidY(r) - 44, 88, 88);
        NSString *v = [NSString stringWithFormat:T(@"Version %@"), version];

        CLDrawTile(tile, accent(), @"clokeos", glassNow());
        [@"ClokeOS" drawAtPoint:NSMakePoint(NSMaxX(tile) + 24, NSMidY(r) - 30) withAttributes:attrs(@"Inter-SemiBold", 26, ink())];
        [v drawAtPoint:NSMakePoint(NSMaxX(tile) + 25, NSMidY(r) + 6) withAttributes:attrs(@"Inter-Regular", 13, soft())];
    }] ] at:y];
    y = [self noticeAt:y];
    y = [self card:@[
        [self itemRow:T(@"Computer name") sub:PDHostName() icon:nil actions:@[ action(T(@"Change…"), YES, ^{ [self renameComputer]; }) ]],
        [self valueRow:T(@"Processor") value:PDProcessor()],
        [self valueRow:T(@"Memory") value:PDMemory()],
        [self valueRow:T(@"Graphics") value:PDGraphics()],
        [self valueRow:T(@"Startup disk") value:disk],
    ] at:y];
    y = [self card:@[
        [self valueRow:T(@"Kernel") value:PDKernelVersion()],
        [self valueRow:T(@"Base") value:[NSString stringWithFormat:@"%@ %@ (%@)", PDProductName(), PDSystemVersion(), PDBuildVersion()]],
        [self valueRow:T(@"Source") value:@"github.com/cloke-tech/ClokeOS"],
    ] at:y];
    return [self card:@[
        [self buttonRow:T(@"System Report…") note:T(@"Everything about the hardware and the drivers.") action:^{
            [[NSWorkspace sharedWorkspace] launchApplication:@"/Applications/Utilities/System Information.app"];
        }],
        [self pageRow:@"storage" value:nil],
        [self pageRow:@"displays" value:nil],
    ] at:y];
}

#pragma mark Speicher

// belegte Bytes unter einem Ordner, ohne andere Laufwerke; harte Verweise zählen einmal
static double sizeOf(NSString *path, NSString *skip)
{
    char *roots[] = { (char *)[path fileSystemRepresentation], NULL };
    NSMutableSet *linked = [NSMutableSet set];
    FTS *tree = fts_open(roots, FTS_PHYSICAL | FTS_XDEV | FTS_NOCHDIR, NULL);
    double sum = 0;
    FTSENT *e;

    if (tree == NULL)
        return 0;
    while ((e = fts_read(tree)) != NULL) {
        if (e->fts_info == FTS_D && skip != nil && [skip isEqualToString:[NSString stringWithUTF8String:e->fts_path] ?: @""]) {
            fts_set(tree, e, FTS_SKIP);
            continue;
        }
        if (e->fts_info != FTS_F && e->fts_info != FTS_D)
            continue;
        if (e->fts_info == FTS_F && e->fts_statp->st_nlink > 1) {
            NSNumber *inode = @(e->fts_statp->st_ino);

            if ([linked containsObject:inode])
                continue;
            [linked addObject:inode];
        }
        sum += (double)e->fts_statp->st_blocks * 512;
    }
    fts_close(tree);
    return sum;
}

- (void)loadStorage
{
    NSString *home = NSHomeDirectory();

    if (storeCounting)
        return;
    storeCounting = YES;
    [self retain];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
        NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
        double found[StoreKinds] = { 0 }, all = 0;
        struct statfs fs;

        found[StoreApps] = sizeOf(@"/Applications", nil) + sizeOf([home stringByAppendingPathComponent:@"Applications"], nil);
        found[StoreAppData] = sizeOf([home stringByAppendingPathComponent:@"Library"], nil);
        found[StoreTrash] = sizeOf([home stringByAppendingPathComponent:@".Trash"], nil);
        for (NSString *f in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:home error:NULL])
            if (![@[ @"Library", @".Trash", @"Applications" ] containsObject:f])
                found[StoreFiles] += sizeOf([home stringByAppendingPathComponent:f], nil);
        for (NSString *d in @[ @"/System", @"/usr", @"/Library", @"/bin", @"/sbin", @"/libexec", @"/nix", @"/opt" ])
            found[StoreSystem] += sizeOf(d, nil);
        if (statfs("/", &fs) == 0)
            all = (double)(fs.f_blocks - fs.f_bfree) * fs.f_bsize;
        for (int i = 0; i < StoreOther; i++)
            all -= found[i];
        found[StoreOther] = MAX(all, 0);
        NSData *result = [NSData dataWithBytes:found length:sizeof(found)];

        dispatch_async(dispatch_get_main_queue(), ^{
            memcpy(stored, [result bytes], sizeof(stored));
            storeCounting = NO;
            storeKnown = YES;
            [self display];
            [self release];
        });
        [pool release];
    });
}

- (CGFloat)drawStorageAt:(CGFloat)y
{
    static NSString *const colors[StoreKinds] = { @"blue", @"purple", @"orange", @"red", @"graphite", @"gray" };
    NSArray *names = @[ T(@"Applications"), T(@"Your files"), T(@"Application data"), T(@"Trash"), @"ClokeOS", T(@"Other") ];
    struct statfs fs;
    double total, left;
    NSMutableArray *rows = [NSMutableArray array];

    if (statfs("/", &fs) != 0)
        return y;
    total = (double)fs.f_blocks * fs.f_bsize;
    left = (double)fs.f_bavail * fs.f_bsize;
    y = [self card:@[ [self row:86 draw:^(NSRect r) {
        NSRect bar = NSMakeRect(NSMinX(r) + INSET, NSMaxY(r) - 38, NSWidth(r) - 2 * INSET, 22);
        CGFloat x = NSMinX(bar);

        [self drawLabel:PDStartupDisk() sub:[NSString stringWithFormat:T(@"%1$@ available of %2$@"), byteString(left), byteString(total)]
                     in:NSMakeRect(NSMinX(r) + INSET, NSMinY(r) + 2, NSWidth(r) - 2 * INSET, 44) code:NO];
        fillRounded(bar, 6, trough());
        if (!storeKnown) {
            fillRounded(NSMakeRect(x, NSMinY(bar), MAX(12, NSWidth(bar) * (1 - left / total)), 22), 6, soft());
            return;
        }
        // jedes Stück mindestens 2 Punkte breit, die Lücken zeigen den Grund
        for (int i = 0; i < StoreKinds; i++) {
            CGFloat w = floor(NSWidth(bar) * stored[i] / total);

            if (w < 2)
                continue;
            fillRounded(NSMakeRect(x, NSMinY(bar), w - 1, 22), x == NSMinX(bar) ? 6 : 2, CLTileColor(colors[i]));
            x += w;
        }
    }] ] at:y];
    if (!storeKnown)
        return [self card:@[ [self valueRow:T(@"Calculating…") value:nil] ] at:y];
    for (int i = 0; i < StoreKinds; i++) {
        double size = stored[i];
        NSString *name = names[i], *color = colors[i];
        BOOL trash = i == StoreTrash && size > 1e5;

        [rows addObject:[self row:ROW_MIN draw:^(NSRect r) {
            CGFloat right = NSMaxX(r) - INSET;
            NSDictionary *a = attrs(@"Inter-Regular", 13, soft());
            NSString *s = byteString(size);

            fillRounded(NSMakeRect(NSMinX(r) + INSET, NSMidY(r) - 6, 12, 12), 4, CLTileColor(color));
            right -= [s sizeWithAttributes:a].width;
            [s drawAtPoint:NSMakePoint(right, floor(NSMidY(r) - [s sizeWithAttributes:a].height / 2)) withAttributes:a];
            if (trash)
                right = [self control:T(@"Open Trash") button:NO right:right - 14 mid:NSMidY(r) action:^{
                    [self openInFiles:[NSHomeDirectory() stringByAppendingPathComponent:@".Trash"]];
                }];
            [self drawLabel:name sub:nil in:NSMakeRect(NSMinX(r) + INSET + 22, NSMinY(r), right - NSMinX(r) - INSET - 34, NSHeight(r)) code:NO];
        }]];
    }
    return [self card:rows at:y];
}

// Ordner im Fundus zeigen
- (void)openInFiles:(NSString *)path
{
    CKRunTool(@[ @"/usr/bin/open", path ], ^(NSString *line) {}, ^(int status) {});
}

#pragma mark Datum und Uhrzeit

- (void)loadClock
{
    automaticTime = access(NTP_CONF, F_OK) == 0;
    if (zones != nil)
        return;
    NSMutableDictionary *found = [NSMutableDictionary dictionary];
    NSFileManager *fm = [NSFileManager defaultManager];

    for (NSString *region in @[ @"Africa", @"America", @"Antarctica", @"Arctic", @"Asia", @"Atlantic", @"Australia", @"Europe", @"Indian", @"Pacific" ]) {
        NSString *dir = [ZONES stringByAppendingPathComponent:region];
        NSMutableArray *cities = [NSMutableArray array];

        for (NSString *f in [[fm subpathsAtPath:dir] sortedArrayUsingSelector:@selector(compare:)]) {
            BOOL folder = NO;

            if ([fm fileExistsAtPath:[dir stringByAppendingPathComponent:f] isDirectory:&folder] && !folder)
                [cities addObject:f];
        }
        if ([cities count] > 0)
            found[region] = cities;
    }
    zones = [found copy];
}

- (void)setZone:(NSString *)zone
{
    NSString *script = @"[ -r \"$1/$2\" ] && ln -sf \"$1/$2\" /etc/localtime.neu && mv -f /etc/localtime.neu /etc/localtime";

    [self admin:@[ @"/bin/sh", @"-c", script, @"sh", ZONES, zone ] done:^(BOOL ok) {
        if (!ok)
            return;
        [NSTimeZone resetSystemTimeZone];
        tzset();
        notify_post("com.apple.system.timezone");
        [[NSDistributedNotificationCenter defaultCenter] postNotificationName:@"org.clokeos.MenuBarChanged" object:nil userInfo:nil deliverImmediately:YES];
    }];
}

// Untermenü mit Städten; lange Regionen in Stücken nach dem Alphabet, damit jedes Menü auf den Bildschirm passt
- (NSMenu *)citiesOf:(NSString *)region current:(NSString *)current
{
    NSMenu *menu = [[[NSMenu alloc] initWithTitle:region] autorelease];
    NSArray *cities = zones[region];
    NSUInteger n = [cities count], parts = (n + 21) / 22, most = parts > 1 ? (n + parts - 1) / parts : 22;   // gleich lange Stücke, kein einzelner Rest

    for (NSUInteger at = 0; at < n; at += most) {
        NSArray *part = [cities subarrayWithRange:NSMakeRange(at, MIN(most, n - at))];
        NSMenu *into = menu;

        if (n > most) {
            NSMenuItem *item = [menu addItemWithTitle:[NSString stringWithFormat:@"%@ – %@", [part[0] stringByReplacingOccurrencesOfString:@"_" withString:@" "],
                                                       [[part lastObject] stringByReplacingOccurrencesOfString:@"_" withString:@" "]] action:NULL keyEquivalent:@""];

            into = [[[NSMenu alloc] initWithTitle:[item title]] autorelease];
            [item setSubmenu:into];
        }
        for (NSString *city in part) {
            NSString *zone = [NSString stringWithFormat:@"%@/%@", region, city];

            [self addTo:into title:[[city stringByReplacingOccurrencesOfString:@"_" withString:@" "] stringByReplacingOccurrencesOfString:@"/" withString:@", "]
                     on:[zone isEqualToString:current] action:^{ [self setZone:zone]; }];
        }
    }
    return menu;
}

- (NSMenu *)zoneMenu:(NSString *)current
{
    NSMenu *menu = [[[NSMenu alloc] initWithTitle:@"Zone"] autorelease];

    for (NSString *region in [[zones allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
        NSMenuItem *item = [menu addItemWithTitle:T(region) action:NULL keyEquivalent:@""];

        [item setSubmenu:[self citiesOf:region current:current]];
        if ([current hasPrefix:[region stringByAppendingString:@"/"]])
            [item setState:NSOnState];
    }
    [self addTo:menu title:@"UTC" on:[current hasSuffix:@"UTC"] action:^{ [self setZone:@"Etc/UTC"]; }];
    return menu;
}

- (void)setTimeByHand
{
    NSDateFormatter *day = [[[NSDateFormatter alloc] init] autorelease], *time = [[[NSDateFormatter alloc] init] autorelease];

    [day setDateFormat:@"yyyy-MM-dd"];
    [time setDateFormat:@"HH:mm"];
    [AccountSheet symbol:@"clock" tile:@"blue"];
    [AccountSheet showTitle:T(@"Set the date and time.") message:T(@"Date as 2026-12-31, time as 14:05.")
                     fields:@[ @[ T(@"Date:"), @NO, [day stringFromDate:[NSDate date]] ], @[ T(@"Time:"), @NO, [time stringFromDate:[NSDate date]] ] ]
                      check:nil choices:nil pictures:nil selected:nil button:T(@"Set") destructive:NO accent:accent()
                     submit:^NSString *(NSArray *v, BOOL checked, NSInteger choice, NSString *picture) {
        struct tm tm = { 0 };
        int n = 0;
        const char *text = [[NSString stringWithFormat:@"%@ %@", v[0], v[1]] UTF8String];
        time_t t;

        if (sscanf(text, "%d-%d-%d %d:%d%n", &tm.tm_year, &tm.tm_mon, &tm.tm_mday, &tm.tm_hour, &tm.tm_min, &n) != 5 || tm.tm_year < 2000 || tm.tm_year > 2099 ||
            tm.tm_mon < 1 || tm.tm_mon > 12 || tm.tm_mday < 1 || tm.tm_mday > 31 || tm.tm_hour < 0 || tm.tm_hour > 23 || tm.tm_min < 0 || tm.tm_min > 59)
            return T(@"Enter the date as 2026-12-31 and the time as 14:05.");
        tm.tm_year -= 1900;
        tm.tm_mon -= 1;
        tm.tm_isdst = -1;
        t = mktime(&tm);
        dispatch_async(dispatch_get_main_queue(), ^{
            [self admin:@[ @"/bin/date", [NSString stringWithFormat:@"@%ld", (long)t] ] done:^(BOOL ok) {
                [[NSDistributedNotificationCenter defaultCenter] postNotificationName:@"org.clokeos.MenuBarChanged" object:nil userInfo:nil deliverImmediately:YES];
            }];
        });
        return nil;
    } done:nil];
}

- (CGFloat)drawClockAt:(CGFloat)y
{
    NSDateFormatter *f = [[[NSDateFormatter alloc] init] autorelease];
    NSString *zone = PDTimeZone(), *now;

    [f setDateStyle:NSDateFormatterFullStyle];
    [f setTimeStyle:NSDateFormatterShortStyle];
    now = [f stringFromDate:[NSDate date]];
    y = [self noticeAt:y];
    y = [self card:@[
        [self switchRow:T(@"Set date and time automatically") sub:T(@"From time servers on the internet.") on:automaticTime toggle:^(BOOL on) {
            // ntpd läuft, solange es seine Datei gibt (org.ntp.ntpd); ausgeschaltet liegt sie daneben
            NSString *script = on ? @"[ -e /etc/ntp.conf ] || mv /etc/ntp.conf.off /etc/ntp.conf; launchctl start org.ntp.ntpd; true"
                                  : @"mv /etc/ntp.conf /etc/ntp.conf.off && { launchctl stop org.ntp.ntpd; true; }";

            automaticTime = on;
            [self setNeedsDisplay:YES];
            [self admin:@[ @"/bin/sh", @"-c", script ] done:^(BOOL ok) { [self loadClock]; }];
        }],
        automaticTime ? [self valueRow:T(@"Date and time") value:now]
                      : [self itemRow:T(@"Date and time") sub:now icon:nil actions:@[ action(T(@"Set…"), YES, ^{ [self setTimeByHand]; }) ]],
        [self menuRow:T(@"Time zone") sub:nil title:[[[zone lastPathComponent] stringByReplacingOccurrencesOfString:@"_" withString:@" "]
            stringByAppendingFormat:@" (%@)", [[NSTimeZone systemTimeZone] abbreviation] ?: @""] menu:^NSMenu *{ return [self zoneMenu:zone]; }],
    ] at:y];
    y = [self title:T(@"Clock in the Menu Bar") at:y];
    return [self card:[self clockRows] at:y];
}

#pragma mark Teilen

- (void)loadSharing
{
    remoteLogin = access(REMOTE_LOGIN, F_OK) == 0;
}

- (void)renameComputer
{
    [AccountSheet symbol:@"monitor" tile:@"gray"];
    [AccountSheet showTitle:T(@"Change the name of this computer.") message:T(@"Other devices on the network see this name. Letters, digits, dots and hyphens.")
                     fields:@[ @[ T(@"Name:"), @NO, PDHostName() ] ] check:nil choices:nil pictures:nil selected:nil button:T(@"Change") destructive:NO accent:accent()
                     submit:^NSString *(NSArray *v, BOOL checked, NSInteger choice, NSString *picture) {
        NSString *name = [[v[0] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] stringByReplacingOccurrencesOfString:@" " withString:@"-"];

        if ([name length] == 0 || [name length] > 63)
            return T(@"Enter a name with up to 63 characters.");
        for (NSUInteger i = 0; i < [name length]; i++) {
            unichar c = [name characterAtIndex:i];

            if (!((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || (c == '.' && i > 0) || (c == '-' && i > 0)))
                return T(@"Only letters, digits, dots and hyphens are possible, and a letter or digit comes first.");
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [self admin:@[ @"/bin/sh", @"-c", @"printf '%s\\n' \"$1\" > /etc/clokeos-hostname && /usr/libexec/pd-set-hostname", @"sh", name ] done:nil];
        });
        return nil;
    } done:nil];
}

- (CGFloat)drawSharingAt:(CGFloat)y
{
    NSString *address = nil, *user = PDAccount()[@"short"] ?: @"user";
    NSMutableArray *rows = [NSMutableArray array];

    for (NSDictionary *i in PDNetworkInterfaces())
        if (address == nil && i[@"ip"] != nil)
            address = i[@"ip"];
    y = [self noticeAt:y];
    y = [self card:@[ [self itemRow:T(@"Computer name") sub:PDHostName() icon:nil actions:@[ action(T(@"Change…"), YES, ^{ [self renameComputer]; }) ]] ] at:y];
    y = [self title:T(@"Services") at:y];
    [rows addObject:[self switchRow:T(@"Remote Login") sub:T(@"Other computers can log in over SSH, with a key from ~/.ssh/authorized_keys only. Passwords are never accepted.") on:remoteLogin toggle:^(BOOL on) {
        // pd-sshd läuft nur mit dieser Datei (session/pd-sshd); ".off" merkt die Entscheidung
        NSString *script = on ? @"rm -f /etc/ssh/remote-login.off; : > /etc/ssh/remote-login; launchctl start org.puredarwin.sshd; true"
                              : @"rm -f /etc/ssh/remote-login; : > /etc/ssh/remote-login.off; launchctl stop org.puredarwin.sshd; true";

        remoteLogin = on;
        [self setNeedsDisplay:YES];
        [self admin:@[ @"/bin/sh", @"-c", script ] done:^(BOOL ok) { [self loadSharing]; }];
    }]];
    if (remoteLogin && address != nil)
        [rows addObject:[self valueRow:T(@"To log in, type") value:[NSString stringWithFormat:@"ssh %@@%@", user, address]]];
    return [self card:rows at:y];
}

#pragma mark Anmeldeobjekte

- (void)loadLoginItems
{
    id items = PDPref(@"org.clokeos.loginitems", @"Items");

    [loginItems release];
    loginItems = [([items isKindOfClass:[NSArray class]] ? items : @[]) copy];
}

- (void)setLoginItems:(NSArray *)items
{
    PDSetPref(@"org.clokeos.loginitems", @"Items", [items count] > 0 ? items : nil);
    [self loadLoginItems];
    [self setNeedsDisplay:YES];
}

static NSString *appName(NSString *path)
{
    NSBundle *b = [NSBundle bundleWithPath:path];

    return [b objectForInfoDictionaryKey:@"CFBundleDisplayName"] ?: [b objectForInfoDictionaryKey:@"CFBundleName"] ?: [[path lastPathComponent] stringByDeletingPathExtension];
}

- (NSMenu *)appMenu
{
    NSMenu *menu = [[[NSMenu alloc] initWithTitle:@"Apps"] autorelease];
    NSFileManager *fm = [NSFileManager defaultManager];

    for (NSString *dir in @[ @"/Applications", @"/Applications/Utilities", [NSHomeDirectory() stringByAppendingPathComponent:@"Applications"] ]) {
        BOOL first = YES;

        for (NSString *f in [[fm contentsOfDirectoryAtPath:dir error:NULL] sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)]) {
            NSString *path = [dir stringByAppendingPathComponent:f];

            if (![[f pathExtension] isEqualToString:@"app"] || [f hasPrefix:@"."] || [loginItems containsObject:path] || [menu numberOfItems] > 28)
                continue;
            if (first && [menu numberOfItems] > 0)
                [menu addItem:[NSMenuItem separatorItem]];
            first = NO;
            [self addTo:menu title:appName(path) on:NO action:^{ [self setLoginItems:[loginItems arrayByAddingObject:path]]; }];
        }
    }
    return menu;
}

- (CGFloat)drawLoginItemsAt:(CGFloat)y
{
    NSMutableArray *rows = [NSMutableArray array];

    y = [self title:T(@"Open at Login") at:y];
    for (NSString *path in loginItems) {
        BOOL there = access([path fileSystemRepresentation], F_OK) == 0;

        [rows addObject:[self itemRow:appName(path) sub:there ? [path stringByDeletingLastPathComponent] : T(@"no longer installed") icon:CLAppIcon(path) actions:@[
            action(T(@"Remove"), YES, ^{
                NSMutableArray *rest = [NSMutableArray arrayWithArray:loginItems];

                [rest removeObject:path];
                [self setLoginItems:rest];
            }),
        ]]];
    }
    if ([rows count] == 0)
        [rows addObject:[self textRow:T(@"These applications open by themselves when you log in. None is chosen yet.")]];
    [rows addObject:[self menuRow:T(@"Add an application") sub:nil title:T(@"Choose…") menu:^NSMenu *{ return [self appMenu]; }]];
    y = [self card:rows at:y];
    y = [self title:T(@"Extensions") at:y];
    return [self card:@[ [self pageRow:@"services" value:nil], [self pageRow:@"kexts" value:nil] ] at:y];
}

@end

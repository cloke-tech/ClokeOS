/*
 * SettingsView.m - the Settings window: home tiles, panes, breadcrumbs and search.
 *
 * Copyright (c) 2026 The PureDarwin Project
 *
 * SPDX-License-Identifier: MPL-2.0 OR BSD-2-Clause
 */

#import "CLAsk.h"
#import "SettingsKit.h"
#import "PDWiFiUI.h"
#import "CLField.h"
#import "AccountSheet.h"
#import "SoundPane.h"
#import "GraphicsPane.h"
#include "pdaccounts_client.h"
#include <pwd.h>
#include <Carbon/Carbon.h>

// boot-args split on whitespace, empty pieces dropped
static NSMutableArray *bootWords(NSString *line)
{
    NSMutableArray *words = [NSMutableArray array];

    for (NSString *w in [line componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]) {
        if ([w length] > 0)
            [words addObject:w];
    }
    return words;
}


// Kennung, Name, Zeichen, Kachelfarbe, übergeordnete Seite, Wörter für die Suche (Beschriftungen auf der Seite)
static NSArray *pages(void)
{
    static NSArray *all;
    BOOL battery;

    if (all != nil)
        return all;
    battery = PDBattery() != nil;
    all = [@[
        @[ @"wifi", @"Wi-Fi", @"wifi", @"blue", @"", @[ T(@"Known Networks"), T(@"Other Networks"), T(@"Forget"), T(@"Signal") ] ],
        @[ @"bluetooth", @"Bluetooth", @"bluetooth", @"blue", @"", @[ @"AirPods", T(@"Headphones"), T(@"Noise Control"), T(@"Spatial Audio") ] ],
        @[ @"device", @"", @"bluetooth", @"blue", @"bluetooth", @[] ],      // Seite eines Geräts, der Name kommt von dort
        @[ @"network", T(@"Network"), @"globe", @"blue", @"", @[ T(@"Ethernet"), T(@"IP address"), @"DNS" ] ],
        @[ @"power", battery ? T(@"Battery") : T(@"Energy"), battery ? @"battery-full" : @"zap", battery ? @"green" : @"orange", @"",
           @[ T(@"Low Power Mode"), T(@"When the lid is closed"), T(@"Power button"), T(@"Sleep"), T(@"Battery health") ] ],
        @[ @"general", T(@"General"), @"settings", @"gray", @"", @[] ],
        @[ @"accessibility", T(@"Accessibility"), @"accessibility", @"blue", @"", @[ T(@"Reduce transparency"), T(@"Reduce motion"), T(@"Pointer size") ] ],
        @[ @"appearance", T(@"Appearance"), @"contrast", @"graphite", @"", @[ T(@"Dark"), T(@"Light"), T(@"Accent color"), T(@"Icon style"), T(@"Liquid Glass"), T(@"Window shadows"), T(@"Rounded window corners") ] ],
        @[ @"menubar", T(@"Menu Bar"), @"panel-top", @"graphite", @"", @[ T(@"Battery percentage"), T(@"Show the date"), T(@"24-hour clock"), T(@"ISO 8601") ] ],
        @[ @"dock", T(@"Desktop & Dock"), @"dock", @"graphite", @"", @[ T(@"Magnification"), T(@"Size"), T(@"Automatically hide and show the Dock"), T(@"Show indicators for open applications"), T(@"Taskbar like on Windows") ] ],
        @[ @"displays", T(@"Displays"), @"monitor", @"blue", @"", @[ T(@"Resolution"), T(@"Refresh rate"), T(@"Brightness"), T(@"Color Calibration"), T(@"High Dynamic Range (HDR)") ] ],
        @[ @"graphics", T(@"Graphics"), @"microchip", @"green", @"", @[ @"NVIDIA", @"Intel", @"AMD", T(@"Drivers at startup"), T(@"Performance mode") ] ],
        @[ @"wallpaper", T(@"Wallpaper"), @"wallpaper", @"teal", @"", @[ T(@"Your Pictures") ] ],
        @[ @"sound", T(@"Sound"), @"volume-2", @"pink", @"", @[ T(@"Output device"), T(@"Output volume"), T(@"Mute"), T(@"Input device") ] ],
        @[ @"lock", T(@"Lock Screen"), @"lock", @"graphite", @"", @[ T(@"Require password after the display turns off"), T(@"Turn display off when inactive") ] ],
        @[ @"password", T(@"Fingerprint & Password"), @"fingerprint-pattern", @"red", @"", @[ T(@"Fingerprints"), T(@"Change Password…") ] ],
        @[ @"users", T(@"Users & Groups"), @"users", @"blue", @"", @[ T(@"Add User…"), T(@"Administrator"), T(@"Groups") ] ],
        @[ @"keyboard", T(@"Keyboard"), @"keyboard", @"gray", @"", @[ T(@"Key repeat rate"), T(@"Delay until repeat"), T(@"Add a keyboard"), T(@"Swap Option and Command"), T(@"Caps Lock key"), T(@"Shortcuts") ] ],
        @[ @"mouse", T(@"Mouse"), @"mouse", @"gray", @"", @[ T(@"Pointer speed"), T(@"Pointer acceleration"), T(@"Natural scrolling"), T(@"Scrolling speed"), T(@"Primary button") ] ],

        @[ @"about", T(@"About"), @"info", @"gray", @"general", @[ T(@"Processor"), T(@"Memory"), T(@"Kernel"), T(@"Computer name") ] ],
        @[ @"update", T(@"Software Update"), @"cloud-download", @"teal", @"general", @[ T(@"Check Now") ] ],
        @[ @"storage", T(@"Storage"), @"hard-drive", @"gray", @"general", @[ T(@"Applications"), T(@"Trash") ] ],
        @[ @"discs", T(@"CDs & DVDs"), @"disc", @"gray", @"general", @[ @"Blu-ray", @"HD DVD", T(@"Music CD"), T(@"Play films in full screen"), T(@"Eject") ] ],
        @[ @"language", T(@"Language & Region"), @"languages", @"indigo", @"general", @[ T(@"Language"), T(@"Region"), T(@"Login Window") ] ],
        @[ @"clock", T(@"Date & Time"), @"clock", @"blue", @"general", @[ T(@"Set date and time automatically"), T(@"Time zone"), T(@"24-hour clock") ] ],
        @[ @"login", T(@"Login Items & Extensions"), @"list-checks", @"indigo", @"general", @[ T(@"Open at Login") ] ],
        @[ @"services", T(@"Background Services"), @"server", @"indigo", @"login", @[ @"launchd" ] ],
        @[ @"kexts", T(@"Kernel Extensions"), @"puzzle", @"brown", @"login", @[ @"Kext" ] ],
        @[ @"sharing", T(@"Sharing"), @"share", @"green", @"general", @[ T(@"Remote Login"), @"SSH", T(@"Computer name") ] ],
        @[ @"boot", T(@"Startup Disk"), @"power", @"orange", @"general", @[ T(@"Boot arguments"), T(@"Restart in Recovery") ] ],
        @[ @"session", T(@"Desktop Session"), @"app-window", @"purple", @"general", @[ T(@"Compositor"), T(@"Render with"), T(@"Restart Session") ] ],
    ] retain];
    return all;
}

// die Gruppen der Seitenleiste
static NSArray *sidebar(void)
{
    return @[ @[ @"wifi", @"bluetooth", @"network", @"power" ],
              @[ @"general", @"accessibility", @"appearance", @"menubar", @"dock", @"displays", @"graphics", @"wallpaper" ],
              @[ @"sound" ],
              @[ @"lock", @"password", @"users" ],
              @[ @"keyboard", @"mouse" ] ];
}

static NSArray *paneInfo(NSString *pane)
{
    for (NSArray *p in pages())
        if ([p[0] isEqualToString:pane])
            return p;
    return nil;
}

#if __has_include(<notify.h>)
#include <notify.h>
#else
#define NOTIFY_STATUS_OK 0
uint32_t notify_post(const char *name);
uint32_t notify_register_check(const char *name, int *out_token);
uint32_t notify_set_state(int token, uint64_t state64);
uint32_t notify_cancel(int token);
#endif

@implementation SettingsView

- (instancetype)initWithFrame:(NSRect)frame
{
    if ((self = [super initWithFrame:frame]) == nil)
        return nil;
    _history = [[NSMutableArray alloc] init];
    _forward = [[NSMutableArray alloc] init];
    _search = [[NSMutableString alloc] init];
    _hits = [[NSMutableArray alloc] init];
    _sideHits = [[NSMutableArray alloc] init];
    [self setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(screenChanged:)
                                                 name:NSApplicationDidChangeScreenParametersNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(wifiChanged:)
                                                 name:PDWiFiChangedNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(soundChanged:)
                                                 name:PDSoundChangedNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(graphicsChanged:)
                                                 name:CKGraphicsChangedNotification object:nil];
    [self loadAccounts];    // oben in der Seitenleiste steht, wer angemeldet ist
    [self makeSearch];
    return self;
}

- (void)dealloc
{
    [_pane release];
    [_history release];
    [_forward release];
    [_search release];
    [_searchField release];
    [_hits release];
    [_sideHits release];
    [_drag release];
    [_message release];
    [_daemons release];
    [_kexts release];
    [_bootArgs release];
    [_savedBootArgs release];
    [_displayModes release];
    [_accounts release];
    [_groups release];
    [self lock];
    [_wifiScan invalidate];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [super dealloc];
}

- (BOOL)isFlipped
{
    return YES;
}

- (BOOL)acceptsFirstResponder
{
    return YES;
}

- (BOOL)acceptsFirstMouse:(NSEvent *)event
{
    return YES;
}

// the session pane's render devices, @[ value, name ] pairs
static NSArray *renderChoices;

// panes that read the system load it when they open, so the window stays quick
- (void)loadPane:(NSString *)pane
{
    NSDate *started = [NSDate date];

    [self setMessage:nil];
    if ([pane isEqualToString:@"services"]) {
        [_daemons release];
        _daemons = [PDLaunchDaemons() retain];
    } else if ([pane isEqualToString:@"kexts"]) {
        [_kexts release];
        _kexts = [PDKernelExtensions() retain];
    } else if ([pane isEqualToString:@"boot"]) {
        // ClokeOS: gezeigt wird, was der nächste Start benutzt; die Seite „Grafik“ kann das schon geändert haben
        [_bootArgs release];
        _bootArgs = [bootWords(PDNextBootArgs() ?: PDBootArgs()) retain];
        [_savedBootArgs release];
        _savedBootArgs = [_bootArgs copy];
    } else if ([pane isEqualToString:@"session"]) {
        [renderChoices release];
        renderChoices = [PDRenderChoices() retain];
    } else if ([pane isEqualToString:@"users"] || [pane isEqualToString:@"password"]) {
        [self loadAccounts];
        if ([pane isEqualToString:@"password"])
            [self loadFingers];
    } else if ([pane isEqualToString:@"power"] || [pane isEqualToString:@"lock"]) {
        [self loadPower];
    } else if ([pane isEqualToString:@"bluetooth"] || [pane isEqualToString:@"device"]) {
        [self loadBluetooth];
    } else if ([pane isEqualToString:@"wallpaper"]) {
        [self loadWallpapers];
    } else if ([pane isEqualToString:@"storage"]) {
        [self loadStorage];
    } else if ([pane isEqualToString:@"discs"]) {
        [self loadDiscs];
    } else if ([pane isEqualToString:@"clock"]) {
        [self loadClock];
    } else if ([pane isEqualToString:@"sharing"] || [pane isEqualToString:@"about"]) {
        [self loadSharing];
    } else if ([pane isEqualToString:@"login"]) {
        [self loadLoginItems];
    } else if ([pane isEqualToString:@"displays"]) {
        [_displayModes release];
        _displayModes = (NSArray *)CGDisplayCopyAllDisplayModes(CGMainDisplayID(), NULL);
        [self loadColor];
    }
    [self bluetoothWatch:nil];
    [[CKGraphics shared] watch:[pane isEqualToString:@"graphics"]];
    if ([pane isEqualToString:@"graphics"])
        [[CKGraphics shared] refresh];
    // the network pane keeps its list of networks fresh while it is open
    [_wifiScan invalidate];
    _wifiScan = nil;
    if ([pane isEqualToString:@"wifi"]) {
        [[PDWiFi shared] refresh];
        [[PDWiFi shared] scan];
        _wifiScan = [NSTimer scheduledTimerWithTimeInterval:20 target:self selector:@selector(wifiRescan:) userInfo:nil repeats:YES];
    }
    if (getenv("PD_SETTINGS_TRACE") != NULL)
        NSLog(@"Settings: load %@ %.1f ms", pane, -[started timeIntervalSinceNow] * 1000);
}

- (void)wifiRescan:(NSTimer *)t
{
    if ([[PDWiFi shared] powered])
        [[PDWiFi shared] scan];
}

- (void)wifiChanged:(NSNotification *)note
{
    if ([_pane isEqualToString:@"wifi"])
        [self setNeedsDisplay:YES];
}

// a change from another process arrives without an event, so the pane draws now
- (void)soundChanged:(NSNotification *)note
{
    if ([_pane isEqualToString:@"sound"])
        [self display];
}

// auch hier kommt die Antwort des Werkzeugs ohne Ereignis, setNeedsDisplay allein bliebe bis zur nächsten Mausbewegung liegen
- (void)graphicsChanged:(NSNotification *)note
{
    if ([_pane isEqualToString:@"graphics"])
        [self display];
}

// the switch lands later, when the compositor has resized the screen
- (void)screenChanged:(NSNotification *)note
{
    if ([_pane isEqualToString:@"displays"])
        [self loadPane:_pane];
    [self setNeedsDisplay:YES];
}

- (NSArray *)pageInfo:(NSString *)pane
{
    return paneInfo(pane);
}

- (void)openPane:(NSString *)pane
{
    [_pane release];
    _pane = [pane copy];
    _scroll = 0;
    [self loadPane:pane];
    [self setNeedsDisplay:YES];
}

// Kennungen, die andere Programme und ältere Aufrufe benutzen, gelten weiter
- (void)showPane:(NSString *)pane
{
    NSString *new = @{ @"input": @"mouse", @"battery": @"power" }[pane];

    pane = new ?: pane;
    if (paneInfo(pane) == nil)
        pane = @"general";
    if ([pane isEqualToString:_pane])
        return;
    if (_shown)     // die erste Seite nach dem Start ist kein Schritt zurück
        [_history addObject:_pane];
    _shown = YES;
    [_forward removeAllObjects];
    [self openPane:pane];
}

- (IBAction)goBack:(id)sender
{
    NSString *pane = [[[_history lastObject] retain] autorelease];

    if (pane == nil)
        return;
    [_history removeLastObject];
    [_forward addObject:_pane];
    [self openPane:pane];
}

- (IBAction)goForward:(id)sender
{
    NSString *pane = [[[_forward lastObject] retain] autorelease];

    if (pane == nil)
        return;
    [_forward removeLastObject];
    [_history addObject:_pane];
    [self openPane:pane];
}

- (IBAction)goHome:(id)sender
{
    [self clearSearch];
    [[self window] makeFirstResponder:self];
    [self showPane:@"general"];
}

- (IBAction)find:(id)sender
{
    [_searchField focus];
    [self setNeedsDisplay:YES];
}

- (BOOL)validateMenuItem:(NSMenuItem *)item
{
    if ([item action] == @selector(goBack:))
        return [_history count] > 0;
    if ([item action] == @selector(goForward:))
        return [_forward count] > 0;
    return YES;
}

// what pdaccountsd tells everyone about each account, and the dslocal groups, which anyone may read
- (void)loadAccounts
{
    pdac_item ask[] = { { "op", "list", 0 } };
    pdac_message reply;
    NSMutableArray *accounts = [NSMutableArray array], *groups = [NSMutableArray array];
    NSString *dir = @"/var/db/dslocal/nodes/Default/groups";

    if (pdac_request(ask, 1, &reply) == 0) {
        for (int i = 0; i < reply.count; i++) {
            NSArray *f;

            if (strcmp(reply.keys[i], "user") != 0)
                continue;
            f = [[NSString stringWithUTF8String:reply.values[i]] componentsSeparatedByString:[NSString stringWithFormat:@"%c", PDAC_FIELD_SEP]];
            if ([f count] < 5)
                continue;
            [accounts addObject:@{ @"name": f[0], @"uid": @([f[1] intValue]), @"real": f[2], @"picture": f[3], @"admin": @([f[4] intValue] != 0) }];
        }
        pdac_free(&reply);
    }
    for (NSString *file in [[[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:NULL] sortedArrayUsingSelector:@selector(compare:)]) {
        NSDictionary *g = [file hasSuffix:@".plist"] ? [NSDictionary dictionaryWithContentsOfFile:[dir stringByAppendingPathComponent:file]] : nil;

        if (g != nil && [g[@"name"] count] > 0)
            [groups addObject:@{ @"name": g[@"name"][0], @"gid": [g[@"gid"] firstObject] ?: @"", @"users": g[@"users"] ?: @[] }];
    }
    [_accounts release];
    _accounts = [accounts retain];
    [_groups release];
    _groups = [groups retain];
}

- (void)lock
{
    // the administrator's password is only kept while unlocked, and wiped when locked again
    if ([_authPassword isKindOfClass:[NSMutableString class]])
        [(NSMutableString *)_authPassword setString:@""];
    [_authPassword release];
    _authPassword = nil;
    [_authUser release];
    _authUser = nil;
}

- (BOOL)unlocked
{
    return getuid() == 0 || _authUser != nil;
}

- (NSDictionary *)me
{
    for (NSDictionary *a in _accounts) {
        if ([a[@"uid"] intValue] == (int)getuid())
            return a;
    }
    return nil;
}

// a request to pdaccountsd with the unlocking administrator added, nil when it worked
- (NSString *)ask:(NSDictionary *)values
{
    NSMutableDictionary *all = [NSMutableDictionary dictionaryWithDictionary:values];
    pdac_item items[PDAC_MAX_ITEMS];
    char message[512];
    int n = 0;

    if (_authUser != nil && _authPassword != nil) {
        all[@"auth_user"] = _authUser;
        all[@"auth_password"] = _authPassword;
    }
    for (NSString *k in all) {
        id v = all[k];

        if ([v isKindOfClass:[NSData class]])
            items[n++] = (pdac_item){ [k UTF8String], [v bytes], [v length] };
        else
            items[n++] = (pdac_item){ [k UTF8String], [v UTF8String], 0 };
    }
    if (pdac_call(items, n, message, sizeof(message)) == 0)
        return nil;
    return NSLocalizedString([NSString stringWithUTF8String:message], @"");
}

- (void)accountsChanged
{
    [self loadAccounts];
    [self setNeedsDisplay:YES];
}

- (void)unlock
{
    NSDictionary *me = [self me];

    [AccountSheet symbol:@"lock" tile:@"graphite"];
    [AccountSheet showTitle:NSLocalizedString(@"Settings wants to make changes.", @"")
                    message:NSLocalizedString(@"Enter an administrator's name and password to allow this.", @"")
                     fields:@[ @[ NSLocalizedString(@"User Name:", @""), @NO, [me[@"admin"] boolValue] ? me[@"name"] : @"" ],
                               @[ NSLocalizedString(@"Password:", @""), @YES ] ]
                      check:nil choices:nil pictures:nil selected:nil
                     button:NSLocalizedString(@"Unlock", @"") destructive:NO accent:accent()
                     submit:^NSString *(NSArray *v, BOOL checked, NSInteger choice, NSString *picture) {
        pdac_item items[] = { { "op", "check", 0 }, { "auth_user", [v[0] UTF8String], 0 }, { "auth_password", [v[1] UTF8String], 0 } };
        char message[512];

        if (pdac_call(items, 3, message, sizeof(message)) != 0)
            return NSLocalizedString([NSString stringWithUTF8String:message], @"");
        dispatch_sync(dispatch_get_main_queue(), ^{
            [self lock];
            _authUser = [v[0] copy];
            _authPassword = [v[1] mutableCopy];
        });
        return nil;
    } done:^{
        [self setNeedsDisplay:YES];
    }];
}

- (void)changePassword:(NSDictionary *)a
{
    BOOL own = [a[@"name"] isEqualToString:[self me][@"name"]] && getuid() != 0;
    NSMutableArray *fields = [NSMutableArray array];
    NSString *name = a[@"name"];

    if (own)
        [fields addObject:@[ NSLocalizedString(@"Old password:", @""), @YES ]];
    [fields addObject:@[ NSLocalizedString(@"New password:", @""), @YES ]];
    [fields addObject:@[ NSLocalizedString(@"Verify:", @""), @YES ]];
    [AccountSheet symbol:@"lock" tile:@"graphite"];
    [AccountSheet showTitle:own ? NSLocalizedString(@"Change your password.", @"") : [NSString stringWithFormat:NSLocalizedString(@"Reset the password for “%@”.", @""), a[@"real"]]
                    message:own ? NSLocalizedString(@"You need your old password to set a new one.", @"")
                                : NSLocalizedString(@"Files the user locked with the old password stay locked.", @"")
                     fields:fields check:nil choices:nil pictures:nil selected:nil
                     button:NSLocalizedString(@"Change Password", @"") destructive:NO accent:accent()
                     submit:^NSString *(NSArray *v, BOOL checked, NSInteger choice, NSString *picture) {
        NSUInteger n = [v count];

        if (![v[n - 1] isEqualToString:v[n - 2]])
            return NSLocalizedString(@"The new passwords don't match.", @"");
        if (own) {
            NSString *error = [self ask:@{ @"op": @"passwd", @"user": name, @"old": v[0], @"new": v[1] }];

            // the unlock this person gave stays good with the new password
            if (error == nil && [_authUser isEqualToString:name]) {
                dispatch_sync(dispatch_get_main_queue(), ^{
                    [_authPassword release];
                    _authPassword = [v[1] mutableCopy];
                });
            }
            return error;
        }
        return [self ask:@{ @"op": @"passwd", @"user": name, @"new": v[0] }];
    } done:nil];
}

// the system's pictures, then pictures of the person's own from Pictures and the Desktop
- (NSArray *)pictureChoices
{
    NSMutableArray *all = [NSMutableArray array];
    NSString *system = @"/Library/User Pictures/ClokeOS";
    NSArray *kinds = @[ @"png", @"jpg", @"jpeg", @"tif", @"tiff" ];

    for (NSString *f in [[[NSFileManager defaultManager] contentsOfDirectoryAtPath:system error:NULL] sortedArrayUsingSelector:@selector(compare:)]) {
        if ([kinds containsObject:[[f pathExtension] lowercaseString]])
            [all addObject:[system stringByAppendingPathComponent:f]];
    }
    for (NSString *d in @[ @"Pictures", @"Desktop" ]) {
        NSString *dir = [NSHomeDirectory() stringByAppendingPathComponent:d];

        for (NSString *f in [[[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:NULL] sortedArrayUsingSelector:@selector(compare:)]) {
            if ([kinds containsObject:[[f pathExtension] lowercaseString]] && [all count] < 24)
                [all addObject:[dir stringByAppendingPathComponent:f]];
        }
    }
    return all;
}

- (void)changePicture:(NSDictionary *)a
{
    NSString *name = a[@"name"];

    [AccountSheet showTitle:[NSString stringWithFormat:NSLocalizedString(@"Choose a picture for “%@”.", @""), a[@"real"]]
                    message:NSLocalizedString(@"It shows on the login screen. Pictures in your Pictures and Desktop folders are listed after the system's own.", @"")
                     fields:@[] check:nil choices:nil pictures:[self pictureChoices] selected:a[@"picture"]
                     button:NSLocalizedString(@"Choose", @"") destructive:NO accent:accent()
                     submit:^NSString *(NSArray *v, BOOL checked, NSInteger choice, NSString *picture) {
        NSData *bytes;

        if (picture == nil)
            return NSLocalizedString(@"Click a picture first.", @"");
        if ([picture hasPrefix:@"/Library/User Pictures/"])
            return [self ask:@{ @"op": @"picture", @"user": name, @"picture": picture }];
        // a file of the person's own is read here, with their rights, and sent as bytes
        if ((bytes = [NSData dataWithContentsOfFile:picture]) == nil || [bytes length] > PDAC_MAX_BYTES / 2)
            return NSLocalizedString(@"That picture can't be read.", @"");
        return [self ask:@{ @"op": @"picture", @"user": name, @"data": bytes }];
    } done:^{
        [self accountsChanged];
    }];
}

- (void)deleteUser:(NSDictionary *)a
{
    NSString *name = a[@"name"];

    [AccountSheet showTitle:[NSString stringWithFormat:NSLocalizedString(@"Delete the account “%@”?", @""), a[@"real"]]
                    message:NSLocalizedString(@"The user can no longer log in. Their home folder can stay in /Users for later.", @"")
                     fields:@[] check:nil
                    choices:@[ NSLocalizedString(@"Keep the home folder", @""), NSLocalizedString(@"Delete the home folder", @"") ]
                   pictures:nil selected:nil
                     button:NSLocalizedString(@"Delete User", @"") destructive:YES accent:accent()
                     submit:^NSString *(NSArray *v, BOOL checked, NSInteger choice, NSString *picture) {
        return [self ask:@{ @"op": @"delete", @"user": name, @"removehome": choice == 1 ? @"1" : @"0" }];
    } done:^{
        [self accountsChanged];
    }];
}

// a short name from the full one: lowercase letters and digits, as macOS suggests
static NSString *shortName(NSString *real)
{
    NSMutableString *s = [NSMutableString string];
    NSMutableString *plain = [[[real lowercaseString] mutableCopy] autorelease];

    // decomposed, an accented letter is its base letter and a mark the loop below drops
    CFStringNormalize((CFMutableStringRef)plain, kCFStringNormalizationFormD);

    for (NSUInteger i = 0; i < [plain length]; i++) {
        unichar c = [plain characterAtIndex:i];

        if ((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9'))
            [s appendFormat:@"%C", c];
    }
    return s;
}

- (void)addUser
{
    [AccountSheet showTitle:NSLocalizedString(@"Add a new user.", @"")
                    message:NSLocalizedString(@"The account name is the name of the home folder. It is made from the full name when left empty.", @"")
                     fields:@[ @[ NSLocalizedString(@"Full name:", @""), @NO ], @[ NSLocalizedString(@"Account name:", @""), @NO ],
                               @[ NSLocalizedString(@"Password:", @""), @YES ], @[ NSLocalizedString(@"Verify:", @""), @YES ] ]
                      check:NSLocalizedString(@"Allow this user to administer this computer", @"") choices:nil pictures:nil selected:nil
                     button:NSLocalizedString(@"Create User", @"") destructive:NO accent:accent()
                     submit:^NSString *(NSArray *v, BOOL checked, NSInteger choice, NSString *picture) {
        NSString *real = [v[0] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        NSString *name = [v[1] length] ? v[1] : shortName(real);

        if ([real length] == 0 && [name length] == 0)
            return NSLocalizedString(@"Enter a full name.", @"");
        if (![v[2] isEqualToString:v[3]])
            return NSLocalizedString(@"The passwords don't match.", @"");
        return [self ask:@{ @"op": @"add", @"user": name, @"realname": [real length] ? real : name, @"password": v[2], @"admin": checked ? @"1" : @"0" }];
    } done:^{
        [self accountsChanged];
    }];
}

- (void)setAdmin:(NSDictionary *)a on:(BOOL)on
{
    NSString *error = [self ask:@{ @"op": @"admin", @"user": a[@"name"], @"on": on ? @"1" : @"0" }];

    [self setMessage:error];
    [self accountsChanged];
}

- (NSImage *)avatar:(NSString *)path
{
    static NSMutableDictionary *cache;
    NSDictionary *info = [path length] ? [[NSFileManager defaultManager] attributesOfItemAtPath:path error:NULL] : nil;
    // a replaced picture keeps its path, so the cache goes by when it was written too
    NSString *key = [NSString stringWithFormat:@"%@|%@", path, info[NSFileModificationDate]];
    NSImage *img;

    if (info == nil)
        return nil;
    if (cache == nil)
        cache = [[NSMutableDictionary alloc] init];
    if ((img = cache[key]) == nil && (img = [[[NSImage alloc] initWithContentsOfFile:path] autorelease]) != nil)
        cache[key] = img;
    return img;
}

- (void)drawAvatar:(NSDictionary *)a in:(NSRect)r
{
    NSImage *img = [self avatar:a[@"picture"]];
    NSMutableString *initials = [NSMutableString string];
    NSDictionary *t = attrs(@"Inter-SemiBold", NSHeight(r) * 0.4, [NSColor whiteColor]);
    NSSize s;

    if (img != nil) {
        drawPicture(img, r, NSHeight(r) / 2, trough());
        return;
    }
    for (NSString *w in [a[@"real"] componentsSeparatedByString:@" "]) {
        if ([w length] && [initials length] < 2)
            [initials appendString:[[w substringToIndex:1] uppercaseString]];
    }
    [accent() setFill];
    [[NSBezierPath bezierPathWithOvalInRect:r] fill];
    s = [initials sizeWithAttributes:t];
    [initials drawAtPoint:NSMakePoint(NSMidX(r) - s.width / 2, NSMidY(r) - s.height / 2) withAttributes:t];
}

// one account: picture, name, role, and what can be done to it laid out from the right
- (NSDictionary *)userRow:(NSDictionary *)a actions:(NSArray *)actions
{
    return [self row:54 draw:^(NSRect r) {
        CGFloat right = NSMaxX(r) - 12, x = NSMinX(r) + 12 + 36 + 12;
        NSString *role = [a[@"admin"] boolValue] ? NSLocalizedString(@"Administrator", @"") : NSLocalizedString(@"Standard", @"");

        [self drawAvatar:a in:NSMakeRect(NSMinX(r) + 12, NSMidY(r) - 18, 36, 36)];
        for (NSArray *act in [actions reverseObjectEnumerator])
            right = [self control:act[0] button:[act[1] boolValue] right:right mid:NSMidY(r) action:act[2]];
        [self drawLabel:a[@"real"] sub:[NSString stringWithFormat:@"%@ · %@", a[@"name"], role] in:NSMakeRect(x, NSMinY(r), right - x, NSHeight(r)) code:NO];
    }];
}

- (CGFloat)drawUsersAt:(CGFloat)y
{
    NSDictionary *me = [self me];
    BOOL root = getuid() == 0, open = [self unlocked];
    NSMutableArray *others = [NSMutableArray array];

    if (!root) {
        y = [self card:@[
            [self buttonRow:open ? NSLocalizedString(@"Lock", @"") : NSLocalizedString(@"Unlock…", @"")
                       note:open ? [NSString stringWithFormat:NSLocalizedString(@"Unlocked by %@.", @""), _authUser]
                                 : NSLocalizedString(@"Unlock to add, delete or change other users.", @"")
                     action:^{
                if ([self unlocked]) {
                    [self lock];
                    [self setNeedsDisplay:YES];
                } else {
                    [self unlock];
                }
            }],
        ] at:y];
    }
    y = [self noticeAt:y];
    if (me != nil) {
        y = [self title:NSLocalizedString(@"Current User", @"") at:y];
        y = [self card:@[ [self userRow:me actions:@[
            action(NSLocalizedString(@"Picture…", @""), NO, ^{ [self changePicture:me]; }),
            action(NSLocalizedString(@"Change Password…", @""), YES, ^{ [self changePassword:me]; }),
        ]] ] at:y];
    }
    for (NSDictionary *a in _accounts) {
        NSArray *acts = @[];

        if (a == me)
            continue;
        if (open) {
            acts = @[
                action([a[@"admin"] boolValue] ? NSLocalizedString(@"Make Standard", @"") : NSLocalizedString(@"Make Admin", @""), NO, ^{ [self setAdmin:a on:![a[@"admin"] boolValue]]; }),
                action(NSLocalizedString(@"Picture…", @""), NO, ^{ [self changePicture:a]; }),
                action(NSLocalizedString(@"Reset Password…", @""), NO, ^{ [self changePassword:a]; }),
                action(NSLocalizedString(@"Delete…", @""), YES, ^{ [self deleteUser:a]; }),
            ];
        }
        [others addObject:[self userRow:a actions:acts]];
    }
    if ([others count] == 0)
        [others addObject:[self valueRow:NSLocalizedString(@"No other users", @"") value:@""]];
    if (open) {
        [others addObject:[self row:ROW_MIN draw:^(NSRect r) {
            NSString *t = NSLocalizedString(@"Add User…", @"");
            [self control:t button:NO right:NSMinX(r) + INSET + [t sizeWithAttributes:attrs(@"Inter-Medium", 12.5, accent())].width
                          mid:NSMidY(r) action:^{ [self addUser]; }];
        }]];
    }
    y = [self title:me != nil ? NSLocalizedString(@"Other Users", @"") : NSLocalizedString(@"Users", @"") at:y];
    y = [self card:others at:y];

    NSMutableArray *groups = [NSMutableArray array];
    for (NSDictionary *g in _groups) {
        NSString *members = [g[@"users"] count] ? [g[@"users"] componentsJoinedByString:@", "] : NSLocalizedString(@"no members", @"");
        [groups addObject:[self valueRow:[NSString stringWithFormat:@"%@ (%@)", g[@"name"], g[@"gid"]] value:members]];
    }
    if ([groups count]) {
        y = [self title:NSLocalizedString(@"Groups", @"") at:y];
        y = [self card:groups at:y];
        y = [self lead:NSLocalizedString(@"Administrators are the members of admin. Other groups are kept with dsuser group.", @"") at:y];
    }
    return y;
}

- (CGFloat)drawBootAt:(CGFloat)y
{
    NSArray *choices = @[ @"-v", @"debug=0x8", @"pdhaltlog=1", @"pdtrace=1", @"keepsyms=1", @"serial=3", @"-s" ];
    NSMutableArray *chips = [NSMutableArray arrayWithArray:choices];
    NSString *line = [_bootArgs componentsJoinedByString:@" "];
    BOOL changed = ![_bootArgs isEqualToArray:_savedBootArgs], running = [_savedBootArgs isEqualToArray:bootWords(PDBootArgs())];

    // arguments already in use show as chips too, so they can be turned off
    for (NSString *a in _bootArgs) {
        if (![chips containsObject:a])
            [chips addObject:a];
    }
    y = [self card:@[
        [self valueRow:T(@"Startup disk") value:PDStartupDisk()],
        [self valueRow:T(@"Firmware") value:T(@"UEFI, legacy BIOS supported")],
        [self valueRow:T(@"Kernel collection") value:@"BootKernelExtensions.kc"],
    ] at:y];
    // in der Recovery lässt sich das System neu installieren, ohne dass Dateien verloren gehen
    if (access("/System/Library/CoreServices/Installer.app", F_OK) == 0)
        y = [self card:@[ [self buttonRow:T(@"Restart…") note:T(@"Restart in Recovery to repair or reinstall ClokeOS.") action:^{
            ckEndSession("recovery", YES);
        }] ] at:y];
    y = [self title:NSLocalizedString(@"Boot arguments", @"") at:y];
    y = [self lead:NSLocalizedString(@"Arguments passed to xnu at the next start, kept in boot-args.txt on the EFI partition.", @"") at:y];

    // erst verteilen, dann zeichnen: so ist die Karte immer so hoch, wie die Optionen Zeilen brauchen
    NSDictionary *mono = attrs(@"SourceCodePro-Regular", 11.5, ink());
    CGFloat right = NSWidth([self bounds]) - SIDE_W - 2 * PAD - 12, x = 12, cy = 10;
    NSMutableArray *places = [NSMutableArray array];

    for (NSString *chip in chips) {
        CGFloat w = [chip sizeWithAttributes:mono].width + 18;

        if (x > 12 && x + w > right)
            x = 12, cy += 28;
        [places addObject:[NSValue valueWithRect:NSMakeRect(x, cy, w, 22)]];
        x += w + 6;
    }
    y = [self card:@[
        [self row:0 draw:^(NSRect r) {}],
        [self row:cy + 34 draw:^(NSRect r) {
            NSDictionary *monoOn = attrs(@"SourceCodePro-Regular", 11.5, [NSColor whiteColor]);

            for (NSUInteger i = 0; i < [chips count]; i++) {
                NSString *chip = chips[i];
                BOOL on = [_bootArgs containsObject:chip];
                NSSize s = [chip sizeWithAttributes:mono];
                NSRect c = NSOffsetRect([places[i] rectValue], NSMinX(r), NSMinY(r));

                if (!on) {
                    [rgba(80, 50, 30, 0.1) setFill];
                    [[NSBezierPath bezierPathWithRoundedRect:c xRadius:11 yRadius:11] fill];
                }
                [(on ? accent() : content()) setFill];
                [[NSBezierPath bezierPathWithRoundedRect:(on ? c : NSInsetRect(c, 1, 1)) xRadius:11 yRadius:11] fill];
                [chip drawAtPoint:NSMakePoint(NSMinX(c) + 9, NSMinY(c) + floor((22 - s.height) / 2)) withAttributes:on ? monoOn : mono];
                [self hit:c block:^(NSPoint p, BOOL dragging) {
                    if (dragging)
                        return;
                    if ([_bootArgs containsObject:chip])
                        [_bootArgs removeObject:chip];
                    else
                        [_bootArgs addObject:chip];
                    [self setMessage:nil];
                    [self setNeedsDisplay:YES];
                }];
            }
        }],
        [self row:40 draw:^(NSRect r) {
            NSRect box = NSMakeRect(NSMinX(r) + 12, NSMinY(r) + 4, NSWidth(r) - 24, 28);
            NSDictionary *mono = attrs(@"SourceCodePro-Regular", 11.5, fixed(0xd8, 0xd8, 0xd8));
            NSDictionary *monoBold = attrs(@"SourceCodePro-Bold", 11.5, fixed(0xd8, 0xd8, 0xd8));

            [fixed(0x1f, 0x20, 0x23) setFill];
            [[NSBezierPath bezierPathWithRoundedRect:box xRadius:6 yRadius:6] fill];
            [@"boot-args" drawAtPoint:NSMakePoint(NSMinX(box) + 9, NSMinY(box) + 7) withAttributes:monoBold];
            [fitted([NSString stringWithFormat:@"= %@", [line length] > 0 ? line : NSLocalizedString(@"(none)", @"")], mono, NSWidth(box) - 100)
                drawAtPoint:NSMakePoint(NSMinX(box) + 9 + [@"boot-args " sizeWithAttributes:monoBold].width, NSMinY(box) + 7) withAttributes:mono];
        }],
        [self buttonRow:NSLocalizedString(@"Save", @"") note:_message ?: (changed ? NSLocalizedString(@"Not saved yet.", @"") : running ? NSLocalizedString(@"Matches the running system.", @"") : NSLocalizedString(@"Saved, used at the next start.", @"")) primary:YES action:^{
            NSString *error = PDWriteBootArgs([_bootArgs componentsJoinedByString:@" "]);

            if (error == nil) {
                [_savedBootArgs release];
                _savedBootArgs = [_bootArgs copy];
            }
            [self setMessage:error ?: NSLocalizedString(@"Saved, used at the next start.", @"")];
            [self setNeedsDisplay:YES];
        }],
    ] at:y];
    return y;
}

- (CGFloat)drawServicesAt:(CGFloat)y
{
    NSMutableArray *rows = [NSMutableArray array];

    y = [self lead:NSLocalizedString(@"Daemons launchd starts at boot. Changes apply after a restart.", @"") at:y];
    for (NSDictionary *d in _daemons) {
        BOOL on = ![d[@"disabled"] boolValue];
        NSColor *dot = [d[@"running"] boolValue] ? good() : trough();

        [rows addObject:[self switchRow:d[@"what"] sub:d[@"label"] code:YES dot:dot on:on enabled:![d[@"locked"] boolValue] toggle:^(BOOL now) {
            PDSetDaemonDisabled(d[@"path"], !now);
            [self loadPane:@"services"];
            [self setNeedsDisplay:YES];
        }]];
    }
    if ([rows count] == 0)
        [rows addObject:[self valueRow:NSLocalizedString(@"No launch daemons found", @"") value:@""]];
    return [self card:rows at:y];
}

- (CGFloat)drawKextsAt:(CGFloat)y
{
    NSMutableArray *rows = [NSMutableArray array];
    DrawBlock (^grid)(NSArray *, BOOL) = ^DrawBlock(NSArray *cols, BOOL head) {
        return [[^(NSRect r) {
            CGFloat w = NSWidth(r) - 24, x = NSMinX(r) + 12;
            NSDictionary *a = head ? attrs(@"Inter-SemiBold", 11, faint()) : attrs(@"Inter-Regular", 12, soft());
            NSDictionary *code = attrs(@"SourceCodePro-Regular", 11.5, ink());
            CGFloat colX[3] = { x, x + w * 0.5, x + w * 0.75 };

            for (int i = 0; i < 3; i++) {
                NSDictionary *use = (!head && i == 0) ? code : a;
                CGFloat cx = colX[i];

                if (!head && i == 2) {
                    [([cols[2] isEqualToString:T(@"in use")] ? good() : trough()) setFill];
                    [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(cx, NSMidY(r) - 4, 8, 8)] fill];
                    cx += 14;
                }
                [fitted(cols[i], use, w * (i == 0 ? 0.48 : 0.24)) drawAtPoint:NSMakePoint(cx, NSMidY(r) - 8) withAttributes:use];
            }
        } copy] autorelease];
    };

    y = [self lead:NSLocalizedString(@"Extensions on this system, and whether a driver of theirs is running.", @"") at:y];
    [rows addObject:[self row:30 draw:grid(@[ NSLocalizedString(@"Name", @""), NSLocalizedString(@"Family", @""), NSLocalizedString(@"State", @"") ], YES)]];
    for (NSDictionary *k in _kexts)
        [rows addObject:[self row:30 draw:grid(@[ k[@"name"], k[@"family"], k[@"state"] ], NO)]];
    return [self card:rows at:y];
}

- (NSString *)processState:(NSArray *)names
{
    NSSet *running = PDRunningProcesses();

    for (NSString *n in names) {
        if ([running containsObject:n])
            return T(@"running");
    }
    return NSLocalizedString(@"not running", @"");
}

- (CGFloat)drawSessionAt:(CGFloat)y
{
    y = [self card:@[
        [self valueRow:T(@"Display server") value:@"Wayland"],
        [self valueRow:NSLocalizedString(@"Compositor", @"") value:[NSString stringWithFormat:NSLocalizedString(@"neuswc with pdwm, %@", @""), [self processState:@[ @"neuswc", @"pdwm", @"swc-launch" ]]]],
        [self valueRow:NSLocalizedString(@"Window server", @"") value:NSLocalizedString(@"AppKit over WindowServer", @"")],
        [self valueRow:NSLocalizedString(@"Menu bar", @"") value:[NSString stringWithFormat:NSLocalizedString(@"MenuBar, %@", @""), [self processState:@[ @"MenuBar" ]]]],
        [self valueRow:NSLocalizedString(@"Dock", @"") value:[NSString stringWithFormat:NSLocalizedString(@"Dock, %@", @""), [self processState:@[ @"Dock" ]]]],
    ] at:y];
    return [self drawRenderDeviceAt:y];
}

// which GPU the compositor renders with, written for argon-session to read at the next start
- (CGFloat)drawRenderDeviceAt:(CGFloat)y
{
    NSString *current = PDRenderChoice();
    NSMutableArray *names = [NSMutableArray array];
    NSUInteger selected = 0;

    for (NSArray *c in renderChoices) {
        if ([c[0] isEqualToString:current])
            selected = [names count];
        [names addObject:c[1]];
    }
    // a value written by hand that is not in the list still shows
    if (selected == 0 && ![current isEqualToString:@"auto"]) {
        selected = [names count];
        [names addObject:current];
    }
    y = [self title:NSLocalizedString(@"Graphics", @"") at:y];
    return [self card:@[
        [self popupRow:NSLocalizedString(@"Render with", @"") items:names selected:selected pick:^(NSUInteger i) {
            NSString *value = i < [renderChoices count] ? renderChoices[i][0] : current;

            [self setMessage:PDSetRenderChoice(value) ? NSLocalizedString(@"Saved. It applies when the session restarts.", @"")
                                                      : NSLocalizedString(@"Could not write /Library/Preferences.", @"")];
            [self setNeedsDisplay:YES];
        }],
        [self buttonRow:NSLocalizedString(@"Restart Session", @"")
                   note:_message ?: NSLocalizedString(@"Changes apply at the next session start. Open windows close.", @"")
                 action:^{
            if (!PDRestartSession())
                [self setMessage:NSLocalizedString(@"The compositor is not running.", @"")];
            [self setNeedsDisplay:YES];
        }],
    ] at:y];
}

- (CGFloat)drawDisplaysAt:(CGFloat)y
{
    CGDisplayModeRef current = CGDisplayCopyDisplayMode(CGMainDisplayID());
    size_t currentW = CGDisplayModeGetWidth(current), currentH = CGDisplayModeGetHeight(current);
    double currentHz = CGDisplayModeGetRefreshRate(current);
    NSMutableArray *sizes = [NSMutableArray array], *sizeNames = [NSMutableArray array];
    NSMutableArray *rates = [NSMutableArray array], *rateNames = [NSMutableArray array];
    CFIndex count = _displayModes != nil ? CFArrayGetCount((CFArrayRef)_displayModes) : 0;
    NSUInteger sizeIndex = 0, rateIndex = 0;

    CGDisplayModeRelease(current);
    // the array holds CGDisplayModeRefs, which are not objects
    for (CFIndex i = 0; i < count; i++) {
        CGDisplayModeRef m = (CGDisplayModeRef)CFArrayGetValueAtIndex((CFArrayRef)_displayModes, i);
        NSValue *size = [NSValue valueWithSize:NSMakeSize(CGDisplayModeGetWidth(m), CGDisplayModeGetHeight(m))];
        NSNumber *hz = @(round(CGDisplayModeGetRefreshRate(m)));

        if (![sizes containsObject:size])
            [sizes addObject:size];
        if (CGDisplayModeGetWidth(m) == currentW && CGDisplayModeGetHeight(m) == currentH && ![rates containsObject:hz])
            [rates addObject:hz];
    }
    // largest first, as macOS lists them
    [sizes sortUsingComparator:^NSComparisonResult(NSValue *x, NSValue *y) {
        CGFloat ax = [x sizeValue].width * [x sizeValue].height, ay = [y sizeValue].width * [y sizeValue].height;
        return ax > ay ? NSOrderedAscending : ax < ay ? NSOrderedDescending : NSOrderedSame;
    }];
    [rates sortUsingComparator:^NSComparisonResult(NSNumber *x, NSNumber *y) { return [y compare:x]; }];
    for (NSValue *v in sizes) {
        NSSize sz = [v sizeValue];

        if (sz.width == currentW && sz.height == currentH)
            sizeIndex = [sizeNames count];
        [sizeNames addObject:[NSString stringWithFormat:NSLocalizedString(@"%1$.0f × %2$.0f", @""), sz.width, sz.height]];
    }
    for (NSNumber *hz in rates) {
        if ([hz doubleValue] == round(currentHz))
            rateIndex = [rateNames count];
        [rateNames addObject:[NSString stringWithFormat:NSLocalizedString(@"%@ Hz", @""), hz]];
    }

    // the mode with this size and rate, or the fastest one at this size
    CGDisplayModeRef (^find)(NSSize, double) = ^CGDisplayModeRef(NSSize sz, double hz) {
        CGDisplayModeRef best = NULL;

        for (CFIndex i = 0; i < count; i++) {
            CGDisplayModeRef m = (CGDisplayModeRef)CFArrayGetValueAtIndex((CFArrayRef)_displayModes, i);

            if (CGDisplayModeGetWidth(m) != sz.width || CGDisplayModeGetHeight(m) != sz.height)
                continue;
            if (round(CGDisplayModeGetRefreshRate(m)) == round(hz))
                return m;
            if (best == NULL || CGDisplayModeGetRefreshRate(m) > CGDisplayModeGetRefreshRate(best))
                best = m;
        }
        return best;
    };
    void (^apply)(CGDisplayModeRef) = ^(CGDisplayModeRef mode) {
        if (mode != NULL && CGDisplaySetDisplayMode(CGMainDisplayID(), mode, NULL) != kCGErrorSuccess)
            [self setMessage:NSLocalizedString(@"The compositor did not accept that resolution.", @"")];
        [self setNeedsDisplay:YES];
    };

    if (count == 0) {
        return [self drawColorAt:[self card:@[
            [self valueRow:NSLocalizedString(@"Display", @"") value:PDGraphics()],
            [self valueRow:NSLocalizedString(@"Resolution", @"") value:[NSString stringWithFormat:NSLocalizedString(@"%zu × %zu", @""), currentW, currentH]],
        ] at:y]];
    }
    // five sizes from Larger Text to More Space, each a little desktop drawn at that mode's scale
    NSMutableArray *previews = [NSMutableArray array];
    NSUInteger shown = MIN([sizes count], 5);

    for (NSUInteger k = 0; k < shown; k++) {
        NSUInteger i = shown < 2 ? 0 : ([sizes count] - 1) - k * ([sizes count] - 1) / (shown - 1);

        if (![previews containsObject:sizes[i]])
            [previews addObject:sizes[i]];
    }
    if (![previews containsObject:sizes[sizeIndex]] && [previews count] > 0) {
        [previews replaceObjectAtIndex:[previews count] / 2 withObject:sizes[sizeIndex]];
        [previews sortUsingComparator:^NSComparisonResult(NSValue *x, NSValue *y) {
            CGFloat ax = [x sizeValue].width * [x sizeValue].height, ay = [y sizeValue].width * [y sizeValue].height;
            return ax < ay ? NSOrderedAscending : ax > ay ? NSOrderedDescending : NSOrderedSame;
        }];
    }

    if (PDDisplayBrightness() >= 0) {
        static double held = -1;

        y = [self card:@[ [self sliderRow:T(@"Brightness") value:held >= 0 ? held : PDDisplayBrightness() change:^(CGFloat v, BOOL dragging) {
            held = dragging ? v : -1;
            PDSetDisplayBrightness(v);
            [self setNeedsDisplay:YES];
        }] ] at:y];
    }
    y = [self card:@[
        [self row:132 draw:^(NSRect r) {
            NSUInteger n = [previews count];
            CGFloat tileW = MIN(96, floor((NSWidth(r) - 24) / MAX(n, 1)) - 10), gap = floor((NSWidth(r) - 24 - n * tileW) / MAX(n, 1));
            NSDictionary *a = attrs(@"Inter-Regular", 11, soft());

            for (NSUInteger k = 0; k < n; k++) {
                NSSize mode = [previews[k] sizeValue];
                CGFloat tileH = round(tileW * mode.height / mode.width), f = tileW / mode.width;
                NSRect t = NSMakeRect(NSMinX(r) + 12 + gap / 2 + k * (tileW + gap), NSMinY(r) + 14 + (60 - tileH) / 2, tileW, tileH);
                BOOL on = mode.width == currentW && mode.height == currentH;
                NSRect win = NSMakeRect(NSMinX(t) + 40 * f, NSMinY(t) + 70 * f, MIN(700 * f, tileW - 8), MIN(450 * f, tileH - 10));
                NSRect dock = NSMakeRect(NSMidX(t) - 200 * f, NSMaxY(t) - 70 * f, 400 * f, 60 * f);
                NSString *name = [NSString stringWithFormat:NSLocalizedString(@"%1$.0f × %2$.0f", @""), mode.width, mode.height];
                NSSize ns = [name sizeWithAttributes:a];

                if (on) {
                    [accent() setFill];
                    [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(t, -3, -3) xRadius:6 yRadius:6] fill];
                }
                [NSGraphicsContext saveGraphicsState];
                [[NSBezierPath bezierPathWithRoundedRect:t xRadius:4 yRadius:4] addClip];
                [[[[NSGradient alloc] initWithStartingColor:fixed(0x9a, 0x7c, 0xff) endingColor:fixed(0x4b, 0x2f, 0xb8)] autorelease] drawInRect:t angle:-30];
                [[NSColor colorWithCalibratedWhite:1 alpha:0.85] setFill];
                NSRectFill(NSMakeRect(NSMinX(t), NSMinY(t), tileW, MAX(24 * f, 1.5)));
                [[NSColor colorWithCalibratedWhite:0 alpha:0.15] setFill];
                [[NSBezierPath bezierPathWithRoundedRect:NSOffsetRect(win, 0, 0.5) xRadius:2 yRadius:2] fill];
                [fixed(0xf4, 0xf1, 0xee) setFill];
                [[NSBezierPath bezierPathWithRoundedRect:win xRadius:2 yRadius:2] fill];
                [[NSColor whiteColor] setFill];
                NSRectFill(NSMakeRect(NSMinX(win), NSMinY(win), NSWidth(win), MAX(38 * f, 1.5)));
                [[NSColor colorWithCalibratedWhite:1 alpha:0.6] setFill];
                [[NSBezierPath bezierPathWithRoundedRect:dock xRadius:2 yRadius:2] fill];
                [NSGraphicsContext restoreGraphicsState];
                [name drawAtPoint:NSMakePoint(NSMidX(t) - ns.width / 2, NSMinY(r) + 84) withAttributes:a];
                if (k == 0 || k == n - 1) {
                    NSString *hint = k == 0 ? NSLocalizedString(@"Larger Text", @"") : NSLocalizedString(@"More Space", @"");
                    NSDictionary *h = attrs(@"Inter-Regular", 10, faint());
                    NSSize hs = [hint sizeWithAttributes:h];

                    [hint drawAtPoint:NSMakePoint(NSMidX(t) - hs.width / 2, NSMinY(r) + 100) withAttributes:h];
                }
                [self hit:NSMakeRect(NSMinX(t) - 4, NSMinY(r), tileW + 8, NSHeight(r)) block:^(NSPoint p, BOOL dragging) {
                    if (dragging || on)
                        return;
                    apply(find(mode, currentHz));
                }];
            }
        }],
    ] at:y];

    return [self drawColorAt:[self card:@[
        [self valueRow:NSLocalizedString(@"Display", @"") value:PDGraphics()],
        [self popupRow:NSLocalizedString(@"Resolution", @"") items:sizeNames selected:sizeIndex pick:^(NSUInteger i) {
            apply(find([sizes[i] sizeValue], currentHz));
        }],
        [self popupRow:NSLocalizedString(@"Refresh rate", @"") items:rateNames selected:rateIndex pick:^(NSUInteger i) {
            apply(find(NSMakeSize(currentW, currentH), [rates[i] doubleValue]));
        }],
    ] at:y]];
}

// one network: the glyph in its circle, the name with a line under it, and what can be done with it
- (NSDictionary *)wifiRow:(NSString *)name sub:(NSString *)sub level:(int)level on:(BOOL)on lock:(BOOL)lock
                  actions:(NSArray *)actions
{
    return [self row:(sub != nil ? 50 : 44) draw:^(NSRect r) {
        NSRect circle = NSMakeRect(NSMinX(r) + INSET, NSMidY(r) - 13, 26, 26);
        CGFloat right = NSMaxX(r) - INSET, x = NSMinX(r) + INSET + 38;
        PDWiFi *w = [PDWiFi shared];

        [(on ? accent() : rgba(127, 127, 127, 0.16)) setFill];
        [[NSBezierPath bezierPathWithOvalInRect:circle] fill];
        PDDrawWiFiGlyph(NSInsetRect(circle, 5, 5), level, on ? [NSColor whiteColor] : ink(), YES);
        for (NSArray *act in [actions reverseObjectEnumerator])
            right = [self control:act[0] button:[act[1] boolValue] right:right mid:NSMidY(r) action:act[2]];
        if ([w.busy isEqualToString:name]) {
            PDDrawWiFiSpinner(NSMakeRect(right - 12, NSMidY(r) - 7, 14, 14), accent());
            [self setNeedsDisplay:YES];
        }
        [self drawLabel:name sub:sub in:NSMakeRect(x, NSMinY(r), right - x - 30, NSHeight(r)) code:NO];
        if (lock) {
            NSDictionary *a = attrs(@"Inter-Regular", 13, ink());
            CGFloat lx = x + MIN([name sizeWithAttributes:a].width, right - x - 40) + 7;
            PDDrawWiFiLock(NSMakeRect(lx, NSMidY(r) - (sub ? 13 : 6), 10, 12), rgba(127, 127, 127, 0.8), YES);
        }
    }];
}

// the switch, the joined network and its details, known and other networks
- (CGFloat)drawWiFiAt:(CGFloat)y
{
    PDWiFi *w = [PDWiFi shared];
    PDWiFiNetwork *cur = w.current;
    NSColor *tint = accent();
    NSMutableArray *rows = [NSMutableArray array];
    NSArray *ifs = PDNetworkInterfaces();
    NSString *wifiIP = nil;

    for (NSDictionary *i in ifs)
        if (w.interface && [i[@"name"] isEqualToString:w.interface])
            wifiIP = i[@"ip"];

    if (!w.hardware) {
        y = [self card:@[ [self valueRow:@"Wi-Fi" value:NSLocalizedString(@"No Wi-Fi hardware", @"")] ] at:y];
    } else {
        NSString *state = !w.powered ? NSLocalizedString(@"Off", @"") : cur ? [NSString stringWithFormat:NSLocalizedString(@"Connected to %@", @""), cur.ssid]
                        : w.busy ? [NSString stringWithFormat:NSLocalizedString(@"Joining %@…", @""), w.busy] : w.lastError ?: NSLocalizedString(@"Not connected", @"");
        [rows addObject:[self switchRow:@"Wi-Fi" sub:state code:NO dot:nil on:w.powered enabled:YES toggle:^(BOOL on) {
            [w setPower:on];
        }]];
        if (cur) {
            NSString *sub = cur.security ? [NSString stringWithFormat:NSLocalizedString(@"Connected · %@ Personal", @""), cur.security] : NSLocalizedString(@"Connected", @"");
            [rows addObject:[self wifiRow:cur.ssid sub:sub level:[cur bars] on:YES lock:NO actions:@[
                action(_wifiDetails ? NSLocalizedString(@"Hide Details", @"") : NSLocalizedString(@"Details…", @""), NO, ^{ _wifiDetails = !_wifiDetails; [self setNeedsDisplay:YES]; }),
                action(NSLocalizedString(@"Disconnect", @""), YES, ^{ [w leave]; }),
            ]]];
            if (_wifiDetails) {
                NSArray *facts = @[
                    @[ NSLocalizedString(@"IP address", @""), wifiIP ?: NSLocalizedString(@"Waiting for DHCP", @"") ],
                    @[ NSLocalizedString(@"Security", @""), cur.security ? [cur.security stringByAppendingString:NSLocalizedString(@" Personal", @"")] : NSLocalizedString(@"None", @"") ],
                    @[ NSLocalizedString(@"Channel", @""), [NSString stringWithFormat:NSLocalizedString(@"%1$u (%2$@ GHz)", @""), cur.channel, cur.channel > 14 ? @"5" : @"2.4"] ],
                    @[ NSLocalizedString(@"Signal", @""), [NSString stringWithFormat:NSLocalizedString(@"%d dBm", @""), cur.rssi] ],
                    @[ NSLocalizedString(@"Wi-Fi address", @""), w.hardwareAddress ?: @"" ],
                    @[ NSLocalizedString(@"Interface", @""), w.interface ?: @"" ],
                ];
                [rows addObject:[self row:[facts count] * 19 + 14 draw:^(NSRect r) {
                    CGFloat fy = NSMinY(r) + 8;
                    for (NSArray *f in facts) {
                        [f[0] drawAtPoint:NSMakePoint(NSMinX(r) + INSET + 38, fy) withAttributes:attrs(@"Inter-Regular", 12, faint())];
                        [f[1] drawAtPoint:NSMakePoint(NSMinX(r) + INSET + 178, fy) withAttributes:attrs(@"Inter-Regular", 12, ink())];
                        fy += 19;
                    }
                }]];
            }
        }
        y = [self card:rows at:y];

        if (w.powered) {
            NSMutableArray *known = [NSMutableArray array], *other = [NSMutableArray array];
            NSMutableDictionary *inRange = [NSMutableDictionary dictionary];

            for (PDWiFiNetwork *n in w.inRange)
                inRange[n.ssid] = n;
            for (NSString *k in w.known) {
                PDWiFiNetwork *n = inRange[k];
                NSMutableArray *acts = [NSMutableArray arrayWithObject:action(NSLocalizedString(@"Forget", @""), NO, ^{ [w forget:k]; })];
                if (cur && [cur.ssid isEqualToString:k])
                    continue;
                if (n)
                    [acts addObject:action(NSLocalizedString(@"Join", @""), YES, ^{ [w pick:n accent:tint]; })];
                [known addObject:[self wifiRow:k sub:n ? NSLocalizedString(@"In range", @"") : NSLocalizedString(@"Not in range", @"") level:n ? [n bars] : 0 on:NO lock:NO actions:acts]];
            }
            if ([known count]) {
                y = [self title:NSLocalizedString(@"Known Networks", @"") at:y];
                y = [self card:known at:y];
            }
            for (PDWiFiNetwork *n in w.inRange) {
                if (n.known || (cur && [cur.ssid isEqualToString:n.ssid]))
                    continue;
                [other addObject:[self wifiRow:n.ssid sub:nil level:[n bars] on:NO lock:n.security != nil actions:@[
                    action(NSLocalizedString(@"Join", @""), YES, ^{ [w pick:n accent:tint]; }),
                ]]];
            }
            if ([other count] == 0)
                [other addObject:[self valueRow:w.scanning ? NSLocalizedString(@"Looking for networks…", @"") : NSLocalizedString(@"No other networks in range", @"") value:@""]];
            [other addObject:[self row:ROW_MIN draw:^(NSRect r) {
                [self control:NSLocalizedString(@"Other Network…", @"") button:NO right:NSMinX(r) + INSET + [NSLocalizedString(@"Other Network…", @"") sizeWithAttributes:attrs(@"Inter-Medium", 12.5, accent())].width
                              mid:NSMidY(r) action:^{ [w joinOther:tint]; }];
            }]];
            y = [self title:NSLocalizedString(@"Other Networks", @"") at:y];
            y = [self card:other at:y];
        }
    }

    return y;
}

// jeder Anschluss mit Adresse, Router und Zustand; das WLAN hat dazu eine eigene Seite
- (CGFloat)drawNetworkAt:(CGFloat)y
{
    PDWiFi *w = [PDWiFi shared];
    NSArray *dns = PDNameServers();
    NSString *router = PDRouter();
    NSMutableArray *rows = [NSMutableArray array];
    BOOL any = NO;

    if (w.hardware)
        y = [self card:@[ [self pageRow:@"wifi" value:!w.powered ? T(@"Off") : w.current ? w.current.ssid : T(@"Not connected")] ] at:y];
    for (NSDictionary *i in PDNetworkInterfaces()) {
        BOOL wifi = w.interface && [i[@"name"] isEqualToString:w.interface];

        if (i[@"ip"] == nil && !([i[@"up"] boolValue] && [i[@"ethernet"] boolValue]))
            continue;
        any = YES;
        y = [self title:[NSString stringWithFormat:@"%@ (%@)", wifi ? @"Wi-Fi" : [i[@"ethernet"] boolValue] ? T(@"Ethernet") : T(@"Connection"), i[@"name"]] at:y];
        rows = [NSMutableArray arrayWithObject:[self valueRow:T(@"Status") value:i[@"ip"] != nil && [i[@"active"] boolValue] ? T(@"Connected")
                                                     : [i[@"active"] boolValue] ? T(@"Waiting for DHCP") : T(@"No cable connected")]];
        if (i[@"ip"] != nil) {
            [rows addObject:[self valueRow:T(@"IP address") value:i[@"ip"]]];
            [rows addObject:[self valueRow:T(@"Subnet mask") value:i[@"mask"]]];
        }
        if (i[@"ip6"] != nil)
            [rows addObject:[self valueRow:T(@"IPv6 address") value:i[@"ip6"]]];
        if (i[@"mac"] != nil)
            [rows addObject:[self valueRow:T(@"Hardware address") value:i[@"mac"]]];
        y = [self card:rows at:y];
    }
    if (!any)
        y = [self card:@[ [self valueRow:T(@"Ethernet") value:T(@"No cable connected")] ] at:y];
    y = [self title:T(@"Internet") at:y];
    return [self card:@[
        [self valueRow:T(@"Router") value:router ?: T(@"None")],
        [self valueRow:@"DNS" value:[dns count] > 0 ? [dns componentsJoinedByString:@", "] : T(@"Automatic")],
    ] at:y];
}

- (CGFloat)drawSoundAt:(CGFloat)y
{
    NSArray *outputs = PDSoundDevices(NO), *inputs = PDSoundDevices(YES);
    AudioDeviceID out = PDSoundDefault(NO), in = PDSoundDefault(YES);
    NSMutableArray *rows = [NSMutableArray array], *names = [NSMutableArray array];
    NSUInteger selected = NSNotFound;

    PDSoundWatch();
    for (NSUInteger i = 0; i < [outputs count]; i++) {
        [names addObject:outputs[i][1]];
        if ([outputs[i][0] unsignedIntValue] == out)
            selected = i;
    }
    if ([outputs count] == 0) {
        [rows addObject:[self valueRow:NSLocalizedString(@"Output", @"") value:NSLocalizedString(@"No audio device", @"")]];
    } else {
        BOOL muted = PDSoundMuted(out);

        [rows addObject:[self popupRow:NSLocalizedString(@"Output device", @"") items:names selected:selected pick:^(NSUInteger i) {
            PDSoundSetDefault(NO, [outputs[i][0] unsignedIntValue]);
            [self setNeedsDisplay:YES];
        }]];
        [rows addObject:[self sliderRow:NSLocalizedString(@"Output volume", @"") value:PDSoundVolume(out) change:^(CGFloat v, BOOL dragging) {
            PDSoundSetVolume(out, (Float32)v);
            [self setNeedsDisplay:YES];
        }]];
        [rows addObject:[self switchRow:NSLocalizedString(@"Mute", @"") sub:nil code:NO dot:nil on:muted enabled:YES toggle:^(BOOL on) {
            PDSoundSetMuted(out, on);
            [self setNeedsDisplay:YES];
        }]];
    }
    y = [self title:NSLocalizedString(@"Output", @"") at:y];
    y = [self card:rows at:y];

    if ([outputs count] > 0) {
        NSMutableArray *list = [NSMutableArray array];

        for (NSArray *d in outputs) {
            NSString *rate = CLDecimal([NSString stringWithFormat:NSLocalizedString(@"%.1f kHz", @""), [d[2] doubleValue] / 1000]);
            NSString *value = [d[0] unsignedIntValue] == out ? [NSString stringWithFormat:NSLocalizedString(@"%@, in use", @""), rate] : rate;
            [list addObject:[self valueRow:d[1] value:value]];
        }
        y = [self title:NSLocalizedString(@"Output Devices", @"") at:y];
        y = [self card:list at:y];
    }

    NSMutableArray *inRows = [NSMutableArray array], *inNames = [NSMutableArray array];
    NSUInteger inSelected = NSNotFound;

    for (NSUInteger i = 0; i < [inputs count]; i++) {
        [inNames addObject:inputs[i][1]];
        if ([inputs[i][0] unsignedIntValue] == in)
            inSelected = i;
    }
    if ([inputs count] == 0)
        [inRows addObject:[self valueRow:NSLocalizedString(@"Input", @"") value:NSLocalizedString(@"No input device", @"")]];
    else
        [inRows addObject:[self popupRow:NSLocalizedString(@"Input device", @"") items:inNames selected:inSelected pick:^(NSUInteger i) {
            PDSoundSetDefault(YES, [inputs[i][0] unsignedIntValue]);
            [self setNeedsDisplay:YES];
        }]];
    y = [self title:NSLocalizedString(@"Input", @"") at:y];
    return [self card:inRows at:y];
}

typedef enum { UpIdle, UpChecking, UpCurrent, UpAvailable, UpDownloading, UpReady, UpFailed } UpState;
static UpState upState = UpIdle;
static NSDictionary *upInfo;
static NSString *upError;
static double upProgress;
static NSDate *upChecked;
static BOOL upScheduled;   // Update vorgemerkt, wird beim nächsten Start eingespielt

static NSString *upTool(void)
{
    const char *e = getenv("CLOKEOS_UPDATE_TOOL");

    return e != NULL ? [NSString stringWithUTF8String:e] : @"/usr/bin/clokeos-update";
}

// die Antworten des Werkzeugs kommen ohne Ereignis, deshalb wird gleich gezeichnet
- (void)updateChanged
{
    if ([_pane isEqualToString:@"update"])
        [self display];
}

- (void)checkForUpdate
{
    if (upState == UpChecking || upState == UpDownloading)
        return;
    upState = UpChecking;
    [upError release]; upError = nil;
    [self retain];
    CKRunTool(@[ upTool(), @"check" ], ^(NSString *line) {
        NSDictionary *d = [NSJSONSerialization JSONObjectWithData:[line dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL];

        if ([d isKindOfClass:[NSDictionary class]]) {
            [upInfo release];
            upInfo = [d retain];
        }
    }, ^(int status) {
        [upChecked release];
        upChecked = [[NSDate date] retain];
        if (upInfo == nil || status != 0)
            upError = [NSLocalizedString(@"The update tool did not answer.", @"") retain];
        else if (upInfo[@"error"] != nil)
            upError = [upInfo[@"error"] retain];
        upState = upError != nil ? UpFailed : ([upInfo[@"available"] boolValue] ? UpAvailable : UpCurrent);
        [self updateChanged];
        [self release];
    });
}

- (void)downloadUpdate
{
    if (upState != UpAvailable && upState != UpFailed)
        return;
    upState = UpDownloading;
    upProgress = 0;
    [upError release]; upError = nil;
    [self setNeedsDisplay:YES];
    [self retain];
    CKRunTool(@[ upTool(), @"download" ], ^(NSString *line) {
        NSArray *w = [line componentsSeparatedByString:@" "];

        if ([w count] == 3 && [w[0] isEqualToString:@"progress"] && [w[2] doubleValue] > 0)
            upProgress = [w[1] doubleValue] / [w[2] doubleValue];
        [self updateChanged];
    }, ^(int status) {
        if (status == 0)
            upState = UpReady;
        else {
            upError = [NSLocalizedString(@"The download failed or did not match its checksum.", @"") retain];
            upState = UpFailed;
        }
        [self updateChanged];
        [self release];
    });
}

- (CGFloat)drawUpdateAt:(CGFloat)y
{
    NSMutableArray *rows = [NSMutableArray array];
    NSString *latest = upInfo[@"latest"];

    if (upState == UpIdle)
        [self performSelector:@selector(checkForUpdate) withObject:nil afterDelay:0];

    // Kopf wie bei macOS: Name des Updates, Größe, Notizen
    if (upState == UpAvailable || upState == UpDownloading || upState == UpReady) {
        NSString *title = [NSString stringWithFormat:@"ClokeOS %@%@", latest, [upInfo[@"latest_codename"] length] ? [NSString stringWithFormat:@" “%@”", upInfo[@"latest_codename"]] : @""];
        NSString *notes = upInfo[@"notes"] ?: @"";
        NSString *size = byteString([upInfo[@"bytes"] doubleValue]);
        CGFloat w = NSWidth([self bounds]) - SIDE_W - 2 * PAD - 24;
        NSDictionary *na = attrs(@"Inter-Regular", 12, soft());
        CGFloat nh = MIN(150, ceil(NSHeight([notes boundingRectWithSize:NSMakeSize(w, 2000) options:NSStringDrawingUsesLineFragmentOrigin attributes:na])) + 4);

        [rows addObject:[self row:54 draw:^(NSRect r) {
            NSDictionary *ta = attrs(@"Inter-SemiBold", 15, ink());
            NSDictionary *sa = attrs(@"Inter-Regular", 12, faint());

            [title drawAtPoint:NSMakePoint(NSMinX(r) + 12, NSMinY(r) + 10) withAttributes:ta];
            [size drawAtPoint:NSMakePoint(NSMinX(r) + 12, NSMinY(r) + 30) withAttributes:sa];
        }]];
        if ([notes length] > 0)
            [rows addObject:[self row:nh + 12 draw:^(NSRect r) {
                [notes drawInRect:NSMakeRect(NSMinX(r) + 12, NSMinY(r) + 4, w, nh) withAttributes:na];
            }]];
    }

    switch (upState) {
    case UpIdle:
    case UpChecking:
        [rows addObject:[self valueRow:NSLocalizedString(@"Software Update", @"") value:NSLocalizedString(@"Checking…", @"")]];
        break;
    case UpCurrent:
        [rows addObject:[self valueRow:NSLocalizedString(@"Status", @"") value:NSLocalizedString(@"ClokeOS is up to date", @"")]];
        break;
    case UpAvailable:
        [rows addObject:[self buttonRow:NSLocalizedString(@"Download", @"") note:NSLocalizedString(@"The update is checked against its SHA-256 while it loads.", @"") primary:YES action:^{
            [self downloadUpdate];
        }]];
        break;
    case UpDownloading:
        [rows addObject:[self row:ROW_MIN draw:^(NSRect r) {
            NSRect bar = NSMakeRect(NSMinX(r) + 12, NSMidY(r) - 3, NSWidth(r) - 24, 6);

            [trough() setFill];
            [[NSBezierPath bezierPathWithRoundedRect:bar xRadius:3 yRadius:3] fill];
            [accent() setFill];
            [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(NSMinX(bar), NSMinY(bar), MAX(6, NSWidth(bar) * upProgress), 6) xRadius:3 yRadius:3] fill];
        }]];
        break;
    case UpReady:
        [rows addObject:[self valueRow:NSLocalizedString(@"Status", @"") value:NSLocalizedString(@"Downloaded and verified", @"")]];
        if ([upInfo[@"mode"] isEqualToString:@"update"]) {
            if (upScheduled)
                [rows addObject:[self row:ROW_MIN draw:^(NSRect r) {
                    [self drawLabel:NSLocalizedString(@"The update is set. If the computer does not restart by itself, restart it to install the update.", @"")
                                sub:nil in:NSMakeRect(NSMinX(r) + 12, NSMinY(r), NSWidth(r) - 24, NSHeight(r)) code:NO];
                }]];
            else
                [rows addObject:[self buttonRow:NSLocalizedString(@"Restart and Update", @"")
                                           note:NSLocalizedString(@"The files are replaced while the computer starts. Your documents stay.", @"") primary:YES action:^{
                    CKRunTool(@[ upTool(), @"apply" ], ^(NSString *line) {}, ^(int status) {
                        if (status == 0) {
                            upScheduled = YES;
                            ckEndSession("restart", NO);     // gefragt hat schon der Knopf
                        } else {
                            upError = [NSLocalizedString(@"Only an administrator can install updates.", @"") retain];
                            upState = UpFailed;
                        }
                        [self setNeedsDisplay:YES];
                    });
                }]];
        } else
            [rows addObject:[self row:ROW_MIN draw:^(NSRect r) {
                [self drawLabel:NSLocalizedString(@"Installing happens in Recovery, which writes the system. Restart into Recovery to finish.", @"")
                            sub:nil in:NSMakeRect(NSMinX(r) + 12, NSMinY(r), NSWidth(r) - 24, NSHeight(r)) code:NO];
            }]];
        break;
    case UpFailed:
        [rows addObject:[self valueRow:NSLocalizedString(@"Error", @"") value:upError ?: @"?"]];
        [rows addObject:[self buttonRow:NSLocalizedString(@"Try Again", @"") note:nil action:^{
            upState = UpIdle;
            [self setNeedsDisplay:YES];
        }]];
        break;
    }
    y = [self card:rows at:y];

    NSDateFormatter *f = [[[NSDateFormatter alloc] init] autorelease];
    [f setDateStyle:NSDateFormatterMediumStyle];
    [f setTimeStyle:NSDateFormatterShortStyle];
    y = [self card:@[
        [self valueRow:NSLocalizedString(@"Installed", @"") value:clokeVersionString()],
        [self valueRow:NSLocalizedString(@"Last checked", @"") value:upChecked != nil ? [f stringFromDate:upChecked] : @"—"],
        [self valueRow:NSLocalizedString(@"Source", @"") value:@"github.com/cloke-tech/ClokeOS"],
        [self buttonRow:NSLocalizedString(@"Check Now", @"") note:nil action:^{
            if (upState != UpChecking && upState != UpDownloading) {
                upState = UpIdle;
                [self setNeedsDisplay:YES];
            }
        }],
    ] at:y];
    return y;
}

// eine Grafikkarte: Name, Bauweise und Kennung, rechts der Treiber, der grüne Punkt heißt: von ihm kommt das Bild
- (NSDictionary *)cardRow:(NSDictionary *)c
{
    static NSDictionary *names;
    NSString *driver = c[@"driver"], *family = c[@"family"] ?: @"", *status = c[@"status"];
    NSString *sub = [NSString stringWithFormat:@"%@%@%@", family, [family length] ? @" · " : @"", c[@"id"]];
    BOOL picture = [c[@"picture"] boolValue], old = [c[@"nouveau"] intValue] == 1 && [c[@"support"] intValue] == 0;

    if (names == nil)
        names = [@{ @"PDDRMi915": @"Intel i915", @"PDDRMamdgpu": @"amdgpu", @"PDDRMradeon": @"radeon", @"PDDRMnouveau": @"nouveau",
                    @"PDNVGPU": @"NVIDIA 580", @"IOVirtIOGPU": @"Virtio" } retain];
    if ([c[@"nvidia"] boolValue] && [c[@"support"] intValue] == 0 && !old)
        sub = [sub stringByAppendingFormat:@" · %@", NSLocalizedString(@"no driver in ClokeOS yet", @"")];
    else if ([driver length] > 0 && !picture && [status length] > 0)
        sub = [sub stringByAppendingFormat:@" · %@", status];
    driver = [driver length] > 0 ? names[driver] ?: driver : NSLocalizedString(@"Firmware display", @"");
    return [self row:46 draw:^(NSRect r) {
        NSDictionary *a = attrs(@"Inter-Regular", 13, soft());
        NSSize s = [driver sizeWithAttributes:a];
        CGFloat x = NSMaxX(r) - 12 - s.width;

        [driver drawAtPoint:NSMakePoint(x, NSMidY(r) - s.height / 2) withAttributes:a];
        if (picture) {
            [good() setFill];
            [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(x - 14, NSMidY(r) - 4, 8, 8)] fill];
        }
        [self drawLabel:c[@"name"] sub:sub in:NSMakeRect(NSMinX(r) + 12, NSMinY(r), x - 28 - NSMinX(r), NSHeight(r)) code:NO];
    }];
}

// Grafikkarten und ihre Treiber; NVIDIAs Treiber gehört nicht zu ClokeOS und wird hier geladen, gelesen und gewählt (cloke-graphics)
- (CGFloat)drawGraphicsAt:(CGFloat)y
{
    CKGraphics *g = [CKGraphics shared];
    NSDictionary *s = [g status], *guard = s[@"guard"];
    NSString *start = guard[@"start"] ?: @"", *job = [g job], *version = s[@"version"];
    BOOL busy = job != nil, installed = [s[@"installed"] boolValue], staged = [s[@"staged"] boolValue];
    BOOL off = [start isEqualToString:@"off switched off"] || [guard[@"drivers"] isEqualToString:@"off"];
    NSMutableArray *rows = [NSMutableArray array];
    int support = 0, nouveau = 0, nvidia = 0;

    y = [self lead:NSLocalizedString(@"Graphics cards in this computer and the drivers they use.", @"") at:y];
    if (s == nil)
        return [self card:@[ [self valueRow:NSLocalizedString(@"Graphics", @"") value:[g message] ?: NSLocalizedString(@"Checking…", @"")] ] at:y];

    for (NSDictionary *c in s[@"cards"]) {
        [rows addObject:[self cardRow:c]];
        if ([c[@"nvidia"] boolValue])
            nvidia++, support = MAX(support, [c[@"support"] intValue]), nouveau = MAX(nouveau, [c[@"nouveau"] intValue]);
    }
    if ([rows count] == 0)
        [rows addObject:[self valueRow:NSLocalizedString(@"Graphics", @"") value:NSLocalizedString(@"No graphics card found", @"")]];
    y = [self card:rows at:y];

    // was für alle gilt: Neustart nötig, ein Fehler, oder Treiber, die der Wächter nach Abstürzen auslässt
    rows = [NSMutableArray array];
    if ([g message] != nil)
        [rows addObject:[self textRow:[g message]]];
    if ([g needsRestart] || (s[@"next"] != nil && ![s[@"next"] isEqualToString:s[@"running"]]))
        [rows addObject:[self buttonRow:NSLocalizedString(@"Restart…", @"") note:NSLocalizedString(@"The change takes effect after a restart.", @"") primary:!busy action:^{
            if (!busy)
                ckEndSession("restart", YES);
        }]];
    if ([rows count] > 0)
        y = [self card:rows at:y];

    y = [self title:NSLocalizedString(@"Drivers at startup", @"") at:y];
    rows = [NSMutableArray array];
    [rows addObject:[self switchRow:NSLocalizedString(@"Load extra drivers", @"") sub:NSLocalizedString(@"Intel, AMD and nouveau graphics, Wi-Fi and network cards", @"")
                               code:NO dot:nil on:!off enabled:!busy toggle:^(BOOL on) { [g setExtraDrivers:on]; }]];
    if ([start isEqualToString:@"off failed before"] || [guard[@"nvidia_failures"] intValue] > 0 || [guard[@"perf_failures"] intValue] > 0)
        [rows addObject:[self buttonRow:NSLocalizedString(@"Try Again", @"")
                                   note:NSLocalizedString(@"A start did not come through with these drivers, so they were left out.", @"") action:^{ if (!busy) [g retry]; }]];
    else if ([start hasSuffix:@"careful"])
        [rows addObject:[self buttonRow:NSLocalizedString(@"Try Again", @"")
                                   note:NSLocalizedString(@"After a start that did not come through, the desktop is drawn without the graphics card’s help.", @"") action:^{ if (!busy) [g retry]; }]];
    else if ([start isEqualToString:@"off safe mode"])
        [rows addObject:[self valueRow:NSLocalizedString(@"This start", @"") value:NSLocalizedString(@"Safe mode, no extra drivers", @"")]];
    y = [self card:rows at:y];

    y = [self title:NSLocalizedString(@"NVIDIA driver", @"") at:y];
    if (nvidia == 0)
        return [self card:@[ [self textRow:NSLocalizedString(@"There is no NVIDIA card in this computer. With one, NVIDIA’s own driver can be installed here.", @"")] ] at:y];
    if (support == 0 && nouveau == 0)
        return [self card:@[ [self textRow:NSLocalizedString(@"This card only starts with NVIDIA’s GSP processor, which ClokeOS cannot use yet. The picture comes from the firmware.", @"")] ] at:y];

    // die Wahl zeigt den nächsten Start; ohne Verwalterrechte ist nur der laufende bekannt
    NSMutableArray *drivers = [NSMutableArray arrayWithObject:@"firmware"], *names = [NSMutableArray arrayWithObject:NSLocalizedString(@"Firmware display", @"")];
    if (nouveau > 0) {
        [drivers addObject:@"nouveau"];
        [names addObject:nouveau == 1 ? NSLocalizedString(@"nouveau (open source)", @"") : NSLocalizedString(@"nouveau (experimental)", @"")];
    }
    if (support > 0 && installed) {
        [drivers addObject:@"nvidia"];
        [names addObject:[NSString stringWithFormat:support == 1 ? @"NVIDIA %@" : NSLocalizedString(@"NVIDIA %@ (experimental)", @""), version]];
    }
    NSUInteger chosen = [drivers indexOfObject:s[@"next"] ?: s[@"running"] ?: @"firmware"];
    rows = [NSMutableArray array];
    [rows addObject:[self popupRow:NSLocalizedString(@"Driver for NVIDIA cards", @"") items:names selected:chosen == NSNotFound ? 0 : chosen pick:^(NSUInteger i) {
        if (i != chosen)
            [g choose:drivers[i]];
    }]];
    if ([job isEqualToString:@"download"] || [job isEqualToString:@"check"] || [job isEqualToString:@"unpack"]) {
        NSString *what = [job isEqualToString:@"check"] ? NSLocalizedString(@"Checking the package…", @"")
                       : [job isEqualToString:@"unpack"] ? NSLocalizedString(@"Unpacking…", @"") : NSLocalizedString(@"Downloading from nvidia.com…", @"");

        [rows addObject:[self progressRow:what value:[g progress]]];
    } else if (busy) {
        [rows addObject:[self valueRow:NSLocalizedString(@"Status", @"") value:[job isEqualToString:@"install"] ? NSLocalizedString(@"Installing…", @"") : NSLocalizedString(@"Changing…", @"")]];
    } else if (staged) {
        [rows addObject:[self buttonRow:NSLocalizedString(@"Read License…", @"") note:NSLocalizedString(@"Downloaded. NVIDIA’s license is still to be accepted.", @"") primary:YES action:^{
            [g showLicenceWithAccent:accent()];
        }]];
        [rows addObject:[self buttonRow:NSLocalizedString(@"Delete Download", @"") note:nil action:^{ [g removeDriver]; }]];
    } else if (installed) {
        [rows addObject:[self buttonRow:NSLocalizedString(@"Remove", @"") note:[NSString stringWithFormat:NSLocalizedString(@"NVIDIA %@ is installed.", @""), version]
                                 action:^{ [g removeDriver]; }]];
    } else if (support > 0) {
        [rows addObject:[self buttonRow:NSLocalizedString(@"Download…", @"") note:[NSString stringWithFormat:NSLocalizedString(@"NVIDIA %@, 397 MB from nvidia.com", @""), version] primary:YES action:^{
            [g download];
        }]];
    }
    if (support == 2)
        [rows addObject:[self textRow:NSLocalizedString(@"RTX 20, 30 and 40 cards run as an experiment, without NVIDIA’s GSP processor. If the picture stays black, turn the computer off and on again: the next start leaves the driver out.", @"")]];
    y = [self card:rows at:y];
    if (!installed)
        return y;

    y = [self title:NSLocalizedString(@"Performance", @"") at:y];
    rows = [NSMutableArray array];
    [rows addObject:[self switchRow:NSLocalizedString(@"Performance mode", @"") sub:NSLocalizedString(@"Highest power limit the card allows and a higher clock at rest. Louder, and uses more power.", @"")
                               code:NO dot:nil on:[s[@"perf"] isEqualToString:@"performance"] enabled:!busy toggle:^(BOOL on) { [g setPerformance:on]; }]];
    for (NSDictionary *c in [g gpus]) {
        NSMutableArray *values = [NSMutableArray array];

        if ([[g gpus] count] > 1)
            [rows addObject:[self valueRow:c[@"name"] value:@""]];
        if (c[@"core"] != nil)
            [rows addObject:[self valueRow:NSLocalizedString(@"Graphics clock", @"") value:[NSString stringWithFormat:@"%@ / %@ MHz", c[@"core"], c[@"core_max"] ?: @"?"]]];
        if (c[@"memory"] != nil)
            [rows addObject:[self valueRow:NSLocalizedString(@"Memory clock", @"") value:[NSString stringWithFormat:@"%@ / %@ MHz", c[@"memory"], c[@"memory_max"] ?: @"?"]]];
        if (c[@"power"] != nil)
            [values addObject:c[@"power_limit"] != nil ? [NSString stringWithFormat:@"%@ / %@ W", c[@"power"], c[@"power_limit"]] : [NSString stringWithFormat:@"%@ W", c[@"power"]]];
        if (c[@"temperature"] != nil)
            [values addObject:[NSString stringWithFormat:@"%@ °C", c[@"temperature"]]];
        if ([values count] > 0)
            [rows addObject:[self valueRow:NSLocalizedString(@"Power and temperature", @"") value:[values componentsJoinedByString:@"  ·  "]]];
    }
    return [self card:rows at:y];
}

// welche Methode eine Seite zeichnet
- (CGFloat)drawPaneAt:(CGFloat)y
{
    static NSDictionary *drawers;
    SEL drawer;

    if (drawers == nil)
        drawers = [@{ @"wifi": @"drawWiFiAt:", @"bluetooth": @"drawBluetoothAt:", @"device": @"drawDeviceAt:", @"network": @"drawNetworkAt:", @"power": @"drawPowerAt:", @"general": @"drawGeneralAt:",
                      @"accessibility": @"drawAccessibilityAt:", @"appearance": @"drawAppearanceAt:", @"menubar": @"drawMenuBarAt:",
                      @"dock": @"drawDockAt:", @"displays": @"drawDisplaysAt:", @"graphics": @"drawGraphicsAt:", @"wallpaper": @"drawWallpaperAt:",
                      @"sound": @"drawSoundAt:", @"lock": @"drawLockAt:", @"password": @"drawPasswordAt:", @"users": @"drawUsersAt:",
                      @"keyboard": @"drawKeyboardAt:", @"mouse": @"drawMouseAt:", @"about": @"drawAboutAt:", @"update": @"drawUpdateAt:",
                      @"storage": @"drawStorageAt:", @"discs": @"drawDiscsAt:", @"language": @"drawLanguageAt:", @"clock": @"drawClockAt:", @"login": @"drawLoginItemsAt:", @"services": @"drawServicesAt:",
                      @"kexts": @"drawKextsAt:", @"sharing": @"drawSharingAt:", @"boot": @"drawBootAt:", @"session": @"drawSessionAt:" } retain];
    drawer = NSSelectorFromString(drawers[_pane] ?: @"drawGeneralAt:");
    return ((CGFloat (*)(id, SEL, CGFloat))[self methodForSelector:drawer])(self, drawer, y + 14);
}

#pragma mark Seitenleiste und Kopfzeile

- (NSRect)searchRect
{
    return NSMakeRect(12, TB_H, SIDE_W - 24, 28);
}

- (void)makeSearch
{
    NSRect r = [self searchRect];
    __block SettingsView *me = self;

    _searchField = [[CLField alloc] initWithFrame:NSMakeRect(NSMinX(r) + 29, NSMinY(r), NSWidth(r) - 58, NSHeight(r)) secure:NO];
    [_searchField setPlain:YES];
    [_searchField setPlaceholder:T(@"Search")];
    [_searchField setChanged:^{
        [me->_search setString:[me->_searchField text]];
        me->_sideScroll = 0;
        [me setNeedsDisplay:YES];
    }];
    [_searchField setCancel:^{
        [me clearSearch];
        [[me window] makeFirstResponder:me];
    }];
    [_searchField setSubmit:^{ [me openFirstMatch]; }];
    [_searchField setArrow:^BOOL(int step) {
        if ([me->_search length] == 0)
            [me step:step];
        return YES;
    }];
    [self addSubview:_searchField];
}

- (void)clearSearch
{
    [_search setString:@""];
    [_searchField setText:@""];
    _sideScroll = 0;
    [self setNeedsDisplay:YES];
}

// Eingabetaste in der Suche: der oberste Treffer
- (void)openFirstMatch
{
    if ([_search length] == 0)
        return;
    for (NSArray *info in pages()) {
        BOOL hit = matches(info[1], _search);

        for (NSString *w in info[5])
            hit = hit || matches(w, _search);
        if (hit) {
            [self showPane:info[0]];
            return;
        }
    }
}

// die Liste unter dem Suchfeld, sie rollt für sich
- (NSRect)listRect
{
    CGFloat top = NSMaxY([self searchRect]) + 8;

    return NSMakeRect(0, top, SIDE_W - 1, MAX(0, NSHeight([self bounds]) - top));
}

- (void)sideHit:(NSRect)r action:(void (^)(void))action
{
    SettingsHit *h = [[[SettingsHit alloc] init] autorelease];

    h->rect = r;
    h->block = [^(NSPoint p, BOOL dragging) { action(); } copy];
    [_sideHits addObject:h];
}

// eine Zeile der Liste: Kachel, Name und der Akzent hinter der gewählten Seite; ohne Kachel ein Treffer der Suche
- (CGFloat)sideRow:(NSArray *)info text:(NSString *)text at:(CGFloat)y selected:(BOOL)on
{
    CGFloat h = text != nil ? 22 : 30;
    NSRect r = NSMakeRect(8, y, SIDE_W - 17, h), list = [self listRect];
    NSString *pane = info[0];

    if (NSMaxY(r) > NSMinY(list) && NSMinY(r) < NSMaxY(list)) {
        NSDictionary *a = text != nil ? attrs(@"Inter-Regular", 12, soft()) : attrs(@"Inter-Medium", 13, on ? [NSColor whiteColor] : ink());
        CGFloat x = NSMinX(r) + 38;

        if (on)
            fillRounded(r, 8, accent());
        if (text == nil)
            CLDrawTile(NSMakeRect(NSMinX(r) + 7, NSMinY(r) + 4, 22, 22), CLTileColor(info[3]), info[2], glassNow());
        text = fitted(text ?: info[1], a, NSMaxX(r) - x - 8);
        [text drawAtPoint:NSMakePoint(x, floor(NSMidY(r) - [text sizeWithAttributes:a].height / 2)) withAttributes:a];
        [self sideHit:NSIntersectionRect(r, list) action:^{ [self showPane:pane]; }];
    }
    return y + h;
}

// oben, wer angemeldet ist; ein Klick führt zu den Konten
- (CGFloat)meRowAt:(CGFloat)y
{
    NSDictionary *me = [self me] ?: @{ @"real": PDAccount()[@"name"], @"picture": @"" };
    NSRect r = NSMakeRect(8, y, SIDE_W - 17, 50), list = [self listRect];
    NSDictionary *a = attrs(@"Inter-SemiBold", 13, ink()), *b = attrs(@"Inter-Regular", 11, faint());

    [self drawAvatar:me in:NSMakeRect(NSMinX(r) + 6, NSMinY(r) + 6, 38, 38)];
    [fitted(me[@"real"], a, NSWidth(r) - 62) drawAtPoint:NSMakePoint(NSMinX(r) + 54, NSMinY(r) + 9) withAttributes:a];
    [(me[@"admin"] == nil || [me[@"admin"] boolValue] ? T(@"Administrator") : T(@"Standard")) drawAtPoint:NSMakePoint(NSMinX(r) + 54, NSMinY(r) + 27) withAttributes:b];
    [self sideHit:NSIntersectionRect(r, list) action:^{ [self showPane:@"users"]; }];
    return NSMaxY(r) + 8;
}

static BOOL matches(NSString *text, NSString *filter)
{
    return [text rangeOfString:filter options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch].location != NSNotFound;
}

// eine Unterseite gehört zu ihrer Zeile in der Leiste
static NSString *sideRowOf(NSString *pane)
{
    while ([paneInfo(pane)[4] length] > 0)
        pane = paneInfo(pane)[4];
    return pane;
}

- (void)drawSidebar
{
    NSRect b = [self bounds], search = [self searchRect], list = [self listRect];
    NSString *open = sideRowOf(_pane);
    CGFloat y = NSMinY(list) - _sideScroll;

    [side() setFill];
    NSRectFill(NSMakeRect(0, 0, SIDE_W - 1, NSHeight(b)));
    [content() setFill];
    NSRectFill(NSMakeRect(SIDE_W - 1, 0, 1, NSHeight(b)));
    [hair() setFill];
    NSRectFillUsingOperation(NSMakeRect(SIDE_W - 1, 0, 1, NSHeight(b)), NSCompositeSourceOver);

    [NSGraphicsContext saveGraphicsState];
    [NSBezierPath clipRect:list];
    if ([_search length] == 0) {
        y = [self meRowAt:y];
        for (NSArray *group in sidebar()) {
            for (NSString *pane in group)
                y = [self sideRow:paneInfo(pane) text:nil at:y selected:[pane isEqualToString:open]];
            y += 10;
        }
    } else {
        BOOL any = NO;

        for (NSArray *info in pages()) {
            NSMutableArray *words = [NSMutableArray array];

            for (NSString *w in info[5])
                if ([words count] < 4 && matches(w, _search))
                    [words addObject:w];
            if ([words count] == 0 && !matches(info[1], _search))
                continue;
            any = YES;
            y = [self sideRow:info text:nil at:y selected:[info[0] isEqualToString:_pane]];
            for (NSString *w in words)
                y = [self sideRow:info text:w at:y selected:NO];
            y += 4;
        }
        if (!any) {
            NSDictionary *a = attrs(@"Inter-Regular", 12, faint());

            for (NSString *line in wrapped([NSString stringWithFormat:T(@"No settings match “%@”."), _search], a, SIDE_W - 32)) {
                [line drawAtPoint:NSMakePoint(16, y + 4) withAttributes:a];
                y += 16;
            }
        }
    }
    [NSGraphicsContext restoreGraphicsState];
    _sideHeight = y + _sideScroll - NSMinY(list) + 6;
    if (_sideScroll > 0) {
        [hair() setFill];
        NSRectFillUsingOperation(NSMakeRect(0, NSMinY(list) - 1, SIDE_W - 1, 1), NSCompositeSourceOver);
    }

    fillRounded(search, NSHeight(search) / 2, [NSColor colorWithCalibratedWhite:darkNow() ? 1 : 0 alpha:darkNow() ? .09 : .065]);
    if ([_searchField focused])
        CLDrawFocusRing(search, NSHeight(search) / 2, accent());
    CLDrawSymbol(@"search", NSMakeRect(NSMinX(search) + 9, NSMidY(search) - 7, 14, 14), soft(), CLSymbolLine, 2.4);
    if ([_search length] > 0) {
        NSRect x = NSMakeRect(NSMaxX(search) - 24, NSMidY(search) - 8, 16, 16);

        fillRounded(x, 8, faint());
        CLDrawSymbol(@"x", NSInsetRect(x, 2.5, 2.5), side(), CLSymbolLine, 3.4);
        [self sideHit:NSInsetRect(x, -4, -4) action:^{ [self clearSearch]; }];
    }
}

// Kopfzeile der Fläche rechts: zurück und vor, dann der Titel der Seite
- (void)drawToolbar
{
    NSRect b = [self bounds], c = NSMakeRect(SIDE_W + 14, (TB_H - 32) / 2, 66, 32);
    NSDictionary *a = attrs(@"Inter-SemiBold", 15, ink());
    NSString *name = fitted([_pane isEqualToString:@"device"] ? CKBluetoothTitle() : paneInfo(_pane)[1], a, NSWidth(b) - NSMaxX(c) - 28);

    [content() setFill];
    NSRectFill(NSMakeRect(SIDE_W, 0, NSWidth(b) - SIDE_W, TB_H));
    if (_scroll > 0) {
        [hair() setFill];
        NSRectFillUsingOperation(NSMakeRect(SIDE_W, TB_H, NSWidth(b) - SIDE_W, 1), NSCompositeSourceOver);
    }
    CLDrawGlass(c, -1, CLGlassRegular, nil, glassNow(), nil);
    CLDrawSymbol(@"chevron-left", NSMakeRect(NSMinX(c) + 9, NSMidY(c) - 9, 18, 18), [_history count] > 0 ? ink() : [faint() colorWithAlphaComponent:.45], CLSymbolLine, 2.3);
    CLDrawSymbol(@"chevron-right", NSMakeRect(NSMaxX(c) - 27, NSMidY(c) - 9, 18, 18), [_forward count] > 0 ? ink() : [faint() colorWithAlphaComponent:.45], CLSymbolLine, 2.3);
    [self sideHit:NSMakeRect(NSMinX(c), NSMinY(c), 33, 32) action:^{ [self goBack:nil]; }];
    [self sideHit:NSMakeRect(NSMidX(c), NSMinY(c), 33, 32) action:^{ [self goForward:nil]; }];
    [name drawAtPoint:NSMakePoint(NSMaxX(c) + 14, floor((TB_H - [name sizeWithAttributes:a].height) / 2)) withAttributes:a];
}

- (void)drawRect:(NSRect)dirty
{
    NSRect b = [self bounds];
    CGFloat y, cw = NSWidth(b) - SIDE_W, view = NSHeight(b) - TB_H;
    NSAffineTransform *move = [NSAffineTransform transform];

    [_hits removeAllObjects];
    [_sideHits removeAllObjects];
    [content() setFill];
    NSRectFill(NSMakeRect(SIDE_W, 0, cw, NSHeight(b)));

    [NSGraphicsContext saveGraphicsState];
    [NSBezierPath clipRect:NSMakeRect(SIDE_W, TB_H, cw, view)];
    [move translateXBy:SIDE_W yBy:0];
    [move concat];
    y = [self drawPaneAt:TB_H - _scroll];
    _contentHeight = y + _scroll - TB_H + 6;
    // nach einem Wechsel des Fensters oder der Seite steht nichts mehr über das Ende hinaus. Gerollt wird um ganze Punkte: mit
    // Bruchteilen runden die Zeilen jedes Mal anders, die Höhe schwankt, und die Seite zeichnet sich an ihrem Ende ohne Pause neu
    if (_scroll > MAX(0, ceil(_contentHeight - view))) {
        _scroll = MAX(0, ceil(_contentHeight - view));
        [self performSelector:@selector(redraw) withObject:nil afterDelay:0];
    }
    if (_contentHeight > view) {
        CGFloat total = _contentHeight, h = MAX(24, view * view / total), top = TB_H + (view - h) * _scroll / (total - view);

        fillRounded(NSMakeRect(cw - 9, top + 2, 6, h - 4), 3, [NSColor colorWithCalibratedWhite:darkNow() ? 1 : 0 alpha:.26]);
        [self hit:NSMakeRect(cw - 14, TB_H, 14, view) block:^(NSPoint p, BOOL dragging) {
            static CGFloat grab;

            if ([[NSApp currentEvent] type] == NSLeftMouseDown)
                grab = (p.y >= top && p.y < top + h) ? p.y - top : h / 2;
            _scroll = MIN(MAX(round((p.y - grab - TB_H) / (view - h) * (total - view)), 0), ceil(total - view));
            [self setNeedsDisplay:YES];
        }];
    }
    [NSGraphicsContext restoreGraphicsState];
    [self drawSidebar];
    [self drawToolbar];
}

- (void)redraw
{
    [self setNeedsDisplay:YES];
}

// ein offener Dialog hat Vorrang vor dem Fenster dahinter: Klicks holen ihn nach vorn, Tasten gehen an ihn
static NSWindow *dialogFirst(void)
{
    for (NSWindow *w in [NSApp windows])
        if ([w isVisible] && ([[w contentView] isKindOfClass:[CLAsk class]] || [[w contentView] isKindOfClass:NSClassFromString(@"AccountSheetView")])) {
            [w makeKeyAndOrderFront:nil];
            return w;
        }
    return nil;
}

- (void)mouseDown:(NSEvent *)event
{
    NSPoint p = [self convertPoint:[event locationInWindow] fromView:nil];

    if (dialogFirst() != nil)
        return;
    if (NSPointInRect(p, [self searchRect]))        // neben den Buchstaben, auf Lupe oder Rand
        [_searchField focus];
    for (SettingsHit *h in [_sideHits reverseObjectEnumerator]) {
        if (NSPointInRect(p, h->rect)) {
            [[h retain] autorelease];
            h->block(p, NO);
            return;
        }
    }
    if (p.y < TB_H) {
        if ([event clickCount] == 2)
            [[self window] performZoom:nil];
        else
            [[self window] performWindowDragWithEvent:event];
        return;
    }
    if (p.x < SIDE_W)
        return;
    p.x -= SIDE_W;
    for (SettingsHit *h in [_hits reverseObjectEnumerator]) {
        if (NSPointInRect(p, h->rect)) {
            [_drag release];
            _drag = [h->block retain];
            h->block(p, YES);
            return;
        }
    }
}

// a held control follows the pointer, the release commits it
- (void)mouseDragged:(NSEvent *)event
{
    if (_drag != nil)
        { NSPoint q = [self convertPoint:[event locationInWindow] fromView:nil]; q.x -= SIDE_W; ((HitBlock)_drag)(q, YES); }
}

- (void)mouseUp:(NSEvent *)event
{
    HitBlock drag = [[_drag retain] autorelease];

    [_drag release];
    _drag = nil;
    if (drag != nil) {
        NSPoint q = [self convertPoint:[event locationInWindow] fromView:nil];

        q.x -= SIDE_W;
        drag(q, NO);
    }
}

- (void)scrollWheel:(NSEvent *)event
{
    CGFloat by = CLScrollDelta(event) * LINE_SCROLL;

    if ([self convertPoint:[event locationInWindow] fromView:nil].x < SIDE_W)
        _sideScroll = MIN(MAX(_sideScroll - by, 0), MAX(0, _sideHeight - NSHeight([self listRect])));
    else
        _scroll = MIN(MAX(round(_scroll - by), 0), MAX(0, ceil(_contentHeight - (NSHeight([self bounds]) - TB_H))));
    [self setNeedsDisplay:YES];
}

// Pfeiltasten gehen durch die Leiste
- (void)step:(int)by
{
    NSMutableArray *all = [NSMutableArray array];
    NSUInteger at;

    for (NSArray *group in sidebar())
        [all addObjectsFromArray:group];
    at = [all indexOfObject:sideRowOf(_pane)];
    if (at == NSNotFound)
        at = [all indexOfObject:@"general"];
    if ((by < 0 && at == 0) || (by > 0 && at + 1 >= [all count]))
        return;
    [self showPane:all[at + by]];
}

- (void)keyDown:(NSEvent *)event
{
    NSString *chars = [event characters];
    unichar c = [chars length] > 0 ? [chars characterAtIndex:0] : 0;

    // der Compositor gibt dem angeklickten Fenster die Tastatur, auch wenn der Dialog für AppKit vorn ist
    NSWindow *dialog = dialogFirst();
    if (dialog != nil) {
        [[dialog firstResponder] keyDown:event];
        return;
    }
    if (!([event modifierFlags] & NSCommandKeyMask) && (c == NSUpArrowFunctionKey || c == NSDownArrowFunctionKey)) {
        [self step:c == NSUpArrowFunctionKey ? -1 : 1];
        return;
    }
    [super keyDown:event];
}

@end

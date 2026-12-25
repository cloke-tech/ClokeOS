// RegionPane.m - ClokeOS: die Seite "Sprache & Region" und die Tastaturen, zwischen denen die Person umschaltet

#import "SettingsKit.h"
#import "CLRegion.h"

static NSString *pageLanguage(void) { return CLLanguageMatch([NSLocale preferredLanguages]); }

static NSDictionary *systemGlobals(void)
{
    return [NSDictionary dictionaryWithContentsOfFile:@"/Library/Preferences/.GlobalPreferences.plist"] ?: @{};
}

@implementation SettingsView (RegionPane)

// ein Menü aus @[ Titel, @(gewählt), Block ]; lange in gleich großen Stücken nach dem Alphabet, damit jedes auf den Bildschirm passt
- (NSMenu *)menu:(NSString *)title entries:(NSArray *)all
{
    NSMenu *menu = [[[NSMenu alloc] initWithTitle:title] autorelease];
    NSUInteger n = [all count], parts = (n + 21) / 22, most = parts > 1 ? (n + parts - 1) / parts : 22;

    for (NSUInteger at = 0; at < n; at += most) {
        NSArray *part = [all subarrayWithRange:NSMakeRange(at, MIN(most, n - at))];
        NSMenu *into = menu;

        if (n > most) {
            NSMenuItem *item = [menu addItemWithTitle:[NSString stringWithFormat:@"%@ – %@", part[0][0], [part lastObject][0]] action:NULL keyEquivalent:@""];

            into = [[[NSMenu alloc] initWithTitle:[item title]] autorelease];
            [item setSubmenu:into];
            for (NSArray *e in part)
                if ([e[1] boolValue])
                    [item setState:NSOnState];
        }
        for (NSArray *e in part)
            [self addTo:into title:e[0] on:[e[1] boolValue] action:e[2]];
    }
    return menu;
}

// alle Länder und Regionen, nach dem Erdteil ihrer Zeitzone geordnet
- (NSMenu *)regionMenu:(NSString *)current
{
    NSMenu *menu = [[[NSMenu alloc] initWithTitle:@"Region"] autorelease];
    NSMutableDictionary *parts = [NSMutableDictionary dictionary];
    NSString *language = pageLanguage();

    for (NSArray *r in CLRegions(language)) {
        NSString *code = r[0], *part = [[[CLZones(code) firstObject] componentsSeparatedByString:@"/"] firstObject] ?: @"Europe";

        if (parts[part] == nil)
            parts[part] = [NSMutableArray array];
        [parts[part] addObject:action(r[1], [code isEqualToString:current], ^{
            CLLanguageSet(language, code);
            [[NSDistributedNotificationCenter defaultCenter] postNotificationName:@"org.clokeos.MenuBarChanged" object:nil userInfo:nil deliverImmediately:YES];
            [self setNeedsDisplay:YES];
        })];
    }
    for (NSString *part in [[parts allKeys] sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) { return [T(a) localizedCaseInsensitiveCompare:T(b)]; }]) {
        NSMenuItem *item = [menu addItemWithTitle:T(part) action:NULL keyEquivalent:@""];

        [item setSubmenu:[self menu:T(part) entries:parts[part]]];
        for (NSArray *e in parts[part])
            if ([e[1] boolValue])
                [item setState:NSOnState];
    }
    return menu;
}

- (CGFloat)drawLanguageAt:(CGFloat)y
{
    NSString *language = pageLanguage(), *region = CLLocaleRegion([[NSLocale currentLocale] localeIdentifier]) ?: CLLanguageRegion(language);
    NSArray *saved = [(id)CFPreferencesCopyAppValue(CFSTR("AppleLocale"), kCFPreferencesAnyApplication) autorelease];
    NSMutableArray *names = [NSMutableArray array];
    NSLocale *locale;
    NSDateFormatter *f = [[[NSDateFormatter alloc] init] autorelease];
    NSDate *now = [NSDate date];
    NSDictionary *system = systemGlobals();

    if ([saved isKindOfClass:[NSString class]])
        region = CLLocaleRegion((NSString *)saved) ?: region;
    locale = [[[NSLocale alloc] initWithLocaleIdentifier:CLLocaleIdentifier(language, region)] autorelease];
    [f setLocale:locale];
    for (NSString *l in CLLanguages())
        [names addObject:CLLanguageName(l)];
    y = [self noticeAt:y];
    y = [self card:@[
        [self popupRow:T(@"Language") items:names selected:[CLLanguages() indexOfObject:language] pick:^(NSUInteger i) {
            NSString *to = CLLanguages()[i];

            if ([to isEqualToString:language])
                return;
            CLLanguageSet(to, region);
            // die Einstellungen öffnen sich gleich wieder in der neuen Sprache, auf derselben Seite
            CFPreferencesSetAppValue(CFSTR("OpenPane"), CFSTR("language"), CFSTR("org.puredarwin.Settings"));
            CFPreferencesAppSynchronize(CFSTR("org.puredarwin.Settings"));
            CLRelaunch();
        }],
        [self menuRow:T(@"Region") sub:nil title:CLRegionName(region, language) menu:^NSMenu *{ return [self regionMenu:region]; }],
    ] at:y];
    y = [self card:@[ [self buttonRow:T(@"Log Out…") note:T(@"Apps use a new language or region when they are opened again. The menu bar and the Dock follow after you log out.")
                               action:^{ ckEndSession("logout", YES); }] ] at:y];

    y = [self title:T(@"Examples") at:y];
    [f setDateStyle:NSDateFormatterFullStyle];
    [f setTimeStyle:NSDateFormatterNoStyle];
    NSString *day = [f stringFromDate:now];
    [f setDateStyle:NSDateFormatterShortStyle];
    NSString *brief = [f stringFromDate:now];
    [f setDateStyle:NSDateFormatterNoStyle];
    [f setTimeStyle:NSDateFormatterShortStyle];
    NSString *point = [locale objectForKey:NSLocaleDecimalSeparator] ?: @".", *group = [locale objectForKey:NSLocaleGroupingSeparator] ?: @",";
    y = [self card:@[
        [self valueRow:T(@"Date") value:[NSString stringWithFormat:@"%@  ·  %@", day, brief]],
        [self valueRow:T(@"Time") value:[f stringFromDate:now]],
        [self valueRow:T(@"Numbers") value:[NSString stringWithFormat:@"1%@234%@567%@89", group, group, point]],
    ] at:y];

    y = [self title:T(@"Login Window") at:y];
    NSString *there = CLLanguageMatch(system[@"AppleLanguages"]);
    NSString *what = [NSString stringWithFormat:T(@"The login window uses %1$@ and the keyboard %2$@."), CLLanguageName(there),
                      CLKeyboardName([NSDictionary dictionaryWithContentsOfFile:@"/Library/Preferences/org.clokeos.input.plist"][@"Current"] ?: @"US", language)];
    return [self card:@[ [self buttonRow:T(@"Use My Settings") note:what action:^{ [self shareLanguage]; }] ] at:y];
}

// Sprache, Region und Tastaturen der Person auch für das Anmeldefenster und neue Accounts
- (void)shareLanguage
{
    NSString *language = pageLanguage();
    NSMutableDictionary *globals = [[systemGlobals() mutableCopy] autorelease];
    NSString *locale = [(id)CFPreferencesCopyAppValue(CFSTR("AppleLocale"), kCFPreferencesAnyApplication) autorelease];
    NSString *script = @"umask 022; while [ $# -gt 1 ]; do printf '%s' \"$2\" > \"$1.neu\" && mv -f \"$1.neu\" \"$1\" || exit 1; shift 2; done";
    NSMutableArray *argv = [NSMutableArray arrayWithObjects:@"/bin/sh", @"-c", script, @"sh", nil];

    // Passwörter tippt man mit lateinischen Buchstaben: die eigene Tastatur, sonst die erste passende, sonst Englisch
    NSMutableArray *layouts = [NSMutableArray arrayWithArray:CLKeyboardLayouts()];
    NSString *current = CLKeyboardCurrent();
    for (NSString *ident in layouts)
        if (![CLKeyboardLatin(current) isEqualToString:current] && [CLKeyboardLatin(ident) isEqualToString:ident])
            current = ident;
    if (![CLKeyboardLatin(current) isEqualToString:current]) {
        current = CLKeyboardLatin(current);
        [layouts addObject:current];
    }

    globals[@"AppleLanguages"] = @[ language ];
    globals[@"AppleLocale"] = [locale isKindOfClass:[NSString class]] ? locale : CLLocaleIdentifier(language, CLLanguageRegion(language));
    NSArray *files = @[ @[ @"/Library/Preferences/.GlobalPreferences.plist", globals ],
                        @[ @"/Library/Preferences/org.clokeos.input.plist", @{ @"Layouts": layouts, @"Current": current } ] ];
    for (NSArray *file in files) {
        NSData *xml = [NSPropertyListSerialization dataWithPropertyList:file[1] format:NSPropertyListXMLFormat_v1_0 options:0 error:NULL];

        if (xml == nil)
            return;
        [argv addObject:file[0]];
        [argv addObject:[[[NSString alloc] initWithData:xml encoding:NSUTF8StringEncoding] autorelease]];
    }
    [self admin:argv done:^(BOOL ok) { [self setNeedsDisplay:YES]; }];
}

#pragma mark Tastaturen

- (CGFloat)drawLayoutsAt:(CGFloat)y
{
    NSArray *used = CLKeyboardLayouts();
    NSString *current = CLKeyboardCurrent(), *language = pageLanguage();
    BOOL several = [used count] > 1;
    NSMutableArray *rows = [NSMutableArray array];

    for (NSString *ident in used) {
        NSMutableArray *actions = [NSMutableArray array];
        NSMutableArray *rest = [[used mutableCopy] autorelease];

        [rest removeObject:ident];
        if (several && ![ident isEqualToString:current])
            [actions addObject:action(T(@"Use"), NO, ^{ CLKeyboardSet(used, ident); [self setNeedsDisplay:YES]; })];
        if (several)
            [actions addObject:action(T(@"Remove"), NO, ^{ CLKeyboardSet(rest, current); [self setNeedsDisplay:YES]; })];
        [rows addObject:[self itemRow:CLKeyboardName(ident, language) sub:several && [ident isEqualToString:current] ? T(@"Active") : nil icon:nil actions:actions]];
    }
    [rows addObject:[self menuRow:T(@"Add a keyboard") sub:nil title:T(@"Choose") menu:^NSMenu *{
        NSMutableArray *all = [NSMutableArray array];

        for (NSString *ident in CLKeyboards())
            if (![used containsObject:ident])
                [all addObject:action(CLKeyboardName(ident, language), NO, ^{ CLKeyboardSet([used arrayByAddingObject:ident], current); [self setNeedsDisplay:YES]; })];
        [all sortUsingComparator:^NSComparisonResult(NSArray *a, NSArray *b) {
            return [a[0] compare:b[0] options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch];
        }];
        return [self menu:T(@"Add a keyboard") entries:all];
    }]];
    if (several)
        [rows addObject:[self switchRow:T(@"Show in the menu bar") sub:T(@"Control-Space switches to the next keyboard.")
                                     on:shownInBar() toggle:^(BOOL on) {
            CFPreferencesSetAppValue(CFSTR("ShowInput"), on ? kCFBooleanTrue : kCFBooleanFalse, CFSTR("org.puredarwin.MenuBar"));
            CFPreferencesAppSynchronize(CFSTR("org.puredarwin.MenuBar"));
            [[NSDistributedNotificationCenter defaultCenter] postNotificationName:@"org.clokeos.MenuBarChanged" object:nil userInfo:nil deliverImmediately:YES];
        }]];
    return [self card:rows at:y];
}

static BOOL shownInBar(void)
{
    id value = [(id)CFPreferencesCopyAppValue(CFSTR("ShowInput"), CFSTR("org.puredarwin.MenuBar")) autorelease];

    return value == nil || [value boolValue];
}

@end

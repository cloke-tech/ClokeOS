// CLRegion.m - ClokeOS: siehe CLRegion.h; ohne und mit ARC übersetzbar

#import "CLRegion.h"
#include <unistd.h>
#import "cl_keyboards.h"
#import <notify.h>
#import <objc/runtime.h>

#if __has_feature(objc_arc)
#define KEEP(x) (x)
#define LATER(x) (x)
#define TAKE(x) (__bridge_transfer id)(x)
#define CF(type, x) (__bridge type)(x)
#else
#define KEEP(x) [(x) retain]
#define LATER(x) [(x) autorelease]
#define TAKE(x) [(id)(x) autorelease]
#define CF(type, x) (type)(x)
#endif

#if defined(__arm64__)
// Die Foundation der arm64-Basis (PureDarwin 26.5) kennt displayNameForKey:value: noch nicht, neuere Stände bringen es mit:
// nur ergänzen, wo es fehlt
static id displayName(id self, SEL _cmd, id key, id value)
{
    CFStringRef name = value ? CFLocaleCopyDisplayNameForPropertyValue(CF(CFLocaleRef, self), CF(CFStringRef, key), CF(CFStringRef, value)) : NULL;

    return name ? TAKE(name) : nil;
}

__attribute__((constructor)) static void addDisplayName(void)
{
    class_addMethod([NSLocale class], @selector(displayNameForKey:value:), (IMP)displayName, "@@:@@");
}
#endif

NSString *CLDecimalMark(void)
{
    static NSString *mark;

    if (mark == nil)
        mark = [([[NSLocale currentLocale] objectForKey:NSLocaleDecimalSeparator] ?: @".") copy];
    return mark;
}

NSString *CLDecimal(NSString *number)
{
    NSString *mark = CLDecimalMark();

    return [mark isEqualToString:@"."] ? number : [number stringByReplacingOccurrencesOfString:@"." withString:mark];
}

NSString *const CLKeyboardChanged = @"org.clokeos.KeyboardChanged";

static const struct { const char *ident, *name, *region; } languages[] = {
    { "en", "English", "US" }, { "de", "Deutsch", "DE" }, { "fr", "Français", "FR" }, { "es", "Español", "ES" }, { "it", "Italiano", "IT" },
    { "pt-BR", "Português (Brasil)", "BR" }, { "nl", "Nederlands", "NL" }, { "pl", "Polski", "PL" }, { "sv", "Svenska", "SE" },
    { "tr", "Türkçe", "TR" }, { "ru", "Русский", "RU" }, { "uk", "Українська", "UA" }, { "ja", "日本語", "JP" }, { "zh-Hans", "简体中文", "CN" },
};
#define LANGUAGE_COUNT (sizeof(languages) / sizeof(languages[0]))

static int languageIndex(NSString *ident)
{
    for (int i = 0; i < (int)LANGUAGE_COUNT; i++)
        if ([ident isEqualToString:[NSString stringWithUTF8String:languages[i].ident]])
            return i;
    return -1;
}

NSArray *CLLanguages(void)
{
    static NSArray *known;
    NSMutableArray *all;

    if (known != nil)
        return known;
    // welche mitgeliefert sind, sagt das Glas-Thema: es trägt eine Tabelle je Sprache
    all = [NSMutableArray array];
    for (size_t i = 0; i < LANGUAGE_COUNT; i++) {
        NSString *ident = [NSString stringWithUTF8String:languages[i].ident];
        NSString *path = [NSString stringWithFormat:@"/System/Library/Themes/Default.theme/Languages/%@", ident];

        if (i == 0 || [[NSFileManager defaultManager] fileExistsAtPath:path])
            [all addObject:ident];
    }
    known = KEEP([all copy]);
    return known;
}

NSString *CLLanguageName(NSString *ident)
{
    int i = languageIndex(ident);
    return i < 0 ? ident : [NSString stringWithUTF8String:languages[i].name];
}

NSString *CLLanguageRegion(NSString *ident)
{
    int i = languageIndex(ident);
    return i < 0 ? @"US" : [NSString stringWithUTF8String:languages[i].region];
}

NSString *CLLanguageMatch(NSArray *wanted)
{
    if ([wanted isKindOfClass:[NSArray class]])
        for (NSString *w in wanted) {
            if (![w isKindOfClass:[NSString class]])
                continue;
            for (int whole = 1; whole >= 0; whole--)
                for (NSString *l in CLLanguages())
                    if (whole ? [w isEqualToString:l] || [w hasPrefix:[l stringByAppendingString:@"-"]] || [w hasPrefix:[l stringByAppendingString:@"_"]]
                              : [[w substringToIndex:MIN([w length], 2u)] isEqualToString:[l substringToIndex:2]])
                        return l;
        }
    return @"en";
}

NSString *CLLocaleIdentifier(NSString *language, NSString *region)
{
    NSArray *parts = [language componentsSeparatedByString:@"-"];
    NSString *base = parts[0];

    // eine Schrift gehört zur Kennung (zh-Hans), eine Region nicht (pt-BR)
    if ([parts count] > 1 && [parts[1] length] == 4)
        base = [NSString stringWithFormat:@"%@-%@", base, parts[1]];
    return [NSString stringWithFormat:@"%@_%@", base, region];
}

NSString *CLLocaleRegion(NSString *locale)
{
    NSString *last = [[[locale componentsSeparatedByString:@"@"] objectAtIndex:0] componentsSeparatedByString:@"_"].lastObject;
    return [last length] == 2 && ![last isEqualToString:locale] ? last : nil;
}

static NSLocale *localeFor(NSString *language)
{
    // PDs Foundation hat +localeWithLocaleIdentifier: nicht
    return LATER([[NSLocale alloc] initWithLocaleIdentifier:CLLocaleIdentifier(language ?: @"en", CLLanguageRegion(language))]);
}

NSString *CLRegionName(NSString *region, NSString *language)
{
    return [localeFor(language) displayNameForKey:NSLocaleCountryCode value:region] ?: region;
}

static NSDictionary *zonesByRegion(void)
{
    static NSDictionary *zones;
    NSMutableDictionary *all;

    if (zones != nil)
        return zones;
    all = [NSMutableDictionary dictionary];
    for (NSString *line in [[NSString stringWithContentsOfFile:@"/usr/share/zoneinfo/zone.tab" encoding:NSUTF8StringEncoding error:NULL] componentsSeparatedByString:@"\n"]) {
        NSArray *f = [line componentsSeparatedByString:@"\t"];

        if ([f count] < 3 || [line hasPrefix:@"#"])
            continue;
        if (all[f[0]] == nil)
            all[f[0]] = [NSMutableArray array];
        [all[f[0]] addObject:f[2]];
    }
    zones = KEEP(all);
    return zones;
}

void CLLanguageSet(NSString *language, NSString *region)
{
    CFPreferencesSetValue(CFSTR("AppleLanguages"), (__bridge CFArrayRef)@[ language ], kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    CFPreferencesSetValue(CFSTR("AppleLocale"), (__bridge CFStringRef)CLLocaleIdentifier(language, region), kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
}

void CLRelaunch(void)
{
    const char *path = [[[NSBundle mainBundle] executablePath] fileSystemRepresentation];
    char *const argv[] = { (char *)path, NULL };

    // offene Verbindungen überleben execve; der Compositor soll das alte Fenster aber schließen
    for (int fd = getdtablesize() - 1; fd > 2; fd--)
        close(fd);
    execv(path, argv);
    _exit(1);
}

NSArray *CLRegions(NSString *language)
{
    NSLocale *locale = localeFor(language);
    NSMutableArray *all = [NSMutableArray array];

    for (NSString *code in zonesByRegion()) {
        NSString *name = [locale displayNameForKey:NSLocaleCountryCode value:code];

        if (name != nil && ![name isEqualToString:code])
            [all addObject:@[ code, name ]];
    }
    [all sortUsingComparator:^NSComparisonResult(NSArray *a, NSArray *b) {
        return [a[1] compare:b[1] options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch];
    }];
    return all;
}

NSArray *CLZones(NSString *region)
{
    // zone.tab nennt die wichtigste Zone fast immer zuerst, hier nicht
    NSDictionary *main = @{ @"RU": @"Europe/Moscow", @"BR": @"America/Sao_Paulo", @"AU": @"Australia/Sydney", @"CA": @"America/Toronto", @"MX": @"America/Mexico_City",
                            @"KZ": @"Asia/Almaty", @"CD": @"Africa/Kinshasa", @"ID": @"Asia/Jakarta", @"UA": @"Europe/Kyiv" };
    NSArray *all = zonesByRegion()[region] ?: @[];
    NSString *first = main[region];

    if (first == nil || ![all containsObject:first])
        return all;
    NSMutableArray *sorted = [NSMutableArray arrayWithObject:first];
    for (NSString *z in all)
        if (![z isEqualToString:first])
            [sorted addObject:z];
    return sorted;
}

NSString *CLZoneCity(NSString *zone)
{
    return [[zone lastPathComponent] stringByReplacingOccurrencesOfString:@"_" withString:@" "];
}

#pragma mark Tastaturen

static const struct cl_keyboard *keyboard(NSString *ident)
{
    return [ident isKindOfClass:[NSString class]] ? cl_keyboard_with_id([ident UTF8String]) : NULL;
}

NSArray *CLKeyboards(void)
{
    NSMutableArray *all = [NSMutableArray array];

    for (int i = 0; i < CL_KEYBOARD_COUNT; i++)
        [all addObject:[NSString stringWithUTF8String:cl_keyboards[i].id]];
    return all;
}

NSString *CLKeyboardName(NSString *ident, NSString *language)
{
    const struct cl_keyboard *k = keyboard(ident), *first = k;
    NSString *name;

    if (k == NULL)
        return ident;
    for (int i = CL_KEYBOARD_COUNT - 1; i >= 0; i--)
        if (strncmp(cl_keyboards[i].locale, k->locale, 2) == 0)
            first = &cl_keyboards[i];
    // die erste Tastatur einer Sprache heißt wie die Sprache, andere Länder stehen dahinter; Englisch immer mit Land
    if (strcmp(first->locale, k->locale) == 0 && strncmp(k->locale, "en", 2) != 0)
        name = [localeFor(language) displayNameForKey:NSLocaleLanguageCode value:LATER([[NSString alloc] initWithBytes:k->locale length:2 encoding:NSUTF8StringEncoding])];
    else
        name = [localeFor(language) displayNameForKey:NSLocaleIdentifier value:[NSString stringWithUTF8String:k->locale]];
    if ([name length] == 0)
        name = ident;
    name = [[[name substringToIndex:1] uppercaseString] stringByAppendingString:[name substringFromIndex:1]];
    return k->addition[0] ? [NSString stringWithFormat:@"%@ – %s", name, k->addition] : name;
}

NSString *CLKeyboardMark(NSString *ident)
{
    const struct cl_keyboard *k = keyboard(ident);
    return k == NULL ? @"" : [NSString stringWithUTF8String:k->mark];
}

NSString *CLKeyboardSuggestion(NSString *language, NSString *region)
{
    return [NSString stringWithUTF8String:cl_keyboard_suggest([language ?: @"en" UTF8String], [region ?: @"US" UTF8String])->id];
}

static id inputValue(CFStringRef key)
{
    return TAKE(CFPreferencesCopyAppValue(key, CFSTR(CL_KEYBOARD_DOMAIN)));
}

NSArray *CLKeyboardLayouts(void)
{
    NSMutableArray *all = [NSMutableArray array];
    NSArray *saved;

    CFPreferencesAppSynchronize(CFSTR(CL_KEYBOARD_DOMAIN));
    saved = inputValue(CFSTR("Layouts"));
    if ([saved isKindOfClass:[NSArray class]])
        for (NSString *ident in saved)
            if (keyboard(ident) != NULL && ![all containsObject:ident])
                [all addObject:ident];
    if ([all count] == 0)
        [all addObject:keyboard(inputValue(CFSTR("Current"))) != NULL ? inputValue(CFSTR("Current")) : @"US"];
    return all;
}

NSString *CLKeyboardCurrent(void)
{
    NSArray *all = CLKeyboardLayouts();
    NSString *current = inputValue(CFSTR("Current"));

    return keyboard(current) != NULL && [all containsObject:current] ? current : all[0];
}

NSString *CLKeyboardLatin(NSString *ident)
{
    return keyboard(ident) != NULL && keyboard(ident)->latin ? ident : @"US";
}

void CLKeyboardAnnounce(NSString *ident, BOOL several)
{
    static int token = -1;      // bleibt offen, sonst vergisst notifyd den Zustand

    if (keyboard(ident) == NULL || (token < 0 && notify_register_check(CL_KEYBOARD_NOTIFY, &token) != 0))
        return;
    notify_set_state(token, (cl_keyboard_hash([ident UTF8String]) & ~1ull) | (several != NO));
    notify_post(CL_KEYBOARD_NOTIFY);
}

void CLKeyboardSet(NSArray *layouts, NSString *current)
{
    if ([layouts count] == 0)
        return;
    if (![layouts containsObject:current])
        current = layouts[0];
    CFPreferencesSetAppValue(CFSTR("Layouts"), (__bridge CFArrayRef)layouts, CFSTR(CL_KEYBOARD_DOMAIN));
    CFPreferencesSetAppValue(CFSTR("Current"), (__bridge CFStringRef)current, CFSTR(CL_KEYBOARD_DOMAIN));
    CFPreferencesAppSynchronize(CFSTR(CL_KEYBOARD_DOMAIN));
    CLKeyboardAnnounce(current, [layouts count] > 1);
    [[NSDistributedNotificationCenter defaultCenter] postNotificationName:CLKeyboardChanged object:nil userInfo:nil deliverImmediately:YES];
}

void CLKeyboardNext(void)
{
    NSArray *all = CLKeyboardLayouts();
    NSUInteger i = [all indexOfObject:CLKeyboardCurrent()];

    if ([all count] > 1)
        CLKeyboardSet(all, all[(i + 1) % [all count]]);
}

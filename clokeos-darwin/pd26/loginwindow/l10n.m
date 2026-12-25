// l10n.m - ClokeOS: Übersetzungen für loginwindow (siehe l10n.h)

#import "l10n.h"

#import "CLRegion.h"

static NSString *current, *place;       // place: Region, wenn sie feststeht (CLSetLocale), sonst die des Systems
static NSDictionary *table;

NSString *CLLanguage(void)
{
    if (current == nil) {
        NSDictionary *g = [NSDictionary dictionaryWithContentsOfFile:@"/Library/Preferences/.GlobalPreferences.plist"];
        CLSetLanguage(CLLanguageMatch(g[@"AppleLanguages"]));
    }
    return current;
}

void CLSetLanguage(NSString *code)
{
    NSString *path = [NSString stringWithFormat:@"%@/%@.lproj/Localizable.strings", [[NSBundle mainBundle] resourcePath], code];

    code = [code copy];     // kann current selbst sein
    [current release];
    current = code;
    [place release];
    place = nil;
    [table release];
    table = [[NSDictionary alloc] initWithContentsOfFile:path];
}

void CLSetLocale(NSString *code, NSString *region)
{
    CLSetLanguage(code);
    place = [region copy];
}

NSLocale *CLLocale(void)
{
    if (place != nil)
        return [[[NSLocale alloc] initWithLocaleIdentifier:CLLocaleIdentifier(CLLanguage(), place)] autorelease];

    // die Region des Systems, solange die Sprache dieselbe ist; PDs Foundation hat +localeWithLocaleIdentifier: nicht
    NSDictionary *g = [NSDictionary dictionaryWithContentsOfFile:@"/Library/Preferences/.GlobalPreferences.plist"];
    NSString *lang = CLLanguage(), *region = CLLocaleRegion(g[@"AppleLocale"]);

    if (region == nil || ![CLLanguageMatch(g[@"AppleLanguages"]) isEqualToString:lang])
        region = CLLanguageRegion(lang);
    return [[[NSLocale alloc] initWithLocaleIdentifier:CLLocaleIdentifier(lang, region)] autorelease];
}

NSString *CLL(NSString *english)
{
    CLLanguage();
    return table[english] ?: english;
}

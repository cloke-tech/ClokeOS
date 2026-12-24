// l10n.m - ClokeOS: Übersetzungen für loginwindow (siehe l10n.h)

#import "l10n.h"

#import "CLRegion.h"

static NSString *current;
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

    [current release];
    current = [code copy];
    [table release];
    table = [[NSDictionary alloc] initWithContentsOfFile:path];
}

NSLocale *CLLocale(void)
{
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

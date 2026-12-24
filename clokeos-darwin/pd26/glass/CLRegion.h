// CLRegion.h - ClokeOS: Sprachen, Regionen, Zeitzonen und Tastaturen, für Einrichtung, Installation, Einstellungen und Menüleiste
// Eine Sprache gibt es, wenn l10n/<kennung>.strings dazugehört. Die Namen von Regionen und Tastaturen kommen vom System (ICU).
#import <Foundation/Foundation.h>

#ifdef __cplusplus
extern "C" {
#endif
NSArray *CLLanguages(void);                                 // Kennungen ("en", "de", "pt-BR" …) in der Reihenfolge der Auswahl
NSString *CLLanguageName(NSString *ident);                  // in ihrer eigenen Sprache
NSString *CLLanguageRegion(NSString *ident);                // die übliche Region ("de" -> "DE")
NSString *CLLanguageMatch(NSArray *wanted);                 // die erste gewünschte Sprache, die es gibt, sonst "en"
NSString *CLLocaleIdentifier(NSString *language, NSString *region);  // "de" und "AT" -> "de_AT"
NSString *CLLocaleRegion(NSString *locale);                 // "de_AT" -> "AT", sonst nil
NSArray *CLRegions(NSString *language);                     // @[ @[ Kürzel, Name ], … ] nach Namen sortiert
NSString *CLRegionName(NSString *region, NSString *language);
NSArray *CLZones(NSString *region);                         // Zeitzonen der Region, die wichtigste zuerst
NSString *CLZoneCity(NSString *zone);                       // "America/Los_Angeles" -> "Los Angeles"

extern NSString *const CLKeyboardChanged;                   // verteilte Nachricht nach jeder Wahl
NSArray *CLKeyboards(void);                                 // Kennungen aller Layouts (cl_keyboards.h)
NSString *CLKeyboardName(NSString *ident, NSString *language);
NSString *CLKeyboardMark(NSString *ident);                  // zwei Buchstaben für die Menüleiste
NSString *CLKeyboardSuggestion(NSString *language, NSString *region);
NSArray *CLKeyboardLayouts(void);                           // was die Person benutzt, mindestens eines
NSString *CLKeyboardCurrent(void);
void CLKeyboardSet(NSArray *layouts, NSString *current);    // sichern und überall gelten lassen
void CLKeyboardAnnounce(NSString *ident);                   // nur dem Compositor sagen
void CLKeyboardNext(void);                                  // das nächste der benutzten
#ifdef __cplusplus
}
#endif

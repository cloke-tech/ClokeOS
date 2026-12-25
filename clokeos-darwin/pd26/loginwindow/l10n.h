// l10n.h - ClokeOS: Texte des Anmeldefensters und des Einrichtungsassistenten in allen Sprachen (Tabellen aus pd26/l10n)
// Die Sprache ist die des Systems (/Library/Preferences/.GlobalPreferences.plist, AppleLanguages), die der
// Assistent schreibt; während der Einrichtung gilt die gerade gewählte.

#import <Foundation/Foundation.h>

NSString *CLLanguage(void);            // Kennung wie in CLLanguages()
void CLSetLocale(NSString *code, NSString *region);   // dazu die Region
void CLSetLanguage(NSString *code);    // nur für diesen Prozess (Assistent), schreibt nichts
NSString *CLL(NSString *english);      // übersetzt, sonst das Englische
NSLocale *CLLocale(void);

#undef NSLocalizedString
#define NSLocalizedString(key, comment) CLL(key)

// l10n.h - ClokeOS: Texte des Anmeldefensters und des Einrichtungsassistenten auf Englisch und Deutsch
// Die Sprache ist die des Systems (/Library/Preferences/.GlobalPreferences.plist, AppleLanguages), die der
// Assistent schreibt; während der Einrichtung gilt die gerade gewählte.

#import <Foundation/Foundation.h>

NSString *CLLanguage(void);            // "en" oder "de"
void CLSetLanguage(NSString *code);    // nur für diesen Prozess (Assistent), schreibt nichts
NSString *CLL(NSString *english);      // übersetzt, sonst das Englische
NSLocale *CLLocale(void);

#undef NSLocalizedString
#define NSLocalizedString(key, comment) CLL(key)

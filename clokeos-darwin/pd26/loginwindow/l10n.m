// l10n.m - ClokeOS: Übersetzungen für loginwindow (siehe l10n.h)

#import "l10n.h"

static NSString *current;

NSString *CLLanguage(void)
{
    if (current == nil) {
        NSDictionary *g = [NSDictionary dictionaryWithContentsOfFile:@"/Library/Preferences/.GlobalPreferences.plist"];
        NSArray *langs = g[@"AppleLanguages"];
        NSString *first = [langs isKindOfClass:[NSArray class]] && [langs count] ? langs[0] : @"en";

        current = [[first hasPrefix:@"de"] ? @"de" : @"en" retain];
    }
    return current;
}

void CLSetLanguage(NSString *code)
{
    [current release];
    current = [code copy];
}

NSLocale *CLLocale(void)
{
    // PDs Foundation hat +localeWithLocaleIdentifier: nicht, nur -initWithLocaleIdentifier:
    return [[[NSLocale alloc] initWithLocaleIdentifier:[CLLanguage() isEqualToString:@"de"] ? @"de_DE" : @"en_US"] autorelease];
}

NSString *CLL(NSString *english)
{
    static NSDictionary *de;

    if (![CLLanguage() isEqualToString:@"de"])
        return english;
    if (de == nil)
        de = [@{
            // Anmeldung
            @"Too many attempts. Try again in %d s.": @"Zu viele Versuche. Erneut versuchen in %d s.",
            @"No accounts yet": @"Noch keine Benutzer",
            @"Enter Password": @"Passwort eingeben",
            @"Restart": @"Neustart",
            @"Shut Down": @"Ausschalten",
            @"The session couldn't start.": @"Die Sitzung konnte nicht starten.",
            @"Incorrect password. It's the one you chose for %@.": @"Falsches Passwort. Es ist das, das du für %@ gewählt hast.",
            @"Incorrect password": @"Falsches Passwort",
            @"That isn't available right now.": @"Das geht gerade nicht.",
            @"Installing the Update": @"Update wird installiert",
            @"The computer restarts by itself when it's done. Don't turn it off.": @"Der Computer startet danach von selbst neu. Schalte ihn nicht aus.",
            // Einrichtung
            @"Get Started": @"Los geht's",
            @"Continue": @"Weiter",
            @"Back": @"Zurück",
            @"Select Your Language": @"Wähle deine Sprache",
            @"ClokeOS, the login window and the apps use this language. You can change it later in System Settings.":
                @"ClokeOS, das Anmeldefenster und die Apps verwenden diese Sprache. Du kannst sie später in den Systemeinstellungen ändern.",
            @"Select Your Country or Region": @"Wähle dein Land oder deine Region",
            @"Sets the time zone of this computer.": @"Legt die Zeitzone dieses Computers fest.",
            @"Create a Computer Account": @"Computer-Account erstellen",
            @"Fill out the following information to create your computer account. Without a password, pressing Return logs you in.":
                @"Gib folgende Informationen ein, um deinen Computer-Account zu erstellen. Ohne Passwort meldet dich der Zeilenschalter an.",
            @"Full Name": @"Vollständiger Name",
            @"Account Name": @"Accountname",
            @"Password": @"Passwort",
            @"Verify": @"Bestätigen",
            @"The account name is the name of your home folder and cannot be changed later.":
                @"Der Accountname ist der Name deines Benutzerordners und kann später nicht geändert werden.",
            @"The passwords don't match.": @"Die Passwörter stimmen nicht überein.",
            @"The account name may contain only lowercase letters, digits, '-', '_' and '.'.":
                @"Der Accountname darf nur Kleinbuchstaben, Ziffern, „-“, „_“ und „.“ enthalten.",
            @"This account name is already taken.": @"Dieser Accountname ist schon vergeben.",
            @"The account couldn't be created.": @"Der Account konnte nicht erstellt werden.",
            @"Choose Your Look": @"Wähle dein Erscheinungsbild",
            @"Select an appearance. You can change it later in System Settings or in Control Center.":
                @"Wähle ein Erscheinungsbild. Du kannst es später in den Systemeinstellungen oder im Kontrollzentrum ändern.",
            @"Light": @"Hell",
            @"Dark": @"Dunkel",
            @"Auto": @"Automatisch",
            @"Start Using ClokeOS": @"ClokeOS verwenden",
            // Regionen
            @"United States (Eastern)": @"USA (Osten)",
            @"United States (Central)": @"USA (Mitte)",
            @"United States (Pacific)": @"USA (Pazifik)",
            @"United Kingdom": @"Vereinigtes Königreich",
            @"Germany": @"Deutschland",
            @"Austria": @"Österreich",
            @"Switzerland": @"Schweiz",
            @"France": @"Frankreich",
            @"Spain": @"Spanien",
            @"Italy": @"Italien",
            @"Netherlands": @"Niederlande",
            @"Japan": @"Japan",
        } retain];
    return de[english] ?: english;
}

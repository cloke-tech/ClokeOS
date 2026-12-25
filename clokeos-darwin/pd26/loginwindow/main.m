// main.m - loginwindow: the login screen, then the person's session as that person
// Copyright (c) 2026 The PureDarwin Project, SPDX-License-Identifier: MPL-2.0 OR BSD-2-Clause

// runs as root on the system compositor and starts the session in a child that has become the user

#import <AppKit/AppKit.h>
#include "pdaccounts.h"
// ClokeOS: Texte auf Englisch und Deutsch, Einrichtungsassistent beim ersten Start
#import "l10n.h"
#include "cl_keyboards.h"
#import "CLSymbols.h"
#import "Battery.h"
#include "pdwifi.h"
#import "setup.h"
#include "fp_client.h"
// privat in SystemConfiguration (PD hat das Symbol), im SDK nicht deklariert
extern Boolean SCDynamicStoreSetConsoleUser(void *store, const char *user, uid_t uid, gid_t gid);
#include <IOKit/IOKitLib.h>
#include <dispatch/dispatch.h>
#include <dlfcn.h>
#include <execinfo.h>
#include <sys/ucontext.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <fcntl.h>
#include <grp.h>
#include <math.h>
#include <pwd.h>
#include <signal.h>
#include <spawn.h>
#include <sys/proc.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <sys/wait.h>
#include <unistd.h>

#define LOGIN_PREFS @"/Library/Preferences/org.puredarwin.loginwindow.plist"
#define USER_SESSION "/usr/libexec/pd-user-session"
// macOS's own key for the account that logs in at startup
#define AUTOLOGIN_PREFS @"/Library/Preferences/com.apple.loginwindow.plist"
// once a boot, launchd empties /var/run
#define AUTOLOGIN_DONE "/var/run/org.puredarwin.loginwindow.autologin"
// macOS's mark that the first boot's setup is finished
#define SETUP_DONE "/var/db/.AppleSetupDone"
// the running session: who, its setsid and its mark
#define SESSION_FILE "/var/run/org.puredarwin.loginwindow.session"
#define SESSION_KEY "PD_LOGIN_SESSION="
// the menu bar's Restart and Shut Down: posted with the session key's number as state, so only the
// person at the console, whose processes carry the key, can ask
#define POWER_RESTART_NOTIFY "org.puredarwin.loginwindow.restart"
#define POWER_SHUTDOWN_NOTIFY "org.puredarwin.loginwindow.shutdown"
#define POWER_RECOVERY_NOTIFY "org.clokeos.loginwindow.recovery"   // ClokeOS: Neustart in die Recovery
#define RECOVERY_FILE "/var/db/.ClokeOSRecovery"

// Sperren (ClokeOS): PureDarwin kennt nur An- und Abmelden. Gesperrt läuft die Sitzung weiter, dieses Fenster legt sich mit nur
// der angemeldeten Person darüber, und der Compositor zeigt und bedient nichts anderes mehr, solange LOCK_FILE unsere
// Prozessnummer nennt (compositor/neuswc/libswc/shield.c). Sperren darf jeder, entsperren nur das richtige Passwort
uint32_t notify_post(const char *name);
void CLQuietAgent(void);    // glass/CLAgent.m
#define LOCK_FILE "/var/run/clokeos-lock"
#define LOCK_NOTIFY "org.clokeos.lock"
#define SHIELD_NOTIFY "org.clokeos.shield"
#define DARK_FILE "/var/run/clokeos-dark"      // cloke-powerd: der Bildschirm ist aus
#define POWER_STATE_NOTIFY "org.clokeos.powerstate"
uint32_t notify_register_dispatch(const char *name, int *out_token, dispatch_queue_t queue, void (^handler)(int token));
uint32_t notify_get_state(int token, uint64_t *state64);

extern char **environ;

// ClokeOS: wer am Bildschirm sitzt, für den Kern (unter macOS macht das der WindowServer). Ohne den Eintrag IOConsoleUsers darf kein
// Programm der Person ein HID-Gerät öffnen, Spiele fänden also keinen Gamepad (docs/pd26.md, "Gamepad notes").
// Tastaturen bleiben zu: der Kern gibt ihre Eingaben nur an den Prozess in kCGSSessionSecureInputPID, und das ist loginwindow.
static void setConsoleUser(const char *user, uid_t uid, gid_t gid)
{
    NSArray *users = @[];
    io_service_t res = IOServiceGetMatchingService(kIOMasterPortDefault, IOServiceMatching("IOResources"));

    SCDynamicStoreSetConsoleUser(NULL, user, uid, gid);
    if (user != NULL)
        users = @[ @{ @"kCGSSessionUserNameKey" : [NSString stringWithUTF8String:user], @"kCGSSessionUserIDKey" : @(uid),
                      @"kCGSSessionGroupIDKey" : @(gid), @"kCGSSessionOnConsoleKey" : @YES, @"kCGSessionLoginDoneKey" : @YES,
                      @"kCGSSessionSecureInputPID" : @(getpid()) } ];
    if (res == IO_OBJECT_NULL)
        return;
    kern_return_t kr = IORegistryEntrySetCFProperty(res, CFSTR("IOConsoleUsers"), (CFArrayRef)users);
    if (kr != KERN_SUCCESS)
        fprintf(stderr, "loginwindow: IOConsoleUsers: 0x%x\n", kr);
    IOObjectRelease(res);
}

static NSColor *rgba(int r, int g, int b, CGFloat a)
{
    return [NSColor colorWithCalibratedRed:r / 255.0 green:g / 255.0 blue:b / 255.0 alpha:a];
}

static NSColor *white(CGFloat a)
{
    return [NSColor colorWithCalibratedWhite:1 alpha:a];
}

static NSFont *font(NSString *name, CGFloat size)
{
    return [NSFont fontWithName:name size:size] ?: [NSFont systemFontOfSize:size];
}

// the shadow the demo puts under all text on the picture, 0 1px 3px at 25%
static NSShadow *textShadow(CGFloat blur, CGFloat alpha)
{
    NSShadow *s = [[[NSShadow alloc] init] autorelease];

    [s setShadowOffset:NSMakeSize(0, -1)];
    [s setShadowBlurRadius:blur];
    [s setShadowColor:[NSColor colorWithCalibratedWhite:0 alpha:alpha]];
    return s;
}

// macOS's AppleAccentColor numbers, the demo's swatches, blue by default
static NSColor *accentColor(id value)
{
    static const struct { int value; int r, g, b; } accents[] = {
        { 4, 0x2f, 0x6f, 0xdb }, { 5, 0x7c, 0x5c, 0xff }, { 6, 0xe0, 0x45, 0x7b }, { 0, 0xe5, 0x48, 0x3f },
        { 1, 0xf0, 0x8a, 0x24 }, { 2, 0xf2, 0xc2, 0x30 }, { 3, 0x4c, 0xae, 0x4f }, { -1, 0x8c, 0x8c, 0x8c },
    };
    int v;

    // ClokeOS: ohne Wahl in den Einstellungen das Lila von ClokeOS
    if (value == nil)
        return rgba(0x7c, 0x5c, 0xff, 1);
    v = [value intValue];

    for (unsigned i = 0; i < sizeof(accents) / sizeof(accents[0]); i++) {
        if (accents[i].value == v)
            return rgba(accents[i].r, accents[i].g, accents[i].b, 1);
    }
    return rgba(0x2f, 0x6f, 0xdb, 1);
}

static NSString *initials(NSString *name)
{
    NSArray *words = [[name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]
                      componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    NSMutableArray *parts = [NSMutableArray array];
    NSString *first, *last;

    for (NSString *w in words) {
        if ([w length] > 0)
            [parts addObject:w];
    }
    if ([parts count] == 0)
        return @"?";
    first = [[parts[0] substringToIndex:1] uppercaseString];
    if ([parts count] == 1)
        return first;
    last = [[[parts lastObject] substringToIndex:1] uppercaseString];
    return [first stringByAppendingString:last];
}

// one account as the screen needs it
@interface Person : NSObject {
@public
    NSString *account, *realName, *home, *picture, *shell;
    uid_t uid;
    gid_t gid;
}
@end

@implementation Person
- (void)dealloc
{
    [account release];
    [realName release];
    [home release];
    [picture release];
    [shell release];
    [super dealloc];
}
@end

static NSString *attr(CFDictionaryRef rec, const char *key)
{
    char buf[1024];

    return pda_attr(rec, key, buf, sizeof(buf)) ? [NSString stringWithUTF8String:buf] : nil;
}

static NSArray *loadPeople(void)
{
    CFArrayRef names = pda_copy_user_names();
    NSMutableArray *people = [NSMutableArray array];

    for (CFIndex i = 0; i < CFArrayGetCount(names); i++) {
        char name[256];
        CFMutableDictionaryRef rec;
        Person *p;

        if (!CFStringGetCString(CFArrayGetValueAtIndex(names, i), name, sizeof(name), kCFStringEncodingUTF8))
            continue;
        rec = pda_copy_user(name);
        if (rec == NULL)
            continue;
        p = [[[Person alloc] init] autorelease];
        p->account = [[NSString alloc] initWithUTF8String:name];
        p->realName = [attr(rec, "realname") ?: p->account copy];
        p->home = [attr(rec, "home") ?: [@"/Users" stringByAppendingPathComponent:p->account] copy];
        p->picture = [attr(rec, "picture") copy];
        p->shell = [attr(rec, "shell") ?: @"/bin/zsh" copy];
        p->uid = (uid_t)[attr(rec, "uid") intValue];
        p->gid = attr(rec, "gid") ? (gid_t)[attr(rec, "gid") intValue] : PDA_STAFF_GID;
        CFRelease(rec);
        if (p->uid >= PDA_FIRST_UID)
            [people addObject:p];
    }
    CFRelease(names);
    return people;
}

// a person's own preference file, read straight from their home since loginwindow runs before them
static id personPref(Person *p, NSString *domain, NSString *key)
{
    NSString *path = [NSString stringWithFormat:@"%@/Library/Preferences/%@.plist", p ? p->home : @"/var/root", domain];
    NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:path];

    return prefs[key];
}

// Bedienelemente des Anmeldefensters; HitFace + i ist die Person i
typedef enum { HitNone, HitSubmit, HitRestart, HitShutDown, HitField, HitInput, HitFace = 100 } Hit;

// Fortschritt eines Updates, das beim Start eingespielt wird (clokeos-update boot), in Prozent
#define UPDATE_STATUS "/var/run/clokeos-update"
#define UPDATE_MARK "/var/tmp/clokeos-update/apply"
#define UPDATE_NAMES "/var/tmp/clokeos-update/names"
#define FACES 5   // so viele Personen stehen höchstens nebeneinander

@interface LoginView : NSView {
@public
    NSArray *_people;
    BOOL _locked;
    NSUInteger _current;
    NSMutableString *_password;
    NSString *_hint;
    BOOL _hintBad, _busy, _dark;
    NSInteger _tries;
    NSDate *_lockedUntil;
    CLBackdrop *_backdrop;
    NSColor *_accent;
    BOOL _clock24;
    CGFloat _shake, _fade, _spin;
    NSTimer *_animation, *_tick;
    NSDate *_shakeStart, *_fadeStart;
    NSRect _submitRect, _fieldRect, _powerRects[2], _faceRects[FACES], _personRect;
    int _faces[FACES], _faceCount;
    int _hover, _down, _key;    // Element unter dem Zeiger, gedrückt, mit Tab erreicht
    BOOL _inside;
    int _update;                // Prozent, solange ein Update eingespielt wird, sonst -1
    NSDate *_shown;
    id _target;
    SEL _action;
    NSString *_placeholder;
    NSArray *_keyboards;        // mit lateinischen Buchstaben, umschaltbar ab zwei
    NSString *_keyboard;
    NSRect _inputRect;
}
- (void)loadKeyboards:(Person *)p;
- (void)loadLanguage:(Person *)p;
- (void)nextKeyboard;
- (void)loadLook;
- (Person *)person;
- (void)reset;
- (BOOL)checkUpdate;
@end

@implementation LoginView

- (BOOL)isFlipped
{
    return YES;
}

- (BOOL)acceptsFirstResponder
{
    return YES;
}

- (Person *)person
{
    return [_people count] ? _people[_current] : nil;
}

- (void)loadLook
{
    Person *p = [self person];
    NSString *name = personPref(p, @"org.puredarwin.Dock", @"DesktopPicture") ?: @"ClokeOS";
    NSString *path = [name isAbsolutePath] ? name :
                     [[@"/System/Library/Desktop Pictures" stringByAppendingPathComponent:name] stringByAppendingPathExtension:@"jpg"];
    NSImage *picture;

    _dark = personPref(p, @".GlobalPreferences", @"AppleInterfaceStyle") != nil;
    // ClokeOS: „ClokeOS“ ist das helle oder dunkle ClokeOS-Bild je nach Erscheinungsbild, wie im Dock
    if ([name isEqualToString:@"ClokeOS"])
        path = [NSString stringWithFormat:@"/System/Library/Desktop Pictures/ClokeOS %@.jpg", _dark ? @"Dark" : @"Light"];
    picture = [[[NSImage alloc] initWithContentsOfFile:path] autorelease];
    // das Bild scharf wie bei macOS; matt ist nur das Glas darauf. Ein leichter Schleier hält Weiß darauf lesbar
    [_backdrop release];
    _backdrop = [[CLBackdrop backdropWithImage:picture size:[self bounds].size base:rgba(0x5b, 0x3f, 0xa8, 1)
                                         shade:_dark ? rgba(10, 6, 16, .20) : rgba(30, 10, 40, .06) top:.24 bottom:.34] retain];
    [_accent release];
    _accent = [accentColor(personPref(p, @".GlobalPreferences", @"AppleAccentColor")) retain];
    CLSetAccent(_accent);
    _dark = personPref(p, @".GlobalPreferences", @"AppleInterfaceStyle") != nil;
    // wie in der Menüleiste: die eigene Wahl, sonst entscheidet das Gebietsschema (deutsch 16:22, englisch 4:22)
    id h24 = personPref(p, @"org.puredarwin.MenuBar", @"Clock24");
    _clock24 = h24 != nil ? [h24 boolValue]
             : [[NSDateFormatter dateFormatFromTemplate:@"jmm" options:0 locale:CLLocale()] rangeOfString:@"H"].location != NSNotFound;
    [self setNeedsDisplay:YES];
}

- (void)reset
{
    [_password setString:@""];
    [_hint release];
    _hint = nil;
    _hintBad = NO;
    _busy = NO;
    _fade = 0;
    [self setNeedsDisplay:YES];
}

- (void)say:(NSString *)hint bad:(BOOL)bad
{
    [_hint release];
    _hint = [hint copy];
    _hintBad = bad;
    [self refreshPerson];
}

// nur der Block mit Personen, Feld und Hinweis; das Bild dahinter ist groß
- (void)refreshPerson
{
    if (NSIsEmptyRect(_personRect) || _fade > 0)
        [self setNeedsDisplay:YES];
    else
        [self setNeedsDisplayInRect:_personRect];
}

// the shake, the spinner and the fade all run off one timer
- (void)animate:(NSTimer *)timer
{
    BOOL running = NO;

    if (_shakeStart != nil) {
        // the demo's keyframes: left at 15% and 55%, right at 35% and 75% of 0.4 s
        CGFloat t = -[_shakeStart timeIntervalSinceNow] / 0.4;
        static const CGFloat keys[][2] = { { 0, 0 }, { .15, -9 }, { .35, 9 }, { .55, -9 }, { .75, 9 }, { 1, 0 } };

        _shake = 0;
        if (t >= 1) {
            [_shakeStart release];
            _shakeStart = nil;
        } else {
            for (int i = 0; i < 5; i++) {
                if (t >= keys[i][0] && t <= keys[i + 1][0])
                    _shake = keys[i][1] + (keys[i + 1][1] - keys[i][1]) * (t - keys[i][0]) / (keys[i + 1][0] - keys[i][0]);
            }
            running = YES;
        }
    }
    if (_busy) {
        _spin = fmod(_spin + 0.08 * 2 * M_PI, 2 * M_PI);
        running = YES;
    }
    if (_fadeStart != nil) {
        _fade = MIN(1, -[_fadeStart timeIntervalSinceNow] / 0.5);
        running = YES;
    }
    if (_lockedUntil != nil) {
        NSTimeInterval left = [_lockedUntil timeIntervalSinceNow];

        if (left <= 0) {
            [_lockedUntil release];
            _lockedUntil = nil;
            [self say:nil bad:NO];
        } else {
            [self say:[NSString stringWithFormat:NSLocalizedString(@"Too many attempts. Try again in %d s.", @""), (int)ceil(left)] bad:YES];
            running = YES;
        }
    }
    [self refreshPerson];
    if (!running) {
        [_animation invalidate];
        _animation = nil;
    }
}

- (void)startAnimating
{
    if (_animation == nil)
        _animation = [NSTimer scheduledTimerWithTimeInterval:1.0 / 60 target:self selector:@selector(animate:) userInfo:nil repeats:YES];
}

- (void)shake
{
    [_shakeStart release];
    _shakeStart = [[NSDate date] retain];
    [self startAnimating];
}

// zur vollen Minute, und nur, wenn jemand die Uhr sehen kann
- (void)tick:(NSTimer *)timer
{
    if ([[self window] isVisible] && access(DARK_FILE, F_OK) != 0)
        [self setNeedsDisplayInRect:NSMakeRect(0, 0, NSWidth([self bounds]), floor(NSHeight([self bounds]) * .4))];
    _tick = [NSTimer scheduledTimerWithTimeInterval:60.02 - fmod([[NSDate date] timeIntervalSince1970], 60) target:self
                                           selector:@selector(tick:) userInfo:nil repeats:NO];
}

- (void)viewDidMoveToWindow
{
    if ([self window] != nil && _tick == nil)
        [self tick:nil];
    [[self window] setAcceptsMouseMovedEvents:YES];
}

- (void)drawCentered:(NSString *)text at:(CGFloat)y attributes:(NSDictionary *)attrs
{
    NSSize size = [text sizeWithAttributes:attrs];

    [text drawAtPoint:NSMakePoint(floor(NSMidX([self bounds]) - size.width / 2), y) withAttributes:attrs];
}

- (unsigned)stateOf:(int)ctl
{
    return (_down == ctl && _inside ? CLPressed : _hover == ctl && (_down == HitNone || _down == ctl) ? CLHover : 0) |
           (_key == ctl ? CLFocused : 0) | (_dark ? CLDark : 0);
}

// gesperrt spricht das Fenster die Sprache der Person, sonst die des Systems
- (void)loadLanguage:(Person *)p
{
    NSDictionary *system = [NSDictionary dictionaryWithContentsOfFile:@"/Library/Preferences/.GlobalPreferences.plist"];
    id languages = p ? personPref(p, @".GlobalPreferences", @"AppleLanguages") : nil, locale = p ? personPref(p, @".GlobalPreferences", @"AppleLocale") : nil;
    BOOL own = [languages isKindOfClass:[NSArray class]] && [languages count] > 0;
    NSString *language = CLLanguageMatch(own ? languages : system[@"AppleLanguages"]);

    if (!own || ![locale isKindOfClass:[NSString class]])
        locale = own ? nil : system[@"AppleLocale"];
    CLSetLocale(language, CLLocaleRegion(locale) ?: CLLanguageRegion(language));
    [self setNeedsDisplay:YES];
}

// die Tastaturen, mit denen sich hier ein Passwort tippen lässt: die der Person oder vor der Anmeldung die des Systems
- (void)loadKeyboards:(Person *)p
{
    NSDictionary *saved = nil;
    NSMutableArray *all = [NSMutableArray array];

    if (p != nil)
        saved = [NSDictionary dictionaryWithContentsOfFile:[p->home stringByAppendingPathComponent:@"Library/Preferences/org.clokeos.input.plist"]];
    if (saved == nil)
        saved = [NSDictionary dictionaryWithContentsOfFile:@"/Library/Preferences/org.clokeos.input.plist"];
    for (NSString *ident in saved[@"Layouts"] ?: @[ saved[@"Current"] ?: @"US" ])
        if (![all containsObject:CLKeyboardLatin(ident)])
            [all addObject:CLKeyboardLatin(ident)];
    [_keyboards release];
    _keyboards = [all retain];
    [_keyboard release];
    _keyboard = [([all containsObject:saved[@"Current"]] ? saved[@"Current"] : all[0]) copy];
    CLKeyboardAnnounce(_keyboard, [all count] > 1);
    [self setNeedsDisplay:YES];
}

- (void)nextKeyboard
{
    if ([_keyboards count] < 2)
        return;
    NSString *next = _keyboards[([_keyboards indexOfObject:_keyboard] + 1) % [_keyboards count]];
    [_keyboard release];
    _keyboard = [next copy];
    CLKeyboardAnnounce(_keyboard, YES);
    [self setNeedsDisplayInRect:NSInsetRect(_inputRect, -6, -6)];
}

// wi-fi and sound in the top corner, as the menu bar would have them
// mit einem Netz verbunden? höchstens alle 10 Sekunden neu gefragt
static BOOL wifiJoined(void)
{
    static CFAbsoluteTime asked;
    static BOOL joined;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    pdwifi_network n;

    if (asked == 0 || now - asked > 10) {
        asked = now;
        joined = pdwifi_interface() != NULL && pdwifi_current(&n) != 0;
    }
    return joined;
}

- (void)drawStatus
{
    NSRect b = [self bounds];
    CGFloat x = NSMaxX(b) - 14, y = 13;
    CKBattery battery = CKBatteryNow();

    // von rechts: Akku (wenn es einen gibt), WLAN (wenn verbunden), Tastatur (wenn es mehrere gibt)
    [NSGraphicsContext saveGraphicsState];
    [textShadow(2, .25) set];
    if (battery.present) {
        x -= 25;
        CKDrawBattery(battery, NSMakeRect(x, y - 6, 25, 12), white(1));
        x -= 12;
    }
    if (wifiJoined()) {
        x -= 18;
        CLDrawSymbol(@"wifi", NSMakeRect(x, y - 9, 18, 18), white(1), CLSymbolLine, 2.1);
        x -= 12;
    }
    _inputRect = NSZeroRect;
    if ([_keyboards count] > 1) {
        _inputRect = NSMakeRect(x - 22, y - 7, 22, 14);
        CLDrawKeyboardMark(CLKeyboardMark(_keyboard), _inputRect, white(1));
    }
    [NSGraphicsContext restoreGraphicsState];
}

- (void)drawClock
{
    NSRect b = [self bounds];
    NSDate *now = [NSDate date];
    NSDateFormatter *df = [[[NSDateFormatter alloc] init] autorelease];
    CGFloat size = MIN(124, MAX(64, NSWidth(b) * 0.115)), top = floor(NSHeight(b) * (NSHeight(b) <= 560 ? .04 : .09));
    CGFloat alpha = 1 - _fade;
    NSString *date, *time;
    NSDictionary *dateAttrs, *timeAttrs;

    [df setLocale:CLLocale()];
    [df setDateFormat:[NSDateFormatter dateFormatFromTemplate:@"EEEEMMMMd" options:0 locale:CLLocale()] ?: @"EEEE, MMMM d"];
    date = [df stringFromDate:now];
    if ([date length] > 1)      // "vendredi 25 décembre" steht hier für sich, also groß am Anfang
        date = [[[date substringToIndex:1] uppercaseString] stringByAppendingString:[date substringFromIndex:1]];
    [df setDateFormat:_clock24 ? @"H:mm" : @"h:mm"];
    time = [df stringFromDate:now];

    dateAttrs = @{ NSFontAttributeName: font(@"Inter-SemiBold", 21), NSForegroundColorAttributeName: white(.95 * alpha),
                   NSShadowAttributeName: textShadow(12, .30) };
    timeAttrs = @{ NSFontAttributeName: font(@"Inter-SemiBold", size), NSForegroundColorAttributeName: white(1), NSKernAttributeName: @(-0.02 * size) };
    [self drawCentered:date at:top attributes:dateAttrs];
    // die Ziffern sind aus Glas, das Bild scheint durch
    NSSize ts = [time sizeWithAttributes:timeAttrs];
    CLDrawGlassText(time, NSMakePoint(floor(NSMidX(b) - ts.width / 2), top + 26), timeAttrs, _backdrop, _dark ? CLDark : 0, alpha);
}

- (void)drawFace:(Person *)p in:(NSRect)r alpha:(CGFloat)alpha
{
    NSImage *photo = p->picture ? [[[NSImage alloc] initWithContentsOfFile:p->picture] autorelease] : nil;
    NSBezierPath *circle = [NSBezierPath bezierPathWithOvalInRect:r];
    NSShadow *s = [[[NSShadow alloc] init] autorelease];

    // 0 6px 22px at 25% under the photo, then a 2px ring at 35% white
    [NSGraphicsContext saveGraphicsState];
    [s setShadowOffset:NSMakeSize(0, -6)];
    [s setShadowBlurRadius:22];
    [s setShadowColor:[NSColor colorWithCalibratedWhite:0 alpha:.25 * alpha]];
    [s set];
    [rgba(0x7c, 0x5c, 0xff, alpha) setFill];   // ClokeOS: Avatar ohne Bild in ClokeOS-Lila
    [circle fill];
    [NSGraphicsContext restoreGraphicsState];
    if (photo == nil) {
        NSGradient *g = [[[NSGradient alloc] initWithStartingColor:rgba(0xa7, 0x8d, 0xff, alpha) endingColor:rgba(0x5f, 0x3f, 0xe0, alpha)] autorelease];
        [g drawInBezierPath:circle angle:90];
    }

    [NSGraphicsContext saveGraphicsState];
    [circle addClip];
    if (photo != nil) {
        NSSize size = [photo size];
        CGFloat scale = MAX(NSWidth(r) / size.width, NSHeight(r) / size.height);
        NSRect from = NSMakeRect(0, 0, NSWidth(r) / scale, NSHeight(r) / scale);

        from.origin = NSMakePoint((size.width - from.size.width) / 2, (size.height - from.size.height) / 2);
        [photo drawInRect:r fromRect:from operation:NSCompositeSourceOver fraction:alpha respectFlipped:YES hints:nil];
    } else {
        NSDictionary *a = @{ NSFontAttributeName: font(@"Inter-SemiBold", floor(NSWidth(r) * .38)), NSForegroundColorAttributeName: white(alpha) };
        NSString *letters = initials(p->realName);
        NSSize ls = [letters sizeWithAttributes:a];

        [letters drawAtPoint:NSMakePoint(floor(NSMidX(r) - ls.width / 2), floor(NSMidY(r) - ls.height / 2)) withAttributes:a];
    }
    [NSGraphicsContext restoreGraphicsState];
    [white(.35 * alpha) setStroke];
    [circle setLineWidth:2];
    [circle stroke];
}

// a round glass button with an arrow or the spinner, at the right end of the field
- (void)drawSubmit:(NSRect)r
{
    NSBezierPath *circle = [NSBezierPath bezierPathWithOvalInRect:r];

    if (_busy) {
        NSBezierPath *ring = [NSBezierPath bezierPathWithOvalInRect:NSInsetRect(r, 5, 5)];
        NSBezierPath *arc = [NSBezierPath bezierPath];
        CGFloat deg = _spin * 180 / M_PI;

        [white(.35) setStroke];
        [ring setLineWidth:2];
        [ring stroke];
        [arc appendBezierPathWithArcWithCenter:NSMakePoint(NSMidX(r), NSMidY(r)) radius:NSWidth(r) / 2 - 5 startAngle:deg endAngle:deg + 90];
        [white(1) setStroke];
        [arc setLineWidth:2];
        [arc stroke];
        return;
    }
    if ([_password length] == 0)
        return;
    CLDrawGlass(r, -1, CLGlassProminent, nil, [self stateOf:HitSubmit] | CLFlat, _backdrop);
    CLDrawArrow(NSMakePoint(NSMidX(r), NSMidY(r)), 5, YES, white(1), 1.9);
}

- (void)drawPerson
{
    NSRect b = [self bounds];
    Person *p = [self person];
    CGFloat alpha = 1 - _fade, bottom = NSHeight(b) * (NSHeight(b) <= 560 ? .17 : .195);
    // Bild, Name, Feld und Hinweis untereinander
    CGFloat block = 96 + 12 + 22 + 14 + 38 + 12 + 18, top = floor(NSHeight(b) - bottom - block);
    CGFloat cx = floor(NSMidX(b) + _shake);
    NSDictionary *nameAttrs = @{ NSFontAttributeName: font(@"Inter-SemiBold", 18), NSForegroundColorAttributeName: white(alpha),
                                 NSShadowAttributeName: textShadow(4, .35) };
    NSRect face = NSMakeRect(cx - 48, top, 96, 96), field;
    NSString *name;
    NSSize ns;

    _personRect = NSMakeRect(0, top - 40, NSWidth(b), block + 70);
    _faceCount = 0;
    if (p == nil) {
        [self drawCentered:NSLocalizedString(@"No accounts yet", @"") at:top + 40 attributes:nameAttrs];
        return;
    }

    // die anderen stehen in ihrer Reihenfolge links und rechts daneben, ein Klick wählt sie
    int count = (int)[_people count], first = MAX(0, MIN((int)_current - FACES / 2, count - FACES));
    NSDictionary *small = @{ NSFontAttributeName: font(@"Inter-Medium", 12.5), NSForegroundColorAttributeName: white(.85 * alpha),
                             NSShadowAttributeName: textShadow(3, .35) };
    for (int i = first; i < MIN(count, first + FACES); i++) {
        int step = i - (int)_current;
        unsigned state = [self stateOf:HitFace + i];

        if (step == 0)
            continue;
        Person *other = _people[i];
        CGFloat size = state & (CLHover | CLPressed) ? 68 : 62, ox = floor(NSMidX(b)) + (step < 0 ? -1 : 1) * (128 + (abs(step) - 1) * 104);
        NSRect r = NSMakeRect(ox - size / 2, top + 48 - size / 2, size, size);
        NSString *on = other->realName;
        NSSize os = [on sizeWithAttributes:small];

        for (NSUInteger cut = [on length]; os.width > 98 && cut > 1; ) {   // zu lange Namen mit Auslassungspunkten
            on = [[other->realName substringToIndex:--cut] stringByAppendingString:@"…"];
            os = [on sizeWithAttributes:small];
        }

        [self drawFace:other in:r alpha:(state & (CLHover | CLPressed) ? 1 : .78) * alpha];
        if (state & CLFocused)
            CLDrawFocusRing(r, size / 2, _accent);
        [on drawAtPoint:NSMakePoint(floor(ox - os.width / 2), top + 88) withAttributes:small];
        _faces[_faceCount] = i;
        _faceRects[_faceCount++] = NSMakeRect(ox - 48, top + 10, 96, 100);
    }
    [self drawFace:p in:face alpha:alpha];

    name = p->realName;
    ns = [name sizeWithAttributes:nameAttrs];
    [name drawAtPoint:NSMakePoint(floor(cx - ns.width / 2), top + 96 + 12) withAttributes:nameAttrs];

    field = NSMakeRect(cx - 124, top + 96 + 12 + 22 + 14, 248, 38);
    _fieldRect = field;
    if (alpha > .5)
        CLDrawGlass(field, -1, CLGlassField, nil, (_dark ? CLDark : 0) | (_key == HitNone ? CLFocused : 0), _backdrop);

    NSString *shown = [_password length] ? [@"" stringByPaddingToLength:[_password length] withString:@"•" startingAtIndex:0] :
                                           (_placeholder ?: NSLocalizedString(@"Enter Password", @""));
    NSDictionary *fieldAttrs = @{ NSFontAttributeName: font(@"Inter-Medium", 14),
                                  NSForegroundColorAttributeName: [_password length] ? white(alpha) : white(.88 * alpha),
                                  NSShadowAttributeName: textShadow(3, .30), NSKernAttributeName: @([_password length] ? 1.1 : 0) };
    NSSize fs = [shown sizeWithAttributes:fieldAttrs];
    NSRect clip = NSMakeRect(NSMinX(field) + 18, NSMinY(field), 248 - 18 - 38, 38);

    [NSGraphicsContext saveGraphicsState];
    NSRectClip(clip);
    // a long password scrolls, the newest characters stay in view
    [shown drawAtPoint:NSMakePoint(MIN(NSMinX(clip), NSMaxX(clip) - fs.width), floor(NSMidY(field) - fs.height / 2)) withAttributes:fieldAttrs];
    [NSGraphicsContext restoreGraphicsState];

    _submitRect = NSMakeRect(NSMaxX(field) - 5 - 28, NSMinY(field) + 5, 28, 28);
    [self drawSubmit:_submitRect];

    if (_hint != nil) {
        NSDictionary *hintAttrs = @{ NSFontAttributeName: font(@"Inter-Medium", 12.5),
                                     NSForegroundColorAttributeName: _hintBad ? rgba(0xff, 0xdc, 0xd8, alpha) : white(.92 * alpha),
                                     NSShadowAttributeName: textShadow(3, .45) };

        [self drawCentered:_hint at:NSMaxY(field) + 13 attributes:hintAttrs];
    }
}

- (void)drawPower
{
    NSRect b = [self bounds];
    NSArray *labels = @[ NSLocalizedString(@"Restart", @""), NSLocalizedString(@"Shut Down", @"") ];
    NSDictionary *attrs = @{ NSFontAttributeName: font(@"Inter-Medium", 12.5), NSForegroundColorAttributeName: white(1),
                             NSShadowAttributeName: textShadow(3, .40) };
    CGFloat y = floor(NSHeight(b) * .955 - 46 - 8 - 16);

    for (int i = 0; i < 2; i++) {
        NSRect circle = NSMakeRect(floor(NSMidX(b) + (i ? 54 : -54) - 23), y, 46, 46);
        NSSize ls = [labels[i] sizeWithAttributes:attrs];

        _powerRects[i] = NSUnionRect(circle, NSMakeRect(NSMidX(circle) - ls.width / 2, NSMaxY(circle) + 7, ls.width, ls.height));
        CLDrawGlass(circle, -1, CLGlassRegular, nil, [self stateOf:HitRestart + i], _backdrop);
        CLDrawSymbol(i ? @"power" : @"rotate-cw", NSInsetRect(circle, 12, 12), white(1), CLSymbolLine, 2);
        [labels[i] drawAtPoint:NSMakePoint(floor(NSMidX(circle) - ls.width / 2), NSMaxY(circle) + 7) withAttributes:attrs];
    }
}

- (void)drawHost
{
    // ClokeOS: Name, Version und Codename aus ClokeOSVersion.plist (pd26/build.sh)
    NSDictionary *cv = [NSDictionary dictionaryWithContentsOfFile:@"/System/Library/CoreServices/ClokeOSVersion.plist"];
    NSString *host = [[[NSProcessInfo processInfo] hostName] componentsSeparatedByString:@"."][0];
    NSString *text = [NSString stringWithFormat:@"%@ %@ %@ · %@", cv[@"ProductName"] ?: @"ClokeOS", cv[@"ProductVersion"] ?: @"",
                                                cv[@"ProductCodename"] ?: @"", host ?: @"clokeos"];
    NSDictionary *attrs = @{ NSFontAttributeName: font(@"Inter-Regular", 11), NSForegroundColorAttributeName: white(.78),
                             NSShadowAttributeName: textShadow(2, .25) };

    [text drawAtPoint:NSMakePoint(14, NSHeight([self bounds]) - 12 - 13) withAttributes:attrs];
}

// läuft beim Start ein Update? Die Datei schreibt clokeos-update; ist sie lange still, ist es abgestürzt und die Anmeldung geht wieder
- (BOOL)checkUpdate
{
    struct stat st;
    int percent = -1;
    FILE *f;

    if (_shown == nil)
        _shown = [[NSDate date] retain];
    if (stat(UPDATE_STATUS, &st) == 0 && time(NULL) - st.st_mtime < 900 && (f = fopen(UPDATE_STATUS, "r")) != NULL) {
        if (fscanf(f, "%d", &percent) != 1)
            percent = 0;
        fclose(f);
    } else if (-[_shown timeIntervalSinceNow] < 45 && (access(UPDATE_MARK, F_OK) == 0 || access(UPDATE_NAMES, F_OK) == 0)) {
        percent = 0;   // vorgemerkt, der Dienst fängt gleich an
    }
    if (percent != _update) {
        _update = percent;
        [self setNeedsDisplay:YES];
    }
    return _update >= 0;
}

- (void)drawUpdate
{
    NSRect b = [self bounds];
    NSImage *logo = [[[NSImage alloc] initWithContentsOfFile:@"/System/Library/CoreServices/MenuBar.app/Contents/Resources/beak-large.png"] autorelease];
    NSDictionary *title = @{ NSFontAttributeName: font(@"Inter-SemiBold", 21), NSForegroundColorAttributeName: white(1), NSShadowAttributeName: textShadow(8, .35) };
    NSDictionary *sub = @{ NSFontAttributeName: font(@"Inter-Medium", 13.5), NSForegroundColorAttributeName: white(.92), NSShadowAttributeName: textShadow(4, .40) };
    NSRect track = NSMakeRect(floor(NSMidX(b) - 150), floor(NSHeight(b) * .60), 300, 12);
    CGFloat w = MAX(12, floor(300 * MIN(100, MAX(0, _update)) / 100.0));

    [logo drawInRect:NSMakeRect(floor(NSMidX(b) - 56), floor(NSHeight(b) * .28), 112, 112) fromRect:NSZeroRect
           operation:NSCompositeSourceOver fraction:1 respectFlipped:YES hints:nil];
    CLDrawGlass(track, -1, CLGlassField, nil, _dark ? CLDark : 0, _backdrop);
    CLDrawGlass(NSMakeRect(NSMinX(track), NSMinY(track), w, 12), -1, CLGlassProminent, nil, CLFlat, nil);
    [self drawCentered:NSLocalizedString(@"Installing the Update", @"") at:NSMinY(track) - 62 attributes:title];
    [self drawCentered:NSLocalizedString(@"The computer restarts by itself when it's done. Don't turn it off.", @"") at:NSMaxY(track) + 22 attributes:sub];
}

- (void)drawRect:(NSRect)dirty
{
    NSRect b = [self bounds];

    if (_backdrop != nil) {
        [_backdrop drawRect:dirty];
    } else {
        [rgba(0x5b, 0x3f, 0xa8, 1) setFill];
        NSRectFill(dirty);
    }
    if (_update >= 0) {
        [self drawUpdate];
        return;
    }
    // Uhr und Zeichen stehen oben, der Rest unten; gezeichnet wird nur, was neu gezeichnet werden muss
    if (NSMinY(dirty) < NSHeight(b) * .4) {
        [self drawStatus];
        [self drawClock];
    }
    if (NSMaxY(dirty) > NSHeight(b) * .4) {
        [self drawPerson];
        if (_locked)    // Neustart und Ausschalten nähmen der gesperrten Sitzung ihre offene Arbeit
            _powerRects[0] = _powerRects[1] = NSZeroRect;
        else
            [self drawPower];
        [self drawHost];
    }
}

- (Hit)hitAt:(NSPoint)p
{
    if (NSPointInRect(p, NSInsetRect(_submitRect, -5, -5)) && [_password length] > 0 && !_busy)
        return HitSubmit;
    for (int i = 0; i < _faceCount; i++) {
        if (NSPointInRect(p, _faceRects[i]))
            return (Hit)(HitFace + _faces[i]);
    }
    if (NSPointInRect(p, _fieldRect))
        return HitField;
    if ([_keyboards count] > 1 && NSPointInRect(p, NSInsetRect(_inputRect, -6, -6)))
        return HitInput;
    for (int i = 0; i < 2; i++) {
        if (NSPointInRect(p, _powerRects[i]))
            return (Hit)(HitRestart + i);
    }
    return HitNone;
}

- (void)refresh:(int)ctl
{
    if (ctl == HitRestart || ctl == HitShutDown)
        [self setNeedsDisplayInRect:NSInsetRect(_powerRects[ctl - HitRestart], -24, -24)];
    else if (ctl != HitNone)
        [self refreshPerson];
}

- (void)choose:(NSInteger)step
{
    if ([_people count] < 2 || _busy)
        return;
    _current = (_current + [_people count] + step) % [_people count];
    _tries = 0;
    [self reset];
    [self loadLook];
}

- (void)act:(int)ctl
{
    if (_update >= 0 || _busy)
        return;
    if (ctl >= HitFace)
        [self choose:ctl - HitFace - (NSInteger)_current];
    else if (ctl == HitSubmit)
        [_target performSelector:_action withObject:self];
    else if (ctl == HitRestart)
        [_target performSelector:@selector(restart:) withObject:self];
    else if (ctl == HitShutDown)
        [_target performSelector:@selector(shutDown:) withObject:self];
    else if (ctl == HitInput)
        [self nextKeyboard];
}

- (void)mouseMoved:(NSEvent *)event
{
    int now = _update >= 0 ? HitNone : [self hitAt:[self convertPoint:[event locationInWindow] fromView:nil]];

    if (now == _hover)
        return;
    [self refresh:_hover];
    _hover = now;
    [self refresh:_hover];
}

// Knöpfe lösen wie bei macOS erst beim Loslassen aus
- (void)mouseDown:(NSEvent *)event
{
    _down = _update >= 0 ? HitNone : [self hitAt:[self convertPoint:[event locationInWindow] fromView:nil]];
    _inside = YES;
    if (_key != HitNone) {
        [self refresh:_key];
        _key = HitNone;
        [self refreshPerson];
    }
    [self refresh:_down];
}

- (void)mouseDragged:(NSEvent *)event
{
    BOOL inside = [self hitAt:[self convertPoint:[event locationInWindow] fromView:nil]] == _down;

    if (_down == HitNone || inside == _inside)
        return;
    _inside = inside;
    [self refresh:_down];
}

- (void)mouseUp:(NSEvent *)event
{
    int ctl = _down;

    _down = HitNone;
    [self refresh:ctl];
    if (ctl != HitNone && [self hitAt:[self convertPoint:[event locationInWindow] fromView:nil]] == ctl)
        [self act:ctl];
}

- (void)keyDown:(NSEvent *)event
{
    NSString *chars = [event characters];
    unichar c = [chars length] ? [chars characterAtIndex:0] : 0;

    if (_busy || _lockedUntil != nil || _update >= 0)
        return;
    // gesperrt gehen Kürzel am Compositor vorbei hierher
    if (([event modifierFlags] & NSControlKeyMask) && ([[event charactersIgnoringModifiers] isEqualToString:@" "] || c == 0)) {
        [self nextKeyboard];
        return;
    }
    // Kürzel wie Befehl-A tippen nichts ins Feld
    if (c >= 0x20 && c < 0x7f && ([event modifierFlags] & (NSCommandKeyMask | NSControlKeyMask)))
        return;
    // Tab geht vom Feld zu Neustart und Ausschalten, die Leertaste oder der Zeilenschalter löst aus
    if (_locked && (c == '\t' || c == 25))
        return;
    if (c == '\t' || c == 25) {
        static const int order[] = { HitNone, HitRestart, HitShutDown };
        int at = 0;

        for (int i = 0; i < 3; i++) {
            if (order[i] == _key)
                at = i;
        }
        _key = order[(at + (c == 25 || ([event modifierFlags] & NSShiftKeyMask) ? 2 : 1)) % 3];
        [self setNeedsDisplay:YES];
        return;
    }
    if (_key != HitNone && (c == ' ' || c == '\r' || c == 3)) {
        [self act:_key];
        return;
    }
    if (_key != HitNone) {
        _key = HitNone;
        [self setNeedsDisplay:YES];
    }
    if (c == '\r' || c == 3) {
        [_target performSelector:_action withObject:self];
    } else if (c == 127 || c == 8) {
        if ([_password length])
            [_password deleteCharactersInRange:NSMakeRange([_password length] - 1, 1)];
    } else if (c == 27) {
        [_password setString:@""];
    } else if (c == NSLeftArrowFunctionKey && [_password length] == 0) {
        [self choose:-1];
        return;
    } else if (c == NSRightArrowFunctionKey && [_password length] == 0) {
        [self choose:1];
        return;
    } else if (c >= 0x20 && c < 0xf700 && [_password length] < 256) {
        [_password appendString:chars];
    } else {
        return;
    }
    if (!_hintBad || _lockedUntil == nil)
        [self say:nil bad:NO];
    [self refreshPerson];
}

@end

// a borderless window never becomes key on its own, the login screen has to take the keyboard
@interface LoginWindow : NSWindow
@end

@implementation LoginWindow
- (BOOL)canBecomeKeyWindow
{
    return YES;
}

- (BOOL)canBecomeMainWindow
{
    return YES;
}
@end

@interface LoginController : NSObject {
    NSWindow *_window;
    LoginView *_view;
    pid_t _session;
    dispatch_source_t _watch, _usersWatch;
    uid_t _sessionUid;
    // first boot: 1 while the password is chosen, 2 while it is confirmed
    int _setup;
    NSString *_chosen;
    // the fingerprint check running in the background, and when to start the next one
    int _fpCancel[2];
    BOOL _fpRunning;
    NSTimer *_fpTimer;      // läuft nur, solange das Fenster zu sehen ist
    NSString *_fpArmed;
    NSDate *_fpNext;
    // what every process of the session carries in its environment
    char _mark[64];
    dispatch_source_t _ending;
}
@end

// a process belongs to the session when its environment holds the session's mark
static BOOL hasMark(pid_t pid, const char *mark)
{
    static char *buf;
    static size_t cap;
    int mib[3] = { CTL_KERN, KERN_PROCARGS2, pid };
    size_t len, want = strlen(mark);
    int argc;
    char *p, *end;

    if (buf == NULL) {
        int m[2] = { CTL_KERN, KERN_ARGMAX }, argmax = 0;
        size_t size = sizeof(argmax);

        cap = sysctl(m, 2, &argmax, &size, NULL, 0) == 0 && argmax > 0 ? (size_t)argmax : 256 * 1024;
        buf = malloc(cap);
        if (buf == NULL)
            return NO;
    }
    len = cap;
    if (sysctl(mib, 3, buf, &len, NULL, 0) != 0 || len < sizeof(argc))
        return NO;
    memcpy(&argc, buf, sizeof(argc));
    p = buf + sizeof(argc);
    end = buf + len;
    // the executable's path and its padding, the arguments, then the environment
    while (p < end && *p)
        p++;
    while (p < end && !*p)
        p++;
    for (; p < end && argc > 0; argc--)
        p += strnlen(p, end - p) + 1;
    while (p < end && *p) {
        size_t n = strnlen(p, end - p);

        if (n == want && memcmp(p, mark, n) == 0)
            return YES;
        p += n + 1;
    }
    return NO;
}

// sends sig to every process of the session and returns how many are left, sig 0 only counts them
static int signalSession(uid_t uid, pid_t sid, const char *mark, int sig)
{
    int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_UID, (int)uid };
    struct kinfo_proc *procs;
    size_t len = 0;
    int left = 0;

    if (uid == 0 || sysctl(mib, 4, NULL, &len, NULL, 0) != 0)
        return 0;
    len += 32 * sizeof(*procs);
    procs = malloc(len);
    if (procs == NULL)
        return 0;
    if (sysctl(mib, 4, procs, &len, NULL, 0) != 0) {
        free(procs);
        return 0;
    }
    for (size_t i = 0; i < len / sizeof(*procs); i++) {
        pid_t pid = procs[i].kp_proc.p_pid;

        // the person's launchd outlives the session, as it does on macOS
        if (pid <= 1 || pid == getpid() || procs[i].kp_proc.p_stat == SZOMB ||
            strcmp(procs[i].kp_proc.p_comm, "launchd") == 0)
            continue;
        if ((sid > 0 && getsid(pid) == sid) || hasMark(pid, mark)) {
            if (sig != 0)
                kill(pid, sig);
            left++;
        }
    }
    free(procs);
    return left;
}

@implementation LoginController

- (NSString *)socketPath
{
    NSString *dir = [[[NSProcessInfo processInfo] environment] objectForKey:@"XDG_RUNTIME_DIR"] ?: @"/var/run/user/0";
    NSString *display = [[[NSProcessInfo processInfo] environment] objectForKey:@"WAYLAND_DISPLAY"] ?: @"wayland-0";

    return [display isAbsolutePath] ? display : [dir stringByAppendingPathComponent:display];
}

// the compositor's socket is lent to the person for the length of their session
- (void)lendDisplayTo:(uid_t)uid gid:(gid_t)gid
{
    NSString *socket = [self socketPath];

    chmod([[socket stringByDeletingLastPathComponent] fileSystemRepresentation], uid == 0 ? 0700 : 0711);
    chown([socket fileSystemRepresentation], uid, gid);
}

- (void)rememberPerson:(Person *)p
{
    NSDictionary *prefs = @{ @"lastUserName": p->account };

    [prefs writeToFile:LOGIN_PREFS atomically:YES];
}

// Log Out as on macOS: every app of the session is asked to quit, whatever is left after a few seconds is
// killed, and only then does done run. sid is the session's setsid, 0 when unknown
- (void)endSessionOf:(uid_t)uid sid:(pid_t)sid mark:(const char *)mark then:(void (^)(void))done
{
    __block int ticks = 0;
    char *m = strdup(mark);

    if (m == NULL || signalSession(uid, sid, m, SIGTERM) == 0) {
        free(m);
        done();
        return;
    }
    done = [done copy];
    _ending = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(_ending, dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC), 250 * NSEC_PER_MSEC,
                              50 * NSEC_PER_MSEC);
    dispatch_source_set_event_handler(_ending, ^{
        ticks++;
        // five seconds to quit, then two more for the kill to land
        int left = signalSession(uid, sid, m, ticks == 20 ? SIGKILL : 0);

        if (left > 0 && ticks < 28)
            return;
        if (left > 0)
            fprintf(stderr, "loginwindow: %d processes of the session would not end\n", left);
        dispatch_source_cancel(_ending);
        dispatch_release(_ending);
        _ending = NULL;
        free(m);
        done();
        [done release];
    });
    dispatch_resume(_ending);
}

- (void)sessionEnded
{
    int status;

    if (_watch != NULL) {
        dispatch_source_cancel(_watch);
        dispatch_release(_watch);
        _watch = NULL;
    }
    if (_ending != NULL)
        return;
    waitpid(_session, &status, WNOHANG);
    [self endSessionOf:_sessionUid sid:_session mark:_mark then:^{
        _session = 0;
        _mark[0] = '\0';
        unlink(SESSION_FILE);
        [self showLogin];
    }];
}

- (void)writeLock
{
    char text[16];
    int n = snprintf(text, sizeof(text), "%d\n", (int)getpid()), fd;

    unlink(LOCK_FILE ".neu");
    fd = open(LOCK_FILE ".neu", O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW, 0644);
    if (fd >= 0) {
        write(fd, text, n);
        fchmod(fd, 0644);
        close(fd);
        rename(LOCK_FILE ".neu", LOCK_FILE);
    }
    notify_post(SHIELD_NOTIFY);
}

- (void)removeLock
{
    if (unlink(LOCK_FILE) == 0)
        notify_post(SHIELD_NOTIFY);
}

- (void)lock
{
    Person *mine = nil;

    if (_session == 0 || _ending != NULL || _setup != 0 || _view->_locked)
        return;
    for (Person *p in loadPeople())
        if (p->uid == _sessionUid)
            mine = p;
    if (mine == nil)
        return;
    _view->_locked = YES;
    [_view loadLanguage:mine];
    [_view loadKeyboards:mine];
    [_view->_people release];
    _view->_people = [@[ mine ] retain];
    _view->_current = 0;
    _view->_busy = NO;
    [_view reset];
    [_view loadLook];
    [_window orderFront:nil];
    [_window makeKeyWindow];
    [_window makeFirstResponder:_view];
    [_view display];
    [self writeLock];
    [self watchScreen];
}

// erst die Sperre auf, dann das Fenster weg: der Compositor gibt die Tastatur sonst keinem Fenster darunter
- (void)unlock
{
    // zurück zur Tastatur, mit der die Person vor dem Sperren schrieb
    NSString *mine = personPref([_view person], @"org.clokeos.input", @"Current");
    if (mine != nil)
        CLKeyboardAnnounce(mine, [personPref([_view person], @"org.clokeos.input", @"Layouts") count] > 1);
    _view->_locked = NO;
    [self removeLock];
    [_window performSelector:@selector(orderOut:) withObject:nil afterDelay:0.08];
    [self performSelector:@selector(reloadPeople) withObject:nil afterDelay:0.1];
}

- (void)showLogin
{
    // vor der Anmeldung gelten Sprache und Tastatur des Systems, die der letzten Person sind mit ihr gegangen
    [_view loadLanguage:nil];
    [_view loadKeyboards:nil];
    if (_view->_locked) {   // die gesperrte Sitzung ist zu Ende gegangen
        _view->_locked = NO;
        [self reloadPeople];
    }
    [self removeLock];
    setConsoleUser(NULL, 0, 0);
    [self lendDisplayTo:0 gid:0];
    [_view reset];
    [_view loadLook];
    [_window orderFront:nil];
    [_window makeKeyWindow];
    [_window makeFirstResponder:_view];
    [self watchScreen];
}

// the child becomes the person and runs their session, nothing of root's state comes along
- (BOOL)startSessionFor:(Person *)p
{
    NSString *runtime = [NSString stringWithFormat:@"/var/run/user/%u", (unsigned)p->uid];
    NSString *display = [self socketPath];
    const char *user = [p->account UTF8String], *home = [p->home fileSystemRepresentation];
    char envHome[1100], envUser[300], envLogname[300], envShell[1100], envRuntime[200], envDisplay[1100];
    char *envp[10], *argv[] = { (char *)USER_SESSION, NULL };
    pid_t pid;

    mkdir("/var/run/user", 0755);
    mkdir([runtime fileSystemRepresentation], 0700);
    chown([runtime fileSystemRepresentation], p->uid, p->gid);
    chmod([runtime fileSystemRepresentation], 0700);
    [self lendDisplayTo:p->uid gid:p->gid];

    snprintf(envHome, sizeof(envHome), "HOME=%s", home);
    snprintf(envUser, sizeof(envUser), "USER=%s", user);
    snprintf(envLogname, sizeof(envLogname), "LOGNAME=%s", user);
    snprintf(envShell, sizeof(envShell), "SHELL=%s", [p->shell fileSystemRepresentation]);
    snprintf(envRuntime, sizeof(envRuntime), "XDG_RUNTIME_DIR=%s", [runtime fileSystemRepresentation]);
    snprintf(envDisplay, sizeof(envDisplay), "WAYLAND_DISPLAY=%s", [display fileSystemRepresentation]);
    envp[0] = envHome;
    envp[1] = envUser;
    envp[2] = envLogname;
    envp[3] = envShell;
    envp[4] = (char *)"PATH=/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin";
    envp[5] = envRuntime;
    envp[6] = envDisplay;
    // ClokeOS: Sprache der Person (AppleLanguages, vom Assistenten oder den Einstellungen)
    NSArray *langs = personPref(p, @".GlobalPreferences", @"AppleLanguages");
    NSString *lang = CLLanguageMatch(langs);
    static char envLang[64];
    snprintf(envLang, sizeof(envLang), "LANG=%.2s_%s.UTF-8", [lang UTF8String], [CLLanguageRegion(lang) UTF8String]);
    envp[7] = envLang;
    snprintf(_mark, sizeof(_mark), SESSION_KEY "%08x%08x", arc4random(), arc4random());
    envp[8] = _mark;
    envp[9] = NULL;

    pid = fork();
    if (pid < 0) {
        [self lendDisplayTo:0 gid:0];
        return NO;
    }
    if (pid == 0) {
        // its own session and process group, so Log Out can end everything it started
        for (int fd = 3; fd < 1024; fd++)
            close(fd);
        setsid();
        if (setgid(p->gid) != 0 || initgroups(user, (int)p->gid) != 0 || setuid(p->uid) != 0 || getuid() != p->uid ||
            setuid(0) == 0)
            _exit(126);
        if (chdir(home) != 0)
            chdir("/");
        execve(USER_SESSION, argv, envp);
        _exit(127);
    }
    _session = pid;
    _sessionUid = p->uid;
    // a loginwindow started after this one dies ends the session from here
    FILE *f = fopen(SESSION_FILE, "w");
    if (f != NULL) {
        fprintf(f, "%u %d %s\n", (unsigned)p->uid, (int)pid, _mark);
        fclose(f);
    }
    // the console user is who diskarbitrationd mounts new media for
    setConsoleUser(user, p->uid, p->gid);
    _watch = dispatch_source_create(DISPATCH_SOURCE_TYPE_PROC, (uintptr_t)pid, DISPATCH_PROC_EXIT, dispatch_get_main_queue());
    dispatch_source_set_event_handler(_watch, ^{ [self sessionEnded]; });
    dispatch_resume(_watch);
    return YES;
}

- (void)finishLogin:(Person *)p
{
    if (!_view->_locked)
        [_window orderOut:nil];
    [_view->_fadeStart release];
    _view->_fadeStart = nil;
    // nothing animates on the hidden screen while the person works
    _view->_busy = NO;
    [_view->_animation invalidate];
    _view->_animation = nil;
    if (_view->_locked) {
        [self unlock];
        return;
    }
    if (![self startSessionFor:p]) {
        [self sessionEnded];
        [_view say:NSLocalizedString(@"The session couldn't start.", @"") bad:YES];
    }
}

- (void)checkPassword:(Person *)p
{
    CFMutableDictionaryRef rec = pda_copy_user([p->account UTF8String]);
    BOOL ok = rec != NULL && pda_check_password(rec, [_view->_password UTF8String]);

    if (rec)
        CFRelease(rec);
    [_view->_password setString:@""];
    _view->_busy = NO;
    if (ok) {
        NSString *account = [[p->account copy] autorelease];

        // a correct password ends any fingerprint check and clears the run of failed ones
        [self cancelFingerprint];
        [_fpNext release];
        _fpNext = nil;
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            fp_password_ok([account UTF8String]);
        });
        _view->_tries = 0;
        [self rememberPerson:p];
        _view->_busy = YES;
        _view->_fadeStart = [[NSDate date] retain];
        [_view startAnimating];
        [self performSelector:@selector(finishLogin:) withObject:p afterDelay:0.55];
        return;
    }
    _view->_tries++;
    [_view shake];
    if (_view->_tries >= 3)
        [_view say:[NSString stringWithFormat:NSLocalizedString(@"Incorrect password. It's the one you chose for %@.", @""), p->account] bad:YES];
    else
        [_view say:NSLocalizedString(@"Incorrect password", @"") bad:YES];
    // past three tries each further one waits longer, up to half a minute
    if (_view->_tries > 3) {
        NSTimeInterval wait = MIN(30, pow(2, _view->_tries - 3));

        _view->_lockedUntil = [[NSDate dateWithTimeIntervalSinceNow:wait] retain];
        [_view startAnimating];
    }
}

// Fingerprints: when the shown account has a finger enrolled, fingerprintd checks a swipe in the background
// while the password field stays live. Only fingerprintd's explicit match for that same account logs in;
// any error, timeout, lockout or a missing service leaves the password as the way in.
- (void)cancelFingerprint
{
    if (_fpRunning && _fpCancel[1] >= 0)
        write(_fpCancel[1], "x", 1);
}

- (void)fingerprintDone:(NSString *)account match:(BOOL)match result:(NSString *)result had:(BOOL)had
{
    Person *p = [_view person];
    BOOL same = p != nil && [p->account isEqualToString:account] && !_view->_busy && (_session == 0 || _view->_locked) && _setup == 0 &&
        [_window isVisible];
    NSTimeInterval again = 30;

    close(_fpCancel[0]);
    close(_fpCancel[1]);
    _fpCancel[0] = _fpCancel[1] = -1;
    _fpRunning = NO;
    if (had && match && same) {
        _view->_tries = 0;
        [_view->_password setString:@""];
        [self rememberPerson:p];
        _view->_busy = YES;
        _view->_fadeStart = [[NSDate date] retain];
        [_view startAnimating];
        [self performSelector:@selector(finishLogin:) withObject:p afterDelay:0.55];
        return;
    }
    if (had && [result isEqualToString:@"nomatch"]) {
        if (same)
            [_view say:NSLocalizedString(@"Fingerprint not recognized", @"") bad:YES];
        again = 2;
    } else if (had && [result isEqualToString:@"locked"]) {
        if (same)
            [_view say:NSLocalizedString(@"Too many fingerprint tries. Use your password.", @"") bad:YES];
        again = 24 * 3600;
    } else if (had && ([result isEqualToString:@"retry"] || [result isEqualToString:@"busy"])) {
        again = 2;
    }
    [_fpNext release];
    _fpNext = [[NSDate dateWithTimeIntervalSinceNow:again] retain];
}

- (void)startFingerprint:(Person *)p
{
    NSString *account = [[p->account copy] autorelease];
    int cancel;

    if (pipe(_fpCancel) != 0) {
        _fpCancel[0] = _fpCancel[1] = -1;
        return;
    }
    fcntl(_fpCancel[0], F_SETFD, FD_CLOEXEC);
    fcntl(_fpCancel[1], F_SETFD, FD_CLOEXEC);
    cancel = _fpCancel[0];
    _fpRunning = YES;
    [_fpArmed release];
    _fpArmed = [account retain];
    [account retain];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        char result[32] = "", prompt[256] = "";
        // the reader's own sentence: swipe or press, said the way that reader needs it
        BOOL had = fp_has_finger([account UTF8String]) != 0 && fp_prompt(prompt, sizeof(prompt)) == 0;
        BOOL match = NO;

        if (had) {
            NSString *text = [[NSString alloc] initWithUTF8String:prompt];
            dispatch_async(dispatch_get_main_queue(), ^{
                Person *now = [_view person];
                if (_fpRunning && now != nil && [now->account isEqualToString:account] && !_view->_busy)
                    [_view say:text bad:NO];
                [text release];
            });
            match = fp_verify_result([account UTF8String], 40, cancel, result, sizeof(result)) != 0;
        }
        NSString *r = [[NSString alloc] initWithUTF8String:result];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self fingerprintDone:account match:match result:r had:had];
            [r release];
            [account release];
        });
    });
}

// sobald das Fenster (wieder) zu sehen ist: Uhr richtig stellen, Fingerabdruck und Update-Stand im Sekundentakt ansehen
- (void)watchScreen
{
    if (![_window isVisible] || access(DARK_FILE, F_OK) == 0)
        return;
    [_view setNeedsDisplay:YES];
    if (_fpTimer == nil)
        _fpTimer = [NSTimer scheduledTimerWithTimeInterval:1 target:self selector:@selector(fingerprintTick:) userInfo:nil repeats:YES];
}

- (void)fingerprintTick:(NSTimer *)timer
{
    Person *p = [_view person];
    BOOL seen = [_window isVisible] && access(DARK_FILE, F_OK) != 0;
    BOOL idle = p != nil && (_session == 0 || _view->_locked) && _setup == 0 && !_view->_busy && seen;

    // ohne sichtbares Fenster gibt es nichts zu tun: erst watchScreen startet den Takt wieder
    if (!seen) {
        [_fpTimer invalidate];
        _fpTimer = nil;
    }
    if (_session == 0 && [_view checkUpdate])
        idle = NO;
    if (_fpRunning) {
        if (!idle || ![p->account isEqualToString:_fpArmed])
            [self cancelFingerprint];
        return;
    }
    if (!idle)
        return;
    if ([p->account isEqualToString:_fpArmed] && _fpNext != nil && [_fpNext timeIntervalSinceNow] > 0)
        return;
    [self startFingerprint:p];
}

- (void)submit:(LoginView *)view
{
    Person *p = [view person];

    if (_setup != 0 && p != nil && !view->_busy) {
        [self setupStep:p];
        return;
    }
    if (p == nil || view->_busy || view->_lockedUntil != nil)
        return;
    view->_busy = YES;
    [view startAnimating];
    [view setNeedsDisplay:YES];
    // the spinner draws once before the key derivation takes the main thread
    [self performSelector:@selector(checkPassword:) withObject:p afterDelay:0.05];
}

- (void)power:(const char *)flag
{
    char *argv[] = { (char *)"/bin/shutdown", (char *)flag, NULL };
    pid_t pid;

    if (posix_spawn(&pid, argv[0], NULL, NULL, argv, environ) != 0)
        [_view say:NSLocalizedString(@"That isn't available right now.", @"") bad:YES];
}

- (void)restart:(id)sender
{
    [self power:"-r"];
}

- (void)shutDown:(id)sender
{
    [self power:"-h"];
}

// people added or removed while the screen is up show at once, the selection stays on the same account
- (void)reloadPeople
{
    Person *cur = [_view person];
    NSString *was = cur != nil ? [[cur->account retain] autorelease] : nil;
    NSArray *people = loadPeople();
    NSUInteger keep = 0;

    if (_view->_locked) {   // gesperrt gibt es nur die Person der Sitzung
        NSMutableArray *mine = [NSMutableArray array];

        for (Person *p in people)
            if (p->uid == _sessionUid)
                [mine addObject:p];
        people = mine;
    }

    for (NSUInteger i = 0; i < [people count]; i++) {
        if ([((Person *)people[i])->account isEqualToString:was])
            keep = i;
    }
    [_view->_people release];
    _view->_people = [people retain];
    if (keep != _view->_current && !_view->_busy) {
        _view->_current = keep;
        [_view reset];
        [_view loadLook];
    }
    _view->_current = MIN(_view->_current, [people count] ? [people count] - 1 : 0);
    [_view setNeedsDisplay:YES];
}

// Restart or Shut Down from the session: its apps are asked to quit as on Log Out, then the machine goes down
- (void)powerRequest:(int)token flag:(const char *)flag recovery:(BOOL)recovery
{
    uint64_t state = 0;
    unsigned long long key;
    char *end;

    if (_session == 0 || _ending != NULL || notify_get_state(token, &state) != 0)
        return;
    key = strtoull(_mark + strlen(SESSION_KEY), &end, 16);
    if (state == 0 || state != (uint64_t)key)
        return;
    if (_watch != NULL) {
        dispatch_source_cancel(_watch);
        dispatch_release(_watch);
        _watch = NULL;
    }
    [self endSessionOf:_sessionUid sid:_session mark:_mark then:^{
        _session = 0;
        _mark[0] = '\0';
        unlink(SESSION_FILE);
        if (recovery) close(open(RECOVERY_FILE, O_CREAT | O_WRONLY, 0644));
        sync();
        [self power:flag];
    }];
}

- (void)watchPowerRequests
{
    int token;

    notify_register_dispatch(LOCK_NOTIFY, &token, dispatch_get_main_queue(), ^(int t) {
        [self lock];
    });
    notify_register_dispatch(CL_KEYBOARD_NEXT, &token, dispatch_get_main_queue(), ^(int t) {
        if (_session == 0 && _setup == 0)    // in der Sitzung schaltet die Menüleiste um
            [_view nextKeyboard];
    });
    notify_register_dispatch(POWER_STATE_NOTIFY, &token, dispatch_get_main_queue(), ^(int t) {
        [self watchScreen];
    });
    notify_register_dispatch(POWER_RESTART_NOTIFY, &token, dispatch_get_main_queue(), ^(int t) {
        [self powerRequest:t flag:"-r" recovery:NO];
    });
    notify_register_dispatch(POWER_SHUTDOWN_NOTIFY, &token, dispatch_get_main_queue(), ^(int t) {
        [self powerRequest:t flag:"-h" recovery:NO];
    });
    notify_register_dispatch(POWER_RECOVERY_NOTIFY, &token, dispatch_get_main_queue(), ^(int t) {
        [self powerRequest:t flag:"-r" recovery:YES];
    });
}

// every add, delete and rewrite renames a plist into the users folder, which writes the folder
- (void)watchUsers
{
    int fd = open(PDA_USERS, O_EVTONLY);

    if (fd < 0)
        return;
    _usersWatch = dispatch_source_create(DISPATCH_SOURCE_TYPE_VNODE, fd,
                                         DISPATCH_VNODE_WRITE | DISPATCH_VNODE_EXTEND | DISPATCH_VNODE_LINK, dispatch_get_main_queue());
    dispatch_source_set_event_handler(_usersWatch, ^{
        [self reloadPeople];
    });
    dispatch_source_set_cancel_handler(_usersWatch, ^{
        close(fd);
    });
    dispatch_resume(_usersWatch);
}

- (void)applicationDidFinishLaunching:(NSNotification *)note
{
    NSRect screen = [[NSScreen mainScreen] frame];
    NSString *last = [NSDictionary dictionaryWithContentsOfFile:LOGIN_PREFS][@"lastUserName"];
    NSArray *people = loadPeople();

    if (NSWidth(screen) < 100)
        screen = NSMakeRect(0, 0, 1280, 800);
    _view = [[LoginView alloc] initWithFrame:NSMakeRect(0, 0, NSWidth(screen), NSHeight(screen))];
    _view->_people = [people retain];
    _view->_update = -1;
    _view->_password = [[NSMutableString alloc] init];
    _view->_target = self;
    _view->_action = @selector(submit:);
    for (NSUInteger i = 0; i < [people count]; i++) {
        if ([((Person *)people[i])->account isEqualToString:last])
            _view->_current = i;
    }
    [_view loadKeyboards:nil];
    [_view loadLook];

    _window = [[LoginWindow alloc] initWithContentRect:screen styleMask:NSBorderlessWindowMask backing:NSBackingStoreBuffered defer:NO];
    [_window setLevel:NSScreenSaverWindowLevel];
    // ClokeOS: beim ersten Start (noch kein Konto, oder der Installer hat die Markierung gelegt) der Assistent
    if ([people count] == 0 || access(SETUP_MARK, F_OK) == 0) {
        SetupView *setup = [[[SetupView alloc] initWithFrame:[_view frame] backdrop:_view->_backdrop] autorelease];

        setup->target = self;
        setup->action = @selector(setupDone:);
        [_window setContentView:setup];
        [_window makeFirstResponder:setup];
    } else {
        [_window setContentView:_view];
        [_window makeFirstResponder:_view];
    }
    // eine Sperre, die eine abgestürzte Anmeldung hinterlassen hat, gilt weiter, bis ihre Sitzung beendet ist
    if (access(LOCK_FILE, F_OK) == 0)
        [self writeLock];
    [_window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
    [self watchUsers];
    [self watchPowerRequests];
    _fpCancel[0] = _fpCancel[1] = -1;
    [self watchScreen];
    [self endLeftoverSession];
}

// a session the last loginwindow started is still running when this one comes up after a crash,
// it ends before the login screen shows so none of its windows stay over it
- (void)endLeftoverSession
{
    unsigned uid = 0;
    int sid = 0;
    char mark[64] = "";
    FILE *f = fopen(SESSION_FILE, "r");

    if (f != NULL) {
        if (fscanf(f, "%u %d %63s", &uid, &sid, mark) != 3)
            uid = 0;
        fclose(f);
    }
    if (uid != 0)
        fprintf(stderr, "loginwindow: ending the session left by the last loginwindow\n");
    [self endSessionOf:(uid_t)uid sid:(pid_t)sid mark:mark then:^{
        unlink(SESSION_FILE);
        [self removeLock];
        [_window makeKeyAndOrderFront:nil];
        [NSApp activateIgnoringOtherApps:YES];
        [self watchScreen];
        [self autoLogin];
    }];
}

- (void)setupPrompt:(int)step hint:(NSString *)hint bad:(BOOL)bad
{
    _setup = step;
    [_view->_placeholder release];
    _view->_placeholder = [(step == 1 ? NSLocalizedString(@"New Password", @"") : NSLocalizedString(@"Verify Password", @"")) retain];
    [_view->_password setString:@""];
    [_view say:hint bad:bad];
    [_view setNeedsDisplay:YES];
}

// the first boot's password, set the way passwd and dscl set it, then the session starts
- (void)setupStep:(Person *)p
{
    NSString *typed = [[_view->_password copy] autorelease];
    CFMutableDictionaryRef rec;
    int ok, fd;

    if (_setup == 1) {
        if ([typed length] == 0) {
            [_view shake];
            return;
        }
        [_chosen release];
        _chosen = [typed retain];
        [self setupPrompt:2 hint:NSLocalizedString(@"Type it again to verify.", @"") bad:NO];
        return;
    }
    if (![typed isEqualToString:_chosen]) {
        [_view shake];
        [self setupPrompt:1 hint:NSLocalizedString(@"The passwords don't match.", @"") bad:YES];
        return;
    }
    rec = pda_copy_user([p->account UTF8String]);
    ok = rec != NULL && pda_set_password(rec, [_chosen UTF8String]) == 0 && pda_write_user(rec) == 0;
    if (rec)
        CFRelease(rec);
    [_chosen release];
    _chosen = nil;
    if (!ok) {
        [self setupPrompt:1 hint:NSLocalizedString(@"The password couldn't be saved.", @"") bad:YES];
        return;
    }
    fd = open(SETUP_DONE, O_WRONLY | O_CREAT, 0644);
    if (fd >= 0)
        close(fd);
    fd = open(AUTOLOGIN_DONE, O_WRONLY | O_CREAT, 0644);
    if (fd >= 0)
        close(fd);
    _setup = 0;
    [_view->_placeholder release];
    _view->_placeholder = nil;
    [_view->_password setString:@""];
    [self rememberPerson:p];
    [self finishLogin:p];
}

// test images only: boot-arg pd_test_password=PW sets the startup account's first password and marks setup done,
// so automated runs get past first boot. Without the boot-arg nothing changes
- (BOOL)presetSetupFor:(Person *)p
{
    static const char key[] = "pd_test_password=";
    char args[1024], pw[128];
    size_t len = sizeof(args) - 1, n;
    const char *v;
    CFMutableDictionaryRef rec;
    int ok, fd;

    if (sysctlbyname("kern.bootargs", args, &len, NULL, 0) != 0)
        return NO;
    args[len] = '\0';
    for (v = args; (v = strstr(v, key)) != NULL; v += 1)
        if (v == args || v[-1] == ' ')
            break;
    if (v == NULL)
        return NO;
    v += sizeof(key) - 1;
    n = strcspn(v, " ");
    if (n == 0 || n >= sizeof(pw))
        return NO;
    memcpy(pw, v, n);
    pw[n] = '\0';
    rec = pda_copy_user([p->account UTF8String]);
    ok = rec != NULL && pda_set_password(rec, pw) == 0 && pda_write_user(rec) == 0;
    if (rec)
        CFRelease(rec);
    if (!ok)
        return NO;
    fd = open(SETUP_DONE, O_WRONLY | O_CREAT, 0644);
    if (fd < 0)
        return NO;
    close(fd);
    return YES;
}

// the startup account goes straight to its session, at the first screen of a boot only
- (void)autoLogin
{
    NSString *name = [NSDictionary dictionaryWithContentsOfFile:AUTOLOGIN_PREFS][@"autoLoginUser"];
    int fd;

    // während eines Updates meldet sich niemand an, der Rechner startet danach ohnehin neu
    if (name == nil || [_view checkUpdate])
        return;
    for (NSUInteger i = 0; i < [_view->_people count]; i++) {
        Person *p = _view->_people[i];

        if (![p->account isEqualToString:name])
            continue;
        if (access(SETUP_DONE, F_OK) != 0 && ![self presetSetupFor:p]) {
            _view->_current = i;
            [_view loadLook];
            [self setupPrompt:1 hint:NSLocalizedString(@"Choose a password for this account.", @"") bad:NO];
            return;
        }
        fd = open(AUTOLOGIN_DONE, O_WRONLY | O_CREAT | O_EXCL, 0644);
        if (fd < 0)
            return;
        close(fd);
        _view->_current = i;
        [self rememberPerson:p];
        [self finishLogin:p];
        return;
    }
}

// ClokeOS: eine Einstellungsdatei zusammenführen und schreiben (als root), danach dem Besitzer geben
static void mergePrefs(NSString *path, NSDictionary *values, uid_t uid, gid_t gid)
{
    NSMutableDictionary *d = [NSMutableDictionary dictionaryWithContentsOfFile:path] ?: [NSMutableDictionary dictionary];
    NSString *dir = [path stringByDeletingLastPathComponent];

    for (NSString *k in values) {
        if (values[k] == [NSNull null])
            [d removeObjectForKey:k];
        else
            d[k] = values[k];
    }
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
    [d writeToFile:path atomically:YES];
    if (uid != 0) {
        chown([[dir stringByDeletingLastPathComponent] fileSystemRepresentation], uid, gid);
        chown([dir fileSystemRepresentation], uid, gid);
        chown([path fileSystemRepresentation], uid, gid);
    }
}

// ClokeOS: Ende des Assistenten. Konto (Administrator) anlegen, Sprache, Zeitzone, Rechnername und Erscheinungsbild
// setzen, die Markierung entfernen und das neue Konto gleich anmelden, wie macOS nach der Einrichtung.
- (void)setupDone:(SetupView *)setup
{
    NSString *account = setup->fields[1], *real = setup->fields[0], *password = setup->fields[2];
    Person *created = nil;
    NSString *host;
    NSDictionary *look;

    if (pda_create_user([account UTF8String], [real UTF8String], 0, "/bin/zsh", [password UTF8String], 1) != 0) {
        NSLog(@"loginwindow: account %@ couldn't be created: %s", account, strerror(errno));
        [setup showAccountError:NSLocalizedString(@"The account couldn't be created.", @"")];
        return;
    }
    for (Person *p in loadPeople()) {
        if ([p->account isEqualToString:account])
            created = p;
    }
    if (created == nil) {
        [setup showAccountError:NSLocalizedString(@"The account couldn't be created.", @"")];
        return;
    }

    // Sprache für das Anmeldefenster (systemweit) und für die Person
    mergePrefs(@"/Library/Preferences/.GlobalPreferences.plist",
               @{ @"AppleLanguages": @[ setup->language ],
                  @"AppleLocale": CLLocaleIdentifier(setup->language, setup->region) }, 0, 0);
    // die Tastatur gilt auch vor der Anmeldung; wer keine lateinischen Buchstaben hat, bekommt eine mit dazu (Passwörter, Adressen)
    NSArray *layouts = [CLKeyboardLatin(setup->keyboard) isEqualToString:setup->keyboard] ? @[ setup->keyboard ] : @[ setup->keyboard, @"US" ];
    NSDictionary *input = @{ @"Layouts": layouts, @"Current": setup->keyboard };
    mergePrefs(@"/Library/Preferences/org.clokeos.input.plist", input, 0, 0);
    mergePrefs([created->home stringByAppendingPathComponent:@"Library/Preferences/org.clokeos.input.plist"], input, created->uid, created->gid);
    look = setup->look == 1 ? @{ @"AppleInterfaceStyle": @"Dark", @"AppleInterfaceStyleSwitchesAutomatically": [NSNull null] }
         : setup->look == 2 ? @{ @"AppleInterfaceStyle": [NSNull null], @"AppleInterfaceStyleSwitchesAutomatically": @YES }
                            : @{ @"AppleInterfaceStyle": [NSNull null], @"AppleInterfaceStyleSwitchesAutomatically": [NSNull null] };
    NSMutableDictionary *mine = [NSMutableDictionary dictionaryWithDictionary:look];
    mine[@"AppleLanguages"] = @[ setup->language ];
    // PDs CFLocale nimmt das Gebietsschema (Datum, Uhrzeit, Zahlen) nur aus AppleLocale, nicht aus der Sprache
    mine[@"AppleLocale"] = CLLocaleIdentifier(setup->language, setup->region);
    mergePrefs([created->home stringByAppendingPathComponent:@"Library/Preferences/.GlobalPreferences.plist"], mine,
               created->uid, created->gid);

    // Zeitzone: /etc/localtime zeigt wie bei macOS (ab 10.13) nach /var/db/timezone/zoneinfo; PDs CFTimeZone erkennt die
    // Zone nur an genau diesem Pfad, sonst ist Foundation in GMT. Die Zonen bringt build.sh vom Mac mit.
    if (setup->zone != nil) {
        NSString *zonePath = [@"/var/db/timezone/zoneinfo" stringByAppendingPathComponent:setup->zone];
        if (access([zonePath fileSystemRepresentation], R_OK) == 0) {
            unlink("/etc/localtime");
            symlink([zonePath fileSystemRepresentation], "/etc/localtime");
            tzset();
        }
    }

    // Rechnername wie bei macOS aus dem Accountnamen; pd-set-hostname setzt ihn bei jedem Start
    host = [NSString stringWithFormat:@"%@-clokeos", account];
    [[host stringByAppendingString:@"\n"] writeToFile:@"/etc/clokeos-hostname" atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    sethostname([host UTF8String], (int)[host lengthOfBytesUsingEncoding:NSUTF8StringEncoding]);
    [[NSString stringWithFormat:@"127.0.0.1\tlocalhost %@\n::1\t\tlocalhost %@\n", host, host]
        writeToFile:@"/etc/hosts" atomically:YES encoding:NSUTF8StringEncoding error:NULL];

    unlink(SETUP_MARK);
    close(open(SETUP_DONE, O_WRONLY | O_CREAT, 0644));
    NSLog(@"loginwindow: setup created %@ (uid %u)", account, (unsigned)created->uid);

    [self reloadPeople];
    for (NSUInteger i = 0; i < [_view->_people count]; i++) {
        if ([((Person *)_view->_people[i])->account isEqualToString:account])
            _view->_current = i;
    }
    [_view loadLanguage:nil];
    [_view loadKeyboards:nil];
    [_view reset];
    [_view loadLook];
    [_window setContentView:_view];
    [_window makeFirstResponder:_view];
    [self rememberPerson:created];
    [self finishLogin:created];
}

@end

// a crash prints where it happened, the session log otherwise only sees loginwindow vanish
// Register für pc und Rahmenzeiger je Architektur
#if defined(__arm64__)
#define CLOKE_PC __pc
#define CLOKE_FP __fp
#else
#define CLOKE_PC __rip
#define CLOKE_FP __rbp
#endif
static void crashed(int sig, siginfo_t *info, void *context)
{
    void *frames[48];
    int count = backtrace(frames, 48);

    ucontext_t *uc = context;
    void *pc = (void *)uc->uc_mcontext->__ss.CLOKE_PC;
    Dl_info at;

    fprintf(stderr, "loginwindow: signal %d at %p\n", sig, info->si_addr);
    // the faulting instruction first, the backtrace below may not survive a corrupted stack
    if (dladdr(pc, &at) && at.dli_sname != NULL)
        fprintf(stderr, "  pc %s + %ld (%s)\n", at.dli_sname, (long)((char *)pc - (char *)at.dli_saddr), at.dli_fname);
    else
        fprintf(stderr, "  pc %p\n", pc);
    // callers from the saved frame pointers
    void **fp = (void **)uc->uc_mcontext->__ss.CLOKE_FP;

    for (int i = 0; i < 16 && fp != NULL && ((uintptr_t)fp & 7) == 0; i++) {
        void *ret = fp[1];

        if (dladdr(ret, &at) && at.dli_sname != NULL)
            fprintf(stderr, "  fp%-2d %s + %ld\n", i, at.dli_sname, (long)((char *)ret - (char *)at.dli_saddr));
        else
            fprintf(stderr, "  fp%-2d %p\n", i, ret);
        if ((void **)fp[0] <= fp)
            break;
        fp = (void **)fp[0];
    }
    fflush(stderr);
    for (int i = 0; i < count; i++) {
        Dl_info where;

        if (dladdr(frames[i], &where) && where.dli_sname != NULL)
            fprintf(stderr, "  %2d %s + %ld (%s)\n", i, where.dli_sname, (long)((char *)frames[i] - (char *)where.dli_saddr),
                    where.dli_fname ? where.dli_fname : "?");
        else
            fprintf(stderr, "  %2d %p\n", i, frames[i]);
    }
    signal(sig, SIG_DFL);
    raise(sig);
}


int main(int argc, const char *argv[])
{
    struct sigaction action = { 0 };
    stack_t altstack = { .ss_sp = malloc(1 << 16), .ss_size = 1 << 16 };

    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    NSApplication *app = [NSApplication sharedApplication];
    CLQuietAgent();
    LoginController *controller = [[LoginController alloc] init];

    sigaltstack(&altstack, NULL);
    action.sa_sigaction = crashed;
    action.sa_flags = SA_SIGINFO | SA_ONSTACK;
    sigaction(SIGSEGV, &action, NULL);
    sigaction(SIGBUS, &action, NULL);
    sigaction(SIGABRT, &action, NULL);
    sigaction(SIGILL, &action, NULL);
    sigaction(SIGTRAP, &action, NULL);
    signal(SIGPIPE, SIG_IGN);
    [app setDelegate:controller];
    [app run];
    [controller release];
    [pool release];
    return 0;
}

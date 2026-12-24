// InputPanes.m - ClokeOS: die Seiten „Tastatur“, „Maus“ und „Fingerabdruck & Passwort“
// Tastatur und Maus stehen in der Datei, die der Compositor liest (compositor/neuswc/libswc/input_conf.h); er bemerkt sie beim nächsten Ereignis.

#import "SettingsKit.h"
#import "AccountSheet.h"
#include "fp_client.h"
#include <Carbon/Carbon.h>

@interface SettingsView (Accounts)
- (NSDictionary *)me;
- (void)changePassword:(NSDictionary *)a;
- (void)accountsChanged;
@end

static struct {
    BOOL known, reader, enrolling;
    NSString *label;            // Name des Fingers, leer: keiner angelernt
    NSString *prompt;           // wie man den Leser berührt
    NSString *progress;
} finger;

// der Wert eines Reglers, solange er gezogen wird
static NSString *heldKey;
static double heldValue;

@implementation SettingsView (InputPanes)

// Ein Regler über einer Zeile der Compositor-Datei: beim Loslassen geschrieben. to und from rechnen zwischen Regler (0 bis 1) und Wert um
- (NSDictionary *)argonSlider:(NSString *)label low:(NSString *)low high:(NSString *)high key:(NSString *)key standard:(double)standard format:(NSString *)format
                           to:(double (^)(double v))to from:(double (^)(double pos))from
{
    double value = [PDArgonValue(key, [NSString stringWithFormat:format, standard]) doubleValue];

    return [self sliderRow:label low:low high:high value:[heldKey isEqualToString:key] ? heldValue : to(value) change:^(CGFloat v, BOOL dragging) {
        // die Voreinstellung ist leicht wiederzufinden
        if (fabs(v - to(standard)) < .025)
            v = to(standard);
        heldValue = v;
        heldKey = key;
        if (!dragging) {
            heldKey = nil;
            [self setArgon:key to:[NSString stringWithFormat:format, from(v)] standard:[NSString stringWithFormat:format, standard]];
        }
        [self setNeedsDisplay:YES];
    }];
}

#pragma mark Tastatur

// Carbon's keyboard layouts, choosing one selects it for every app and the compositor
- (NSDictionary *)keyboardLayoutRow
{
    NSArray *sources = [(NSArray *)TISCreateInputSourceList(NULL, false) autorelease];
    NSMutableArray *names = [NSMutableArray array];
    NSUInteger selected = 0;

    for (NSUInteger i = 0; i < [sources count]; i++) {
        TISInputSourceRef source = (TISInputSourceRef)sources[i];

        [names addObject:T((NSString *)TISGetInputSourceProperty(source, kTISPropertyLocalizedName))];
        if (CFBooleanGetValue(TISGetInputSourceProperty(source, kTISPropertyInputSourceIsSelected)))
            selected = i;
    }
    return [self popupRow:T(@"Keyboard layout") items:names selected:selected pick:^(NSUInteger i) {
        TISSelectInputSource((TISInputSourceRef)sources[i]);
        [self setNeedsDisplay:YES];
    }];
}

- (CGFloat)drawKeyboardAt:(CGFloat)y
{
    NSArray *caps = @[ @"", @"ctrl", @"esc", @"off" ];
    NSUInteger chosen = [caps indexOfObject:PDArgonValue(@"KEY_CAPS", @"")];
    NSArray *shortcuts = @[ @[ T(@"Search"), @"⌘ Space" ], @[ T(@"Lock Screen"), @"⌃ ⌘ Q" ], @[ T(@"Picture of the whole screen"), @"⇧ ⌘ 3" ],
                            @[ T(@"Screenshot options"), @"⇧ ⌘ 5" ], @[ T(@"Quit the application"), @"⌘ Q" ], @[ T(@"Close the window"), @"⌘ W" ],
                            @[ T(@"Minimize the window"), @"⌘ M" ] ];
    NSMutableArray *rows = [NSMutableArray array];

    y = [self noticeAt:y];
    y = [self card:@[
        // langsam 3 bis schnell 60 Zeichen je Sekunde, in gleich spürbaren Schritten
        [self argonSlider:T(@"Key repeat rate") low:T(@"Slow") high:T(@"Fast") key:@"KEY_REPEAT" standard:40 format:@"%.0f"
                       to:^double(double v) { return log(MAX(v, 3) / 3) / log(20); } from:^double(double p) { return 3 * pow(20, p); }],
        [self argonSlider:T(@"Delay until repeat") low:T(@"Long") high:T(@"Short") key:@"KEY_DELAY" standard:500 format:@"%.0f"
                       to:^double(double v) { return 1 - log(v / 180) / log(1500 / 180.); } from:^double(double p) { return 180 * pow(1500 / 180., 1 - p); }],
    ] at:y];
    y = [self title:T(@"Text Input") at:y];
    y = [self card:@[ [self keyboardLayoutRow] ] at:y];
    y = [self title:T(@"Modifier Keys") at:y];
    y = [self card:@[
        [self switchRow:T(@"Swap Option and Command") sub:T(@"For PC keyboards: the key next to the space bar becomes Command, as on a Mac keyboard.")
                     on:[PDArgonValue(@"KEY_SWAP", @"0") isEqualToString:@"1"] toggle:^(BOOL on) {
            [self setArgon:@"KEY_SWAP" to:on ? @"1" : @"0" standard:@"0"];
        }],
        [self popupRow:T(@"Caps Lock key") items:@[ T(@"Caps Lock"), T(@"Control"), T(@"Escape"), T(@"No action") ] selected:chosen == NSNotFound ? 0 : chosen pick:^(NSUInteger i) {
            [self setArgon:@"KEY_CAPS" to:caps[i] standard:@""];
        }],
    ] at:y];
    y = [self title:T(@"Shortcuts") at:y];
    for (NSArray *s in shortcuts)
        [rows addObject:[self valueRow:s[0] value:[s[1] stringByReplacingOccurrencesOfString:@"Space" withString:T(@"Space")]]];
    return [self card:rows at:y];
}

#pragma mark Maus

- (CGFloat)drawMouseAt:(CGFloat)y
{
    NSMutableArray *devices = [NSMutableArray array];
    BOOL left = [PDArgonValue(@"POINTER_LEFT", @"0") isEqualToString:@"1"];
    // zweifach je Viertel des Reglers, die Mitte ist die Voreinstellung
    double (^to)(double) = ^double(double v) { return MIN(MAX((log2(MAX(v, .01)) + 2) / 4, 0), 1); };
    double (^from)(double) = ^double(double p) { return pow(2, 4 * p - 2); };

    y = [self noticeAt:y];
    y = [self title:T(@"Pointer") at:y];
    y = [self card:@[
        [self argonSlider:T(@"Pointer speed") low:T(@"Slow") high:T(@"Fast") key:@"POINTER_SPEED" standard:1 format:@"%.2f" to:to from:from],
        [self switchRow:T(@"Pointer acceleration") sub:T(@"Fast movements carry the pointer further than slow ones.") on:![PDArgonValue(@"POINTER_ACCEL", @"1") hasPrefix:@"0"] toggle:^(BOOL on) {
            [self setArgon:@"POINTER_ACCEL" to:on ? @"1" : @"0" standard:@"1"];
        }],
        [self popupRow:T(@"Primary button") items:@[ T(@"Left"), T(@"Right") ] selected:left ? 1 : 0 pick:^(NSUInteger i) {
            [self setArgon:@"POINTER_LEFT" to:i == 1 ? @"1" : @"0" standard:@"0"];
        }],
    ] at:y];
    y = [self title:T(@"Scrolling") at:y];
    y = [self card:@[
        [self switchRow:T(@"Natural scrolling") sub:T(@"The content follows the movement of your finger.") on:[PDArgonValue(@"SCROLL_NATURAL", @"0") isEqualToString:@"1"] toggle:^(BOOL on) {
            [self setArgon:@"SCROLL_NATURAL" to:on ? @"1" : @"0" standard:@"0"];
        }],
        [self argonSlider:T(@"Scrolling speed") low:T(@"Slow") high:T(@"Fast") key:@"SCROLL_SPEED" standard:1 format:@"%.2f" to:to from:from],
    ] at:y];
    for (NSArray *d in PDInputDevices())
        [devices addObject:[self valueRow:d[0] value:d[1]]];
    if ([devices count] == 0)
        return y;
    y = [self title:T(@"Devices") at:y];
    return [self card:devices at:y];
}

#pragma mark Fingerabdruck und Passwort

- (void)loadFingers
{
    [self retain];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        char prompt[256] = "", label[64] = "";
        BOOL reader = fp_prompt(prompt, sizeof(prompt)) == 0;

        if (reader)
            fp_list(NULL, label, sizeof(label), NULL, 0);
        NSString *p = [[NSString alloc] initWithUTF8String:prompt], *l = [[NSString alloc] initWithUTF8String:label];

        dispatch_async(dispatch_get_main_queue(), ^{
            finger.known = YES;
            finger.reader = reader;
            [finger.prompt release];
            finger.prompt = p;
            [finger.label release];
            finger.label = l;
            [self display];
            [self release];
        });
    });
}

static void fingerLine(const char *line, void *ctx)
{
    // „Sample 3 of 10. <Hinweis>“: Zähler und Hinweis einzeln übersetzen
    int part = 0, all = 0, n = 0;
    NSString *text;
    SettingsView *view = ctx;

    if (sscanf(line, "Sample %d of %d. %n", &part, &all, &n) == 2 && n > 0)
        text = [[NSString alloc] initWithFormat:@"%@ %@", [NSString stringWithFormat:T(@"Sample %1$d of %2$d."), part, all], T([NSString stringWithUTF8String:line + n] ?: @"")];
    else
        text = [[NSString alloc] initWithUTF8String:line];

    dispatch_async(dispatch_get_main_queue(), ^{
        [finger.progress release];
        finger.progress = text;
        [view display];
    });
}

- (void)addFinger
{
    [AccountSheet symbol:@"fingerprint-pattern" tile:@"red"];
    [AccountSheet showTitle:T(@"Add a fingerprint.")
                    message:T(@"Enter your password. It is stored encrypted, so that the finger can unlock your account.")
                     fields:@[ @[ T(@"Password:"), @YES ] ] check:nil choices:nil pictures:nil selected:nil
                     button:T(@"Continue") destructive:NO accent:accent()
                     submit:^NSString *(NSArray *v, BOOL checked, NSInteger choice, NSString *picture) {
        // ob es stimmt, prüft der Fingerabdruckdienst
        NSMutableString *password = [v[0] mutableCopy];

        dispatch_async(dispatch_get_main_queue(), ^{ [self enroll:password]; });
        return nil;
    } done:nil];
}

- (void)enroll:(NSMutableString *)password
{
    finger.enrolling = YES;
    [finger.progress release];
    finger.progress = nil;
    [self setMessage:nil];
    [self setNeedsDisplay:YES];
    [self retain];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        char message[512] = "";
        int r = fp_enroll(NULL, "finger", [password UTF8String], fingerLine, self, message, sizeof(message));
        NSString *why = [[NSString alloc] initWithUTF8String:message];

        [password setString:@""];
        [password release];
        dispatch_async(dispatch_get_main_queue(), ^{
            finger.enrolling = NO;
            [self setMessage:r == 0 ? nil : [why length] > 0 ? T(why) : T(@"The fingerprint could not be added.")];
            [why release];
            [self loadFingers];
            [self display];
            [self release];
        });
    });
}

- (CGFloat)drawPasswordAt:(CGFloat)y
{
    NSDictionary *me = [self me];
    NSMutableArray *rows = [NSMutableArray array];

    y = [self noticeAt:y];
    y = [self title:T(@"Fingerprints") at:y];
    if (!finger.known) {
        [rows addObject:[self valueRow:T(@"Looking for a fingerprint reader…") value:nil]];
    } else if (!finger.reader) {
        [rows addObject:[self textRow:T(@"This computer has no fingerprint reader, or there is no driver for it yet.")]];
    } else if (finger.enrolling) {
        [rows addObject:[self textRow:T(@"Use the same finger for every sample.")]];
        [rows addObject:[self textRow:[finger.progress length] > 0 ? T(finger.progress) : [finger.prompt length] > 0 ? T(finger.prompt) : T(@"Touch the sensor.")]];
    } else if ([finger.label length] > 0) {
        [rows addObject:[self itemRow:T(@"Your fingerprint") sub:T(@"Unlocks the lock screen and logs you in.") icon:nil actions:@[
            action(T(@"Delete…"), YES, ^{
                [AccountSheet symbol:@"fingerprint-pattern" tile:@"red"];
                [AccountSheet showTitle:T(@"Delete the fingerprint?") message:T(@"From then on only your password unlocks this account.") fields:@[] check:nil
                                choices:nil pictures:nil selected:nil button:T(@"Delete") destructive:YES accent:accent()
                                 submit:^NSString *(NSArray *v, BOOL checked, NSInteger choice, NSString *picture) {
                    char message[512] = "";

                    return fp_delete(NULL, message, sizeof(message)) == 0 ? nil : T([NSString stringWithUTF8String:message]);
                } done:^{ [self loadFingers]; }];
            }),
        ]]];
    } else {
        [rows addObject:[self buttonRow:T(@"Add Fingerprint…") note:T(@"Unlock the lock screen and log in with your finger.") action:^{ [self addFinger]; }]];
    }
    y = [self card:rows at:y];

    y = [self title:T(@"Password") at:y];
    if (me != nil)
        y = [self card:@[ [self buttonRow:T(@"Change Password…") note:T(@"A password protects your account on the login and lock screens.") action:^{ [self changePassword:me]; }] ] at:y];
    return [self card:@[ [self pageRow:@"lock" value:nil], [self pageRow:@"users" value:nil] ] at:y];
}

@end

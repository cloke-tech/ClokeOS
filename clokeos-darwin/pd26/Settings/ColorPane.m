// ColorPane.m - Einstellungen, „Bildschirme“: Kalibrierung und HDR je Bildschirm (include/clokecolor.h)
// Gemessen wird im eigenen Programm (pd26/Calibration), aufgehoben wird die Farbe vom Compositor.
#import "SettingsKit.h"
#import "CLAsk.h"
#include "clokecolor.h"

static NSString *const tool = @"/System/Library/CoreServices/Calibration.app/Contents/MacOS/Calibration";
static struct cloke_color_screen screens[8];
static int screenCount;
static BOOL running;

static BOOL keep(int display, const struct cloke_color *color)
{
    struct cloke_color_screen got = { 0 };
    int s = ClokeColorOpen();
    BOOL ok = ClokeColorAsk(s, CLOKE_COLOR_KEEP, display, color, &got);

    if (s >= 0)
        close(s);
    return ok;
}

// wie sich der Bildschirm in seinen Daten nennt (EDID, Beschreibung FC), sonst nil
static NSString *screenName(const struct cloke_color_screen *s)
{
    for (int at = 54; at <= 108 && s->edid_length >= 128; at += 18) {
        const uint8_t *d = s->edid + at;
        char name[14] = "";
        int n = 0;

        if (d[0] || d[1] || d[2] || d[3] != 0xfc)
            continue;
        for (int i = 5; i < 18 && d[i] >= 32 && d[i] < 127; i++)
            name[n++] = (char)d[i];
        while (n > 0 && name[n - 1] == ' ')
            name[--n] = 0;
        return n > 0 ? [NSString stringWithUTF8String:name] : nil;
    }
    return nil;
}

// was die Notiz des Kalibrierungsprogramms sagt: "t=<Zeit> how=photo|eye|white gamma=…"
static NSString *state(const struct cloke_color *c)
{
    NSString *note = [NSString stringWithUTF8String:c->note] ?: @"", *day;
    NSDateFormatter *f;
    const char *t = strstr(c->note, "t=");

    if (!c->version || !(c->flags & CLOKE_COLOR_STAGE))
        return T(@"Not calibrated");
    if (t == NULL || atoll(t + 2) <= 0)
        return T(@"Calibrated");
    f = [[[NSDateFormatter alloc] init] autorelease];
    [f setDateStyle:NSDateFormatterLongStyle];
    [f setTimeStyle:NSDateFormatterNoStyle];
    day = [f stringFromDate:[NSDate dateWithTimeIntervalSince1970:atoll(t + 2)]];
    return [NSString stringWithFormat:[note rangeOfString:@"how=photo"].length ? T(@"Measured with a phone on %@")
                                    : [note rangeOfString:@"how=eye"].length   ? T(@"Compared by eye on %@")
                                                                               : T(@"White adjusted on %@"), day];
}

@implementation SettingsView (ColorPane)

- (void)loadColor
{
    int s = ClokeColorOpen();

    screenCount = 0;
    for (int i = 0; s >= 0 && i < 8; i++) {
        if (!ClokeColorAsk(s, CLOKE_COLOR_GET, i, NULL, &screens[i]))
            break;
        screenCount = i + 1;
        if (screenCount >= screens[i].count)
            break;
    }
    if (s >= 0)
        close(s);
}

- (void)calibrate:(int)display
{
    if (running)
        return;
    running = YES;
    CKRunTool(@[ tool, @"--display", [NSString stringWithFormat:@"%d", display] ], ^(NSString *line) { (void)line; }, ^(int status) {
        running = NO;
        if (status == -1)
            [self setMessage:T(@"The calibration assistant could not be opened.")];
        [self loadColor];
        [self setNeedsDisplay:YES];
    });
}

- (void)forgetColor:(int)display
{
    [CLAsk ask:T(@"Remove the calibration of this display?") message:T(@"The display then shows its colors unchanged again. To get the calibration back, you have to measure again.")
        symbol:@"palette" color:@"blue" go:T(@"Remove") destructive:YES cancel:T(@"Cancel") done:^(BOOL yes) {
        struct cloke_color c = screens[display].kept;

        if (!yes)
            return;
        c.flags &= ~(uint32_t)CLOKE_COLOR_STAGE;            // HDR bleibt, wie es ist
        c.note[0] = 0;
        if (c.flags == 0)
            memset(&c, 0, sizeof(c));
        [self setMessage:keep(display, &c) ? nil : T(@"The calibration could not be removed.")];
        [self loadColor];
        [self setNeedsDisplay:YES];
    }];
}

- (CGFloat)drawColorAt:(CGFloat)y
{
    NSMutableArray *rows = [NSMutableArray array];

    for (int i = 0; i < screenCount; i++) {
        const struct cloke_color_screen *s = &screens[i];
        NSString *name = T(@"Color Calibration");
        NSMutableArray *acts = [NSMutableArray array];

        if (!(s->able & CLOKE_CAN_STAGE))
            continue;
        if (screenCount > 1)
            name = [NSString stringWithFormat:@"%@ – %@", name, screenName(s) ?: [NSString stringWithFormat:T(@"Display %d"), i + 1]];
        if (s->kept.version && (s->kept.flags & CLOKE_COLOR_STAGE))
            [acts addObject:action(T(@"Remove"), YES, ^{ [self forgetColor:i]; })];
        [acts addObject:action(T(@"Calibrate…"), YES, ^{ [self calibrate:i]; })];
        [rows addObject:[self itemRow:name sub:state(&s->kept) icon:nil actions:acts]];
        if (s->able & CLOKE_CAN_HDR) {
            BOOL on = s->kept.version && (s->kept.flags & CLOKE_COLOR_HDR);
            struct cloke_color now = s->kept;

            [rows addObject:[self switchRow:T(@"High Dynamic Range (HDR)") sub:T(@"Brighter highlights and more colors for films and pictures made for it.") on:on toggle:^(BOOL to) {
                struct cloke_color c = now;

                c.version = CLOKE_COLOR_VERSION;
                c.flags = to ? c.flags | CLOKE_COLOR_HDR : c.flags & ~(uint32_t)CLOKE_COLOR_HDR;
                if (c.flags == 0)
                    memset(&c, 0, sizeof(c));
                if (!keep(i, &c))
                    [self setMessage:T(@"The display did not accept HDR.")];
                [self loadColor];
                [self setNeedsDisplay:YES];
            }]];
        }
    }
    return [rows count] ? [self card:rows at:y] : y;
}
@end

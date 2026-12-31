// main.m - ClokeOS: einen Bildschirm kalibrieren, bedient vom Handy (QR-Code) oder ohne
//
//   Calibration [--display N]
//
// Schritte: Foto der Messtafel mit dem Handy (chart.c) oder Vergleich mit dem Auge, Weiß neben dem Weiß des Handys, dunkelstes Grau,
// Vergleich vorher und nachher. Alles gilt dabei nur als Versuch und nur auf diesem Bildschirm (include/clokecolor.h); endet das
// Programm, wie auch immer, steht der Bildschirm wieder wie zuvor.
//
// Ein Telefon ist kein Messgerät. Die Tonkurven misst es trotzdem gut, denn dort wird nur im selben Foto verglichen. Weiß
// gleicht das Auge ab, die Grundfarben stehen in den Daten des Bildschirms.
#import <AppKit/AppKit.h>
#import "CLRegion.h"
#import "CLSymbols.h"
#import "PDUtility.h"
#include "chart.h"
#include "clmedia.h"
#include "clokeawake.h"
#include "phone.h"
#include "profile.h"
#include "qr.h"
#include <math.h>
#include <pthread.h>
#include <time.h>

__attribute__((used, section("__TEXT,__clokeos"))) static const char native[] = "1";

enum { START, PHOTO, EYE, WHITE, DARK, RESULT, OVER };
static const char *const names[] = { "start", "photo", "eye", "white", "dark", "result", "over" };
enum { WARM, PINK, SHADE, EYE_RED };                // Regler; EYE_RED + 1, + 2: Grün und Blau

// Stand der Dinge, von den Fäden des Webservers und vom Fenster benutzt
static struct {
    pthread_mutex_t lock;
    int step;
    struct wish wish;
    float eye[3];
    BOOL photo;                                     // gemessen mit dem Handy, sonst mit dem Auge
    BOOL phone, before, busy, save, saved, failed;
} S = { .lock = PTHREAD_MUTEX_INITIALIZER, .wish = { .dark = DARK_USUAL }, .eye = { 186, 186, 186 } };

static int display, sock = -1;
static struct cloke_color_screen screen;
static struct panel panel;
static struct chart chart;
static BOOL able, scaled, charted;                  // scaled: der Bildschirm läuft nicht in seiner eigenen Auflösung
static struct phone *phone;
static char awake[96];

@interface CalWindow : NSWindow
@end
@interface CalView : NSView {
    int _step;                                      // was gerade zu sehen ist
    struct { NSRect r; NSString *title; SEL act; BOOL main; } _buttons[4];
    struct { NSRect r; int which; } _knobs[3];
    int _buttonCount, _knobCount, _held;            // _held: Regler unter der Maus, -1 keiner
    NSRect _card, _choice, _share;
    BOOL _blink, _pending;
    NSTimer *_timer;
    CGImageRef _chart, _pictures[4];
    uint8_t _code[QR_MOST * QR_MOST];
    int _codeSize;
    unsigned _ink, _soft, _track, _fill, _main, _mainInk;
}
- (void)refresh;
@end
static CalView *view;

// --- Stand

static float *knob(int which)
{
    return which == WARM ? &S.wish.warm : which == PINK ? &S.wish.pink : which == SHADE ? &S.wish.dark : &S.eye[which - EYE_RED];
}
static float low(int which) { return which < SHADE ? -1 : which == SHADE ? DARK_USUAL : 140; }
static float high(int which) { return which < SHADE ? 1 : which == SHADE ? 45 : 225; }

static void set(int which, float v)
{
    *knob(which) = fminf(fmaxf(v, low(which)), high(which));
    if (which >= EYE_RED)
        response_power(&S.wish.tone[which - EYE_RED], logf(.5f) / logf(S.eye[which - EYE_RED] / 255));
}

static void forward(void)
{
    if (S.step == EYE) {
        S.wish.measured = true;
        S.photo = NO;
    }
    if (S.step >= EYE && S.step < RESULT)
        S.step++;
}

static void backward(void)
{
    S.failed = NO;
    if (S.step == WHITE)
        S.step = !S.wish.measured ? START : S.photo ? PHOTO : EYE;
    else if (S.step == EYE || S.step == PHOTO)
        S.step = START;
    else if (S.step == DARK || S.step == RESULT)
        S.step--;
    S.before = NO;
}

static char *photo(const uint8_t *data, size_t length)     // Faden des Webservers
{
    static const char *const words[] = { "good", "missing", "far", "close", "bright", "dim", "unsure" };
    struct reading r;
    int w = 0, h = 0;
    uint8_t *px;
    char *out = NULL;
    BOOL mine;

    pthread_mutex_lock(&S.lock);
    mine = S.step == PHOTO && !S.busy;
    S.busy = S.busy || mine;
    pthread_mutex_unlock(&S.lock);
    if (!mine)
        return strdup("{\"result\":\"busy\"}");
    px = length > 100 ? cl_still_data(data, length, 12000, &w, &h) : NULL;
    if (px != NULL) {
        enum chart_result got;

        for (size_t i = 0, n = (size_t)w * h; i < n; i++) {        // BGRA → RGB, an Ort und Stelle
            uint8_t b = px[i * 4], g = px[i * 4 + 1], q = px[i * 4 + 2];
            px[i * 3] = q, px[i * 3 + 1] = g, px[i * 3 + 2] = b;
        }
        got = chart_read(&chart, px, w, h, (size_t)w * 3, &r);
        free(px);
        fprintf(stderr, "Calibration: %d x %d, %s, Feld %d, Streuung %.1f, Muster %.2f, Gamma %.2f %.2f %.2f\n", w, h, words[got], r.field, r.spread, r.lines,
                r.gamma[0], r.gamma[1], r.gamma[2]);
        asprintf(&out, "{\"result\":\"%s\"}", words[got]);
        if (got == CHART_GOOD) {
            pthread_mutex_lock(&S.lock);
            if (S.step == PHOTO) {
                memcpy(S.wish.tone, r.channel, sizeof(r.channel));
                S.wish.measured = true;
                S.photo = YES;
                S.step = WHITE;
            }
            pthread_mutex_unlock(&S.lock);
        }
    } else {
        out = strdup("{\"result\":\"unreadable\"}");
    }
    pthread_mutex_lock(&S.lock);
    S.busy = NO;
    pthread_mutex_unlock(&S.lock);
    dispatch_async(dispatch_get_main_queue(), ^{ [view refresh]; });
    return out;
}

static char *answer(const char *what, const char *query, const uint8_t *body, size_t length)
{
    char *out = NULL;
    BOOL changed = YES, known = YES;

    if (strcmp(what, "photo") == 0)
        return photo(body, length);
    pthread_mutex_lock(&S.lock);
    if (strcmp(what, "state") == 0) {
        changed = !S.phone;
        S.phone = YES;
        if (S.step == START && able && phone_number(query, "hello", 0, 1, 0) > 0) {
            S.step = scaled ? WHITE : PHOTO;
            changed = YES;
        }
    } else if (strcmp(what, "set") == 0) {
        if (S.step == WHITE) {
            set(WARM, (float)phone_number(query, "warm", -1, 1, S.wish.warm));
            set(PINK, (float)phone_number(query, "pink", -1, 1, S.wish.pink));
        } else if (S.step == DARK) {
            set(SHADE, (float)phone_number(query, "dark", 0, 255, S.wish.dark));
        }
    } else if (strcmp(what, "compare") == 0) {
        S.before = S.step == RESULT && phone_number(query, "before", 0, 1, 0) > 0;
    } else if (strcmp(what, "next") == 0 && (S.step == WHITE || S.step == DARK)) {
        forward();
    } else if (strcmp(what, "back") == 0 && S.step >= WHITE && S.step < OVER) {
        backward();
    } else if (strcmp(what, "save") == 0 && S.step == RESULT) {
        S.save = YES;
    } else if (strcmp(what, "discard") == 0 && S.step == RESULT) {
        S.step = OVER;
    } else {
        known = strcmp(what, "next") == 0 || strcmp(what, "back") == 0 || strcmp(what, "save") == 0 || strcmp(what, "discard") == 0;
        changed = NO;
    }
    if (known)
        asprintf(&out, "{\"step\":\"%s\",\"warm\":%.3f,\"pink\":%.3f,\"dark\":%.1f,\"before\":%s,\"saved\":%s,\"failed\":%s}", names[S.step], S.wish.warm, S.wish.pink,
                 S.wish.dark, S.before ? "true" : "false", S.saved ? "true" : "false", S.failed ? "true" : "false");
    pthread_mutex_unlock(&S.lock);
    if (changed)
        dispatch_async(dispatch_get_main_queue(), ^{ [view refresh]; });
    return out;
}

// --- Seite für das Handy

static NSDictionary *words(void)
{
    return @{
        @"connecting": NSLocalizedString(@"Waiting for the computer…", @""),
        @"photo": NSLocalizedString(@"Take a Photo of the Display", @""),
        @"photo1": NSLocalizedString(@"Hold the phone straight in front of the display, so that the pattern fills about half of the picture.", @""),
        @"photo2": NSLocalizedString(@"All four corner marks have to be visible.", @""),
        @"photo3": NSLocalizedString(@"Keep lamps and windows from reflecting in the display.", @""),
        @"take": NSLocalizedString(@"Take Photo", @""),
        @"sending": NSLocalizedString(@"Sending the photo…", @""),
        @"measuring": NSLocalizedString(@"Measuring…", @""),
        @"missing": NSLocalizedString(@"The pattern was not found. All four corner marks have to be in the picture, sharp and uncovered.", @""),
        @"far": NSLocalizedString(@"The pattern is too small in the photo. Move a little closer.", @""),
        @"close": NSLocalizedString(@"The photo shows single pixels of the display. Move a little further away.", @""),
        @"bright": NSLocalizedString(@"The photo is too bright. Tap the pattern in the camera’s preview so that it adjusts, then try again.", @""),
        @"dim": NSLocalizedString(@"The photo is too dark. Turn up the display’s brightness and try again.", @""),
        @"unsure": NSLocalizedString(@"The measurements do not agree. Hold the phone still, avoid reflections and try again.", @""),
        @"unreadable": NSLocalizedString(@"This file cannot be read as a photo.", @""),
        @"busy": NSLocalizedString(@"The last photo is still being measured.", @""),
        @"unsent": NSLocalizedString(@"The photo did not arrive. Check the connection and try again.", @""),
        @"eye": NSLocalizedString(@"Continue on the Computer", @""),
        @"eye1": NSLocalizedString(@"This step works without the phone. Follow the instructions on the display.", @""),
        @"white": NSLocalizedString(@"Match the White", @""),
        @"white1": NSLocalizedString(@"Hold the phone next to the white area on the display. Move the sliders until both look the same.", @""),
        @"white2": NSLocalizedString(@"First turn off Night Shift, True Tone and other color filters on the phone.", @""),
        @"cooler": NSLocalizedString(@"Cooler", @""),
        @"warmer": NSLocalizedString(@"Warmer", @""),
        @"greener": NSLocalizedString(@"Greener", @""),
        @"pinker": NSLocalizedString(@"Pinker", @""),
        @"level": NSLocalizedString(@"Brightness of This White", @""),
        @"dark": NSLocalizedString(@"Find the Darkest Gray", @""),
        @"dark1": NSLocalizedString(@"A square blinks in the middle of the display. If you cannot see it, move the slider to the right until you just can.", @""),
        @"darker": NSLocalizedString(@"Darker", @""),
        @"brighter": NSLocalizedString(@"Brighter", @""),
        @"result": NSLocalizedString(@"Compare the Result", @""),
        @"result1": NSLocalizedString(@"Look at the display and switch between before and after.", @""),
        @"before": NSLocalizedString(@"Before", @""),
        @"after": NSLocalizedString(@"After", @""),
        @"save": NSLocalizedString(@"Save", @""),
        @"discard": NSLocalizedString(@"Discard", @""),
        @"back": NSLocalizedString(@"Back", @""),
        @"next": NSLocalizedString(@"Continue", @""),
        @"failed": NSLocalizedString(@"The calibration could not be saved.", @""),
        @"saved": NSLocalizedString(@"The display is calibrated.", @""),
        @"discarded": NSLocalizedString(@"The display stays as it was.", @""),
        @"closing": NSLocalizedString(@"You can close this page.", @""),
        @"lost": NSLocalizedString(@"The assistant on the computer is no longer open.", @""),
    };
}

static NSString *quoted(NSString *s)                        // für JavaScript mitten in der Seite: alles Besondere als \uXXXX
{
    NSMutableString *out = [NSMutableString stringWithString:@"\""];

    for (NSUInteger i = 0; i < [s length]; i++) {
        unichar c = [s characterAtIndex:i];

        if ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == ' ' || c == ',' || c == '.')
            [out appendFormat:@"%c", (char)c];
        else
            [out appendFormat:@"\\u%04x", c];
    }
    [out appendString:@"\""];
    return out;
}

static NSString *page(void)
{
    NSString *file = [[NSBundle mainBundle] pathForResource:@"page" ofType:@"html"];
    NSMutableString *s = file ? [NSMutableString stringWithContentsOfFile:file encoding:NSUTF8StringEncoding error:NULL] : nil, *t = [NSMutableString stringWithString:@"{"];
    NSString *lang = [[[NSBundle mainBundle] preferredLocalizations] firstObject] ?: @"en";
    NSDictionary *all = words();

    for (NSString *k in all)
        [t appendFormat:@"%@%@:%@", [t length] > 1 ? @"," : @"", quoted(k), quoted(all[k])];
    [t appendString:@"}"];
    [s replaceOccurrencesOfString:@"/*TEXTS*/{}" withString:t options:0 range:NSMakeRange(0, [s length])];
    [s replaceOccurrencesOfString:@"lang=\"en\"" withString:[NSString stringWithFormat:@"lang=\"%@\"", lang] options:0 range:NSMakeRange(0, [s length])];
    return s;
}

// --- Zeichnen

static NSColor *rgb(unsigned c) { return [NSColor colorWithDeviceRed:(c >> 16 & 255) / 255. green:(c >> 8 & 255) / 255. blue:(c & 255) / 255. alpha:1]; }

static NSDictionary *style(CGFloat size, int weight, unsigned color)
{
    return PDText(CLFont(size, weight), rgb(color));
}

static CGFloat height(NSString *s, CGFloat width, NSDictionary *a)
{
    return ceil(NSHeight([s boundingRectWithSize:NSMakeSize(width, 1000) options:NSStringDrawingUsesLineFragmentOrigin attributes:a]));
}

static CGFloat para(NSString *s, CGFloat x, CGFloat y, CGFloat width, NSDictionary *a)      // zeichnet umgebrochen, zurück die Unterkante
{
    CGFloat h = height(s, width, a);

    [s drawInRect:NSMakeRect(x, y, width, h + 4) withAttributes:a];
    return y + h;
}

static CGImageRef image_of(void *bgra, size_t w, size_t h, void (*release)(void *, const void *, size_t))
{
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGDataProviderRef from = CGDataProviderCreateWithData(NULL, bgra, w * h * 4, release);
    CGImageRef i = CGImageCreate(w, h, 8, 32, w * 4, space, (CGBitmapInfo)kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little, from, NULL, NO, kCGRenderingIntentDefault);

    CGDataProviderRelease(from);
    CGColorSpaceRelease(space);
    return i;
}

static void release_px(void *info, const void *data, size_t size) { (void)info, (void)size; free((void *)data); }

static void draw_image(CGImageRef i, NSRect r, BOOL exact)                                   // in einer gekippten Ansicht aufrecht
{
    CGContextRef c = [[NSGraphicsContext currentContext] graphicsPort];

    if (i == NULL)
        return;
    CGContextSaveGState(c);
    CGContextSetInterpolationQuality(c, exact ? kCGInterpolationNone : kCGInterpolationHigh);
    CGContextTranslateCTM(c, NSMinX(r), NSMaxY(r));
    CGContextScaleCTM(c, 1, -1);
    CGContextDrawImage(c, CGRectMake(0, 0, NSWidth(r), NSHeight(r)), i);
    CGContextRestoreGState(c);
}

@implementation CalWindow
- (BOOL)canBecomeKeyWindow { return YES; }
- (BOOL)canBecomeMainWindow { return YES; }
@end

@implementation CalView

- (BOOL)isFlipped { return YES; }
- (BOOL)isOpaque { return NO; }
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)e { (void)e; return YES; }

- (void)button:(NSString *)title act:(SEL)act main:(BOOL)main
{
    _buttons[_buttonCount].title = title;
    _buttons[_buttonCount].act = act;
    _buttons[_buttonCount++].main = main;
}

- (NSString *)title
{
    switch (_step) {
    case START: return NSLocalizedString(@"Calibrate Display", @"");
    case EYE: return NSLocalizedString(@"Compare by Eye", @"");
    case WHITE: return NSLocalizedString(@"Match the White", @"");
    case DARK: return NSLocalizedString(@"Find the Darkest Gray", @"");
    case RESULT: return NSLocalizedString(@"Compare the Result", @"");
    default: return S.saved ? NSLocalizedString(@"The display is calibrated.", @"") : NSLocalizedString(@"The display stays as it was.", @"");
    }
}

- (NSString *)message
{
    switch (_step) {
    case START:
        if (!able)
            return NSLocalizedString(@"The colors of this display cannot be changed at the moment.", @"");
        if (scaled)
            return [NSString stringWithFormat:NSLocalizedString(@"The display runs at %1$d × %2$d, its own resolution is %3$d × %4$d. Tones can only be measured at its own resolution. You can still match the white.", @""),
                    (int)screen.width, (int)screen.height, panel.width, panel.height];
        if (phone == NULL)
            return NSLocalizedString(@"This computer is not connected to a network, so a phone cannot help. You can compare by eye instead.", @"");
        return NSLocalizedString(@"The phone measures the display: first with a photo of a test pattern, then by comparing white. It has to be on the same network as this computer.", @"");
    case EYE: return NSLocalizedString(@"Look from a distance or squint. Move each slider until the square in the middle is as bright as the pattern around it.", @"");
    case WHITE: return S.phone ? NSLocalizedString(@"Hold the phone next to the white area. Move the sliders here or on the phone until both look the same.", @"")
                               : NSLocalizedString(@"Move the sliders until the white looks neutral, like paper in daylight.", @"");
    case DARK: return NSLocalizedString(@"A square blinks in the middle of the display. If you cannot see it, move the slider to the right until you just can.", @"");
    case RESULT:
        if (S.failed)
            return NSLocalizedString(@"The calibration could not be saved.", @"");
        if (S.wish.measured) {
            NSString *n[4];

            for (int k = 0; k < 4; k++)
                n[k] = CLDecimal([NSString stringWithFormat:@"%.2f", k < 3 ? logf(.5f) / logf(response_code(&S.wish.tone[k], .5f) / 255) : 2.2]);
            return [NSString stringWithFormat:NSLocalizedString(@"Switch between before and after. Measured gamma: red %1$@, green %2$@, blue %3$@. Now it is %4$@ for all three.", @""), n[0], n[1], n[2], n[3]];
        }
        return NSLocalizedString(@"Switch between before and after.", @"");
    default: return @"";
    }
}

static CGFloat button_width(NSString *t) { return ceil([t sizeWithAttributes:style(14, 600, 0)].width) + 36; }

// Karte, Regler und Knöpfe an ihren Platz
- (void)place
{
    NSRect b = [self bounds];
    CGFloat w = MIN(NSWidth(b) - 60, 720), h, x, y;
    BOOL dark = PDDark();

    _buttonCount = _knobCount = 0;
    _card = _choice = _share = NSZeroRect;
    switch (_step) {                                // je Schritt eigene, farblose Töne: neben einer Messung stört jede Farbe
    case WHITE: _fill = 0xf1f1f2, _ink = 0x1b1b1d, _soft = 0x55555b, _track = 0xc9c9cd, _main = 0x1b1b1d, _mainInk = 0xffffff; break;
    case DARK: _fill = 0x0c0c0d, _ink = 0x8c8c92, _soft = 0x77777d, _track = 0x2a2a2d, _main = 0x3a3a3d, _mainInk = 0xd0d0d4; break;
    case START: _fill = dark ? 0x2a2a2e : 0xffffff, _ink = dark ? 0xf2f2f4 : 0x1b1b1d, _soft = dark ? 0xb0b0b8 : 0x5c5c64, _track = dark ? 0x48484e : 0xe6e6ea, _main = 0, _mainInk = 0xffffff; break;
    default: _fill = 0x242427, _ink = 0xf2f2f4, _soft = 0xb0b0b8, _track = 0x4a4a50, _main = 0xf2f2f4, _mainInk = 0x1b1b1d; break;
    }
    if (_step == PHOTO || _step == OVER)
        return;
    if (_step == START) {
        BOOL code = able && phone != NULL;

        [self button:NSLocalizedString(@"Cancel", @"") act:@selector(cancel:) main:NO];
        if (able)
            [self button:code ? NSLocalizedString(@"Continue Without Phone", @"") : NSLocalizedString(@"Continue", @"") act:@selector(alone:) main:!code];
        if (code && S.phone)
            [self button:NSLocalizedString(@"Continue with Phone", @"") act:@selector(together:) main:YES];
        w = MIN(NSWidth(b) - 60, code ? 780 : 560);
        h = code ? 392 : 40 + 38 + height([self message], w - 80, style(14, 400, 0)) + 90;
    } else {
        [self button:NSLocalizedString(@"Back", @"") act:@selector(back:) main:NO];
        if (_step == RESULT) {
            [self button:NSLocalizedString(@"Discard", @"") act:@selector(discard:) main:NO];
            [self button:NSLocalizedString(@"Save", @"") act:@selector(save:) main:YES];
        } else {
            [self button:NSLocalizedString(@"Continue", @"") act:@selector(next:) main:YES];
        }
        h = 24 + 26 + height([self message], w - 56, style(13.5, 400, 0)) + 16 + (_step == WHITE ? 92 : _step == DARK ? 46 : 0) + 34 + 22;
        if (_step == RESULT && panel.colors)
            h += 40;
    }
    _card = NSMakeRect(floor(NSMidX(b) - w / 2), _step == START ? floor(NSMidY(b) - h / 2) : NSMaxY(b) - h - 34, w, h);
    if (_step == WHITE || _step == DARK) {
        y = NSMinY(_card) + 24 + 26 + height([self message], w - 56, style(13.5, 400, 0)) + 14;
        for (int i = 0; i < (_step == WHITE ? 2 : 1); i++, y += 46) {
            _knobs[_knobCount].r = NSMakeRect(NSMinX(_card) + 28, y, w - 56, 42);
            _knobs[_knobCount++].which = _step == WHITE ? WARM + i : SHADE;
        }
    }
    if (_step == EYE)
        for (int i = 0; i < 3; i++) {
            NSRect g = [self group:i];

            _knobs[_knobCount].r = NSMakeRect(NSMinX(g), NSMaxY(g) + 10, NSWidth(g), 42);
            _knobs[_knobCount++].which = EYE_RED + i;
        }
    x = NSMaxX(_card) - (_step == START ? 32 : 28);
    y = NSMaxY(_card) - (_step == START ? 62 : 56);
    for (int i = _buttonCount - 1; i >= 0; i--) {
        CGFloat bw = button_width(_buttons[i].title);

        _buttons[i].r = NSMakeRect(x - bw, y, bw, 34);
        x -= bw + 10;
    }
    if (_step == RESULT) {
        CGFloat a = MAX(button_width(NSLocalizedString(@"Before", @"")), button_width(NSLocalizedString(@"After", @"")));

        _choice = NSMakeRect(NSMinX(_card) + 28, y, 2 * a, 34);
        if (panel.colors)
            _share = NSMakeRect(NSMinX(_card) + 28, y - 44, w - 56, 26);
    }
}

- (NSRect)group:(int)i                              // Vergleichsfeld einer Farbe
{
    NSRect b = [self bounds];
    CGFloat w = floor(MIN((NSWidth(b) - 200) / 3, 340) / 6) * 6, h = floor(MIN(NSHeight(b) * .4, w * .8) / 6) * 6, all = 3 * w + 100;

    return NSMakeRect(floor((NSWidth(b) - all) / 2) + i * (w + 50), floor(MAX(30, (NSHeight(b) - 250 - h) / 2)), w, h);
}

- (CGFloat)scale { CGFloat s = [[self window] backingScaleFactor]; return s > 0 ? s : 1; }

- (void)drawEye
{
    CGFloat s = [self scale];

    [rgb(0xbababa) setFill];
    NSRectFill([self bounds]);
    for (int k = 0; k < 3; k++) {
        NSRect g = [self group:k], in = NSInsetRect(g, NSWidth(g) / 3, NSHeight(g) / 3);
        size_t w = (size_t)(NSWidth(g) * s), h = (size_t)(NSHeight(g) * s);
        uint32_t *px = malloc(w * h * 4), full = 0xff000000u | 255u << (16 - 8 * k);
        CGImageRef i;

        if (px == NULL)
            continue;
        for (size_t y = 0; y < h; y++)
            for (size_t x = 0; x < w; x++)
                px[y * w + x] = y & 1 ? 0xff000000u : full;
        i = image_of(px, w, h, release_px);
        draw_image(i, g, YES);
        CGImageRelease(i);
        [rgb((unsigned)lrintf(S.eye[k]) << (16 - 8 * k)) setFill];
        NSRectFill(in);
    }
}

// zum Vergleichen: Verläufe, Farben, die jeder kennt (Haut, Laub, Himmel), und Bilder
- (void)drawPicture
{
    static const unsigned known[] = { 0x3d2519, 0x5c3a28, 0x8a5a3c, 0xb17a55, 0xd29c77, 0xe8bfa0, 0xf4dcc8, 0x2f4a26, 0x5b7a35, 0x9fb868, 0x35608f, 0x6fa3cf, 0xbcd8ec,
                                      0x8e1f1f, 0xc9a227, 0x7a7a7a };
    enum { KNOWN = sizeof(known) / sizeof(known[0]) };
    NSRect b = [self bounds];
    CGFloat band = 30, y = 0;

    [rgb(0x7a7a7a) setFill];
    NSRectFill(b);
    for (int row = 0; row < 5; row++, y += band)    // Grau glatt, Grau in Stufen, dann die drei Farben
        for (int i = 0; i < 256; i++) {
            CGFloat x0 = floor(NSWidth(b) * i / 256), x1 = floor(NSWidth(b) * (i + 1) / 256);
            unsigned v = row == 1 ? (unsigned)(i / 16 * 17) : (unsigned)i;

            [rgb(row < 2 ? v * 0x10101 : v << (16 - 8 * (row - 2))) setFill];
            NSRectFill(NSMakeRect(x0, y, x1 - x0, band));
        }
    for (int i = 0; i < KNOWN; i++) {
        CGFloat x0 = floor(NSWidth(b) * i / KNOWN), x1 = floor(NSWidth(b) * (i + 1) / KNOWN);

        [rgb(known[i]) setFill];
        NSRectFill(NSMakeRect(x0, y, x1 - x0, 64));
    }
    y += 64;
    for (int i = 0; i < 4; i++) {
        CGFloat x0 = floor(NSWidth(b) * i / 4), x1 = floor(NSWidth(b) * (i + 1) / 4);
        NSRect r = NSMakeRect(x0, y, x1 - x0, NSMaxY(b) - y);

        if (_pictures[i] != NULL) {
            CGFloat iw = CGImageGetWidth(_pictures[i]), ih = CGImageGetHeight(_pictures[i]), k = MAX(NSWidth(r) / iw, NSHeight(r) / ih);

            [NSGraphicsContext saveGraphicsState];
            NSRectClip(r);
            draw_image(_pictures[i], NSMakeRect(NSMidX(r) - iw * k / 2, NSMidY(r) - ih * k / 2, iw * k, ih * k), NO);
            [NSGraphicsContext restoreGraphicsState];
        }
    }
}

- (void)drawStart
{
    CGFloat x = NSMinX(_card) + 40, y = NSMinY(_card) + 40, w = NSWidth(_card) - 80;
    BOOL code = able && phone != NULL;

    if (code)
        w -= 290;
    y = para([self title], x, y, w, style(24, 700, _ink)) + 14;
    y = para([self message], x, y, w, style(14, 400, _soft)) + 14;
    if (!code)
        return;
    y = para(NSLocalizedString(@"The photo stays on this computer and is deleted right after measuring. A phone does not replace a measuring device, but it evens out tones and white.", @""),
             x, y, w, style(12, 400, _soft));

    CGFloat m = MAX(3, floor(232 / (_codeSize + 8))), side = m * (_codeSize + 8), cx = NSMaxX(_card) - 40 - side, cy = NSMinY(_card) + 34;
    NSString *hint = NSLocalizedString(@"Scan this code with the phone’s camera.", @"");
    NSDictionary *a = style(12.5, 600, _ink);

    PDFillRounded(NSMakeRect(cx, cy, side, side), 14, [NSColor whiteColor]);
    [rgb(0) setFill];
    for (int j = 0; j < _codeSize; j++)
        for (int i = 0; i < _codeSize; i++)
            if (_code[j * QR_MOST + i])
                NSRectFill(NSMakeRect(cx + (i + 4) * m, cy + (j + 4) * m, m, m));
    para(hint, cx, cy + side + 10, side, a);
}

- (void)drawRect:(NSRect)dirty
{
    NSRect b = [self bounds];

    (void)dirty;
    pthread_mutex_lock(&S.lock);
    switch (_step) {
    case START: case OVER: [rgb(PDDark() ? 0x19191c : 0xd4d4d9) setFill]; NSRectFill(b); break;
    case PHOTO:
        [rgb(0xbababa) setFill];
        NSRectFill(b);
        draw_image(_chart, b, YES);
        break;
    case EYE: [self drawEye]; break;
    case WHITE: [rgb(0xffffff) setFill]; NSRectFill(b); break;
    case DARK:
        [rgb(0) setFill];
        NSRectFill(b);
        [rgb(_blink ? (unsigned)DARK_USUAL * 0x10101 : 0) setFill];
        NSRectFill([self square]);
        break;
    case RESULT: [self drawPicture]; break;
    }
    if (_step == OVER) {
        NSDictionary *a = style(22, 600, PDDark() ? 0xf2f2f4 : 0x1b1b1d);
        CGFloat tw = [[self title] sizeWithAttributes:a].width;

        if (S.saved)
            CLDrawSymbol(@"circle-check", NSMakeRect(NSMidX(b) - 32, NSMidY(b) - 84, 64, 64), CLAccent(), CLSymbolLine, 0);
        [[self title] drawAtPoint:NSMakePoint(floor(NSMidX(b) - tw / 2), NSMidY(b)) withAttributes:a];
    }
    if (!NSIsEmptyRect(_card)) {
        PDFillRounded(_card, 22, rgb(_fill));
        if (_step == START) {
            [self drawStart];
        } else {
            CGFloat y = para([self title], NSMinX(_card) + 28, NSMinY(_card) + 20, NSWidth(_card) - 56, style(17, 700, _ink)) + 5;

            para([self message], NSMinX(_card) + 28, y, NSWidth(_card) - 56, style(13.5, 400, S.failed ? 0xff8a80 : _soft));
        }
    }
    for (int i = 0; i < _knobCount; i++)
        [self drawKnob:i];
    for (int i = 0; i < _buttonCount; i++) {
        NSRect r = _buttons[i].r;
        BOOL main = _buttons[i].main;
        NSDictionary *a = style(14, 600, main ? _mainInk : _ink);
        NSSize s = [_buttons[i].title sizeWithAttributes:a];

        PDFillRounded(r, NSHeight(r) / 2, main && _main == 0 ? CLAccent() : rgb(main ? _main : _track));
        [_buttons[i].title drawAtPoint:NSMakePoint(floor(NSMidX(r) - s.width / 2), floor(NSMidY(r) - s.height / 2)) withAttributes:a];
    }
    if (_step == RESULT) {
        NSRect half = NSMakeRect(NSMinX(_choice), NSMinY(_choice), NSWidth(_choice) / 2, NSHeight(_choice));

        PDFillRounded(_choice, 17, rgb(0x38383c));
        PDFillRounded(NSInsetRect(S.before ? half : NSOffsetRect(half, NSWidth(half), 0), 3, 3), 14, rgb(0x6a6a72));
        for (int i = 0; i < 2; i++) {
            NSString *t = i ? NSLocalizedString(@"After", @"") : NSLocalizedString(@"Before", @"");
            NSDictionary *a = style(14, 600, _ink);
            NSSize s = [t sizeWithAttributes:a];

            [t drawAtPoint:NSMakePoint(floor(NSMinX(half) + i * NSWidth(half) + (NSWidth(half) - s.width) / 2), floor(NSMidY(half) - s.height / 2)) withAttributes:a];
        }
        if (panel.colors) {
            NSString *t = NSLocalizedString(@"Convert colors with the data the display reports", @"");

            CLDrawSwitch(NSMakeRect(NSMinX(_share), NSMinY(_share), 42, 24), S.wish.primaries, CLDark);
            [t drawAtPoint:NSMakePoint(NSMinX(_share) + 54, NSMinY(_share) + 3) withAttributes:style(13.5, 400, _ink)];
        }
    }
    pthread_mutex_unlock(&S.lock);
}

- (NSRect)square { NSRect b = [self bounds]; return NSMakeRect(floor(NSMidX(b) - 60), floor((NSMinY(_card) - 120) / 2), 120, 120); }

- (NSRect)trackOf:(int)i { NSRect r = _knobs[i].r; return NSMakeRect(NSMinX(r) + 11, NSMaxY(r) - 15, NSWidth(r) - 22, 4); }

- (void)drawKnob:(int)i
{
    static NSString *left[3], *right[3];
    int which = _knobs[i].which;
    NSRect r = _knobs[i].r, t = [self trackOf:i];
    CGFloat x = NSMinX(t) + (*knob(which) - low(which)) / (high(which) - low(which)) * NSWidth(t);
    unsigned ink = _step == EYE ? 0x2a2a2d : _soft, line = _step == EYE ? 0x8e8e92 : _track;

    if (left[0] == nil) {
        left[0] = [NSLocalizedString(@"Cooler", @"") copy], right[0] = [NSLocalizedString(@"Warmer", @"") copy];
        left[1] = [NSLocalizedString(@"Greener", @"") copy], right[1] = [NSLocalizedString(@"Pinker", @"") copy];
        left[2] = [NSLocalizedString(@"Darker", @"") copy], right[2] = [NSLocalizedString(@"Brighter", @"") copy];
    }
    NSString *l = left[which < 3 ? which : 2], *g = right[which < 3 ? which : 2];
    NSDictionary *a = style(12.5, 500, ink);

    [l drawAtPoint:NSMakePoint(NSMinX(r) + 2, NSMinY(r)) withAttributes:a];
    [g drawAtPoint:NSMakePoint(NSMaxX(r) - 2 - [g sizeWithAttributes:a].width, NSMinY(r)) withAttributes:a];
    PDFillRounded(t, 2, rgb(line));
    if (which < SHADE)
        PDFillRounded(NSMakeRect(NSMidX(t) - 1, NSMinY(t) - 3, 2, 10), 1, rgb(line));
    PDFillRounded(NSMakeRect(x - 10, NSMidY(t) - 10, 20, 20), 10, rgb(_step == DARK ? 0x5a5a5f : _step == WHITE ? 0x3a3a3e : 0xffffff));
}

// --- Bedienen

- (void)cancel:(id)s { (void)s; [NSApp terminate:nil]; }
- (void)change:(void (^)(void))what
{
    pthread_mutex_lock(&S.lock);
    what();
    pthread_mutex_unlock(&S.lock);
    [self refresh];
}
- (void)alone:(id)s { (void)s; [self change:^{ S.step = scaled ? WHITE : EYE; }]; }
- (void)together:(id)s { (void)s; [self change:^{ S.step = scaled ? WHITE : PHOTO; }]; }
- (void)next:(id)s { (void)s; [self change:^{ forward(); }]; }
- (void)back:(id)s { (void)s; [self change:^{ backward(); }]; }
- (void)discard:(id)s { (void)s; [self change:^{ S.step = OVER; }]; }
- (void)save:(id)s { (void)s; [self change:^{ S.save = YES; }]; }

- (void)slide:(NSPoint)p
{
    NSRect t = [self trackOf:_held];
    int which = _knobs[_held].which;
    CGFloat v = low(which) + (p.x - NSMinX(t)) / NSWidth(t) * (high(which) - low(which));

    [self change:^{ set(which, which < SHADE && fabs(v) < .012 ? 0 : v); }];
}

- (void)mouseDown:(NSEvent *)e
{
    NSPoint p = [self convertPoint:[e locationInWindow] fromView:nil];

    _held = -1;
    for (int i = 0; i < _buttonCount; i++)
        if (NSPointInRect(p, _buttons[i].r)) {
            [self performSelector:_buttons[i].act withObject:self];
            return;
        }
    for (int i = 0; i < _knobCount; i++)
        if (NSPointInRect(p, NSInsetRect(_knobs[i].r, -6, -4))) {
            _held = i;
            [self slide:p];
            return;
        }
    if (NSPointInRect(p, _choice))
        [self change:^{ S.before = p.x < NSMidX(_choice); }];
    else if (NSPointInRect(p, _share))
        [self change:^{ S.wish.primaries = !S.wish.primaries; S.before = NO; }];
}
- (void)mouseDragged:(NSEvent *)e
{
    if (_held >= 0)
        [self slide:[self convertPoint:[e locationInWindow] fromView:nil]];
}
- (void)mouseUp:(NSEvent *)e { (void)e; _held = -1; }

- (void)keyDown:(NSEvent *)e
{
    unichar c = [[e characters] length] ? [[e characters] characterAtIndex:0] : 0;
    int way = c == NSRightArrowFunctionKey || c == NSUpArrowFunctionKey ? 1 : c == NSLeftArrowFunctionKey || c == NSDownArrowFunctionKey ? -1 : 0;

    if (c == 27) {
        if (_step == START || _step == OVER)
            [self cancel:nil];
        else
            [self back:nil];
    } else if (c == '\r' || c == 3) {
        for (int i = 0; i < _buttonCount; i++)
            if (_buttons[i].main) {
                [self performSelector:_buttons[i].act withObject:self];
                break;
            }
    } else if (way && _step == RESULT) {
        [self change:^{ S.before = way < 0; }];
    } else if (way && _knobCount) {
        int i = _step == WHITE && (c == NSUpArrowFunctionKey || c == NSDownArrowFunctionKey) ? 1 : 0, which = _knobs[i].which;

        [self change:^{ set(which, *knob(which) + way * (high(which) - low(which)) / 100); }];
    }
}

// --- Ablauf

- (void)blink:(NSTimer *)t
{
    (void)t;
    _blink = !_blink;
    [self setNeedsDisplayInRect:[self square]];
}

static BOOL ask(int what, const struct cloke_color *c, struct cloke_color_screen *got)
{
    if (sock < 0)
        sock = ClokeColorOpen();
    if (sock >= 0 && ClokeColorAsk(sock, what, display, c, got))
        return YES;
    if (sock >= 0 && got->magic != CLOKE_COLOR_MAGIC) {     // Verbindung weg, nicht nur abgelehnt
        close(sock);
        sock = -1;
    }
    return NO;
}

// die Farbe zum Schritt: gemessen und fotografiert wird der Bildschirm, wie er ist
- (void)apply
{
    struct cloke_color c = { .version = CLOKE_COLOR_VERSION };
    struct cloke_color_screen got = { 0 };
    BOOL kept = NO;

    _pending = NO;
    if (!able)
        return;
    pthread_mutex_lock(&S.lock);
    if ((S.step == WHITE || S.step == DARK || S.step == RESULT) && !(S.before && !S.save))
        wish_color(&S.wish, &panel, &c);
    kept = S.step == START || S.step == OVER;
    if (S.save) {
        S.save = NO;
        S.before = NO;
        snprintf(c.note, sizeof(c.note), "t=%lld how=%s gamma=%.2f,%.2f,%.2f", (long long)time(NULL), !S.wish.measured ? "white" : S.photo ? "photo" : "eye",
                 logf(.5f) / logf(response_code(&S.wish.tone[0], .5f) / 255), logf(.5f) / logf(response_code(&S.wish.tone[1], .5f) / 255),
                 logf(.5f) / logf(response_code(&S.wish.tone[2], .5f) / 255));
        S.saved = ask(CLOKE_COLOR_KEEP, &c, &got);
        S.failed = !S.saved;
        if (S.saved)
            S.step = OVER;
        kept = S.saved;
        dispatch_async(dispatch_get_main_queue(), ^{ [self refresh]; });
    }
    pthread_mutex_unlock(&S.lock);
    if (kept) {                                     // ohne Verbindung gilt wieder das Aufgehobene
        if (sock >= 0)
            close(sock);
        sock = -1;
    } else {
        ask(CLOKE_COLOR_TRY, &c, &got);
    }
}

- (void)refresh
{
    int before = _step;

    pthread_mutex_lock(&S.lock);
    _step = S.step;
    [self place];
    pthread_mutex_unlock(&S.lock);
    if (before != _step) {
        _held = -1;
        [_timer invalidate];
        _timer = _step == DARK ? [NSTimer scheduledTimerWithTimeInterval:.6 target:self selector:@selector(blink:) userInfo:nil repeats:YES] : nil;
        if ((before == PHOTO) != (_step == PHOTO)) {        // der Zeiger läge sonst in einem Messfeld
            if (_step == PHOTO)
                [NSCursor hide];
            else
                [NSCursor unhide];
        }
        if (_step == OVER)
            [NSApp performSelector:@selector(terminate:) withObject:nil afterDelay:2.6];
        [self apply];
    } else if (!_pending) {
        _pending = YES;
        [self performSelector:@selector(apply) withObject:nil afterDelay:.03 inModes:@[ NSRunLoopCommonModes ]];
    }
    [self setNeedsDisplay:YES];
}

- (void)loadPictures                                // im Hintergrund, bis zum Vergleich ist reichlich Zeit
{
    static const char *const files[] = { "ClokeOS Art 12", "ClokeOS Art 06", "Sunset", "Lagoon" };

    for (int i = 0; i < 4; i++) {
        char path[256];
        int w = 0, h = 0;
        uint8_t *px;

        snprintf(path, sizeof(path), "/System/Library/Desktop Pictures/%s.jpg", files[i]);
        px = cl_still(path, 1600, &w, &h);
        if (px != NULL) {
            CGImageRef image = image_of(px, (size_t)w, (size_t)h, release_px);

            dispatch_async(dispatch_get_main_queue(), ^{
                _pictures[i] = image;
                if (_step == RESULT)
                    [self setNeedsDisplay:YES];
            });
        }
    }
}

- (void)begin
{
    CGFloat s = [self scale];
    int w = (int)lrint(NSWidth([self bounds]) * s), h = (int)lrint(NSHeight([self bounds]) * s);
    uint32_t *px = NULL;

    for (int k = 0; k < 3; k++)
        response_power(&S.wish.tone[k], 2.2f);
    able = ask(CLOKE_COLOR_GET, NULL, &screen) && (screen.able & CLOKE_CAN_STAGE);
    if (able)
        panel_read(&panel, screen.edid, screen.edid_length);
    S.wish.primaries = panel.colors;
    scaled = panel.width > 0 && (panel.width != screen.width || panel.height != screen.height);
    charted = chart_place(&chart, w, h) && (px = malloc((size_t)w * h * 4)) != NULL;
    if (charted) {
        chart_draw(&chart, px, (size_t)w);
        _chart = image_of(px, (size_t)w, (size_t)h, release_px);
    } else {
        scaled = YES;
    }
    if (able) {
        NSString *text = page();

        phone = text ? phone_open([text UTF8String], ^char *(const char *what, const char *query, const uint8_t *body, size_t length) { return answer(what, query, body, length); }) : NULL;
        if (phone != NULL) {
            _codeSize = qr_make(phone_address(phone), _code);
            if (getenv("CALIBRATION_SAY"))
                fprintf(stderr, "Calibration: %s\n", phone_address(phone));
        }
    }
    if (able)
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ [self loadPictures]; });
    _step = -1;
    [self refresh];
}
@end

@interface Calibration : NSObject <NSApplicationDelegate>
@end
@implementation Calibration
- (void)applicationDidFinishLaunching:(NSNotification *)n
{
    NSScreen *on = [[NSScreen screens] firstObject];
    struct cloke_color_screen got = { 0 };
    NSWindow *w;

    (void)n;
    if (ask(CLOKE_COLOR_GET, NULL, &got) && [[NSScreen screens] count] > 1) {      // welcher es für AppKit ist: der mit derselben Lage
        CGFloat top = NSMaxY([on frame]);

        for (NSScreen *s in [NSScreen screens]) {
            NSRect f = [s frame];

            if (fabs(NSMinX(f) - got.x) < 2 && fabs(top - NSMaxY(f) - got.y) < 2)
                on = s;
        }
    }
    cloke_awake_hold(awake, sizeof(awake), 'd', "display calibration");
    w = [[CalWindow alloc] initWithContentRect:[on frame] styleMask:NSBorderlessWindowMask backing:NSBackingStoreBuffered defer:NO];
    [w setOpaque:YES];
    [w setHasShadow:NO];
    [w setLevel:NSScreenSaverWindowLevel];
    [w setTitle:NSLocalizedString(@"Calibrate Display", @"")];
    view = [[CalView alloc] initWithFrame:NSMakeRect(0, 0, NSWidth([on frame]), NSHeight([on frame]))];
    [w setContentView:view];
    [view begin];
    [w makeFirstResponder:view];
    [w makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
}
- (void)applicationWillTerminate:(NSNotification *)n
{
    (void)n;
    if (sock >= 0)
        close(sock);
    phone_close(phone);
    cloke_awake_release(awake);
}
@end

int main(int argc, char **argv)
{
    @autoreleasepool {
        for (int i = 1; i + 1 < argc; i++)
            if (strcmp(argv[i], "--display") == 0)
                display = atoi(argv[i + 1]);
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [NSApp setDelegate:[[Calibration alloc] init]];
        [NSApp run];
    }
    return 0;
}

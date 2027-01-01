// SecurityAgent - ClokeOS: fragt nach Name und Passwort eines Administrators, wenn ein Programm etwas am System ändern will
//
// Nur pdauthd startet das hier: SecurityAgent <Versuch> <Programm> <Recht>... Es läuft als _securityagent, mit dem Bildschirm auf
// Dateinummer 4 (WAYLAND_SOCKET), den Vorlieben der Person auf 5 (Sprache, Erscheinungsbild, Akzentfarbe) und einer Röhre zu pdauthd
// auf 3. Dort hinein kommen Name, NUL, Passwort, NUL. Abbrechen: nichts, Status 1. Das fragende Programm sieht von alldem nichts.
// Welches Programm fragt, weiß pdauthd vom Kernel. Liegt es nicht an einem Ort, den nur root beschreibt, steht sein Pfad dabei.
#import <AppKit/AppKit.h>
#import "CLField.h"
#import "CLGlass.h"
#import "CLIcons.h"
#import "CLRegion.h"
#import "CLSymbols.h"
#import "l10n.h"
#include <sys/ptrace.h>
#include <sys/stat.h>
#include <unistd.h>

#define W 300
#define EDGE 20
#define FIELD 28

static int writeAll(const char *s, size_t n)
{
    while (n > 0) {
        ssize_t w = write(3, s, n);

        if (w <= 0)
            return -1;
        s += w;
        n -= (size_t)w;
    }
    return 0;
}

// jeder Ordner bis zum Programm und es selbst gehören root, und nur root (oder die Gruppe admin in /Applications) schreibt dort
static BOOL systemPlace(NSString *path)
{
    struct stat sb;

    for (NSString *p = path; [p length] > 1; p = [p stringByDeletingLastPathComponent])
        if (lstat([p fileSystemRepresentation], &sb) != 0 || sb.st_uid != 0 || (sb.st_mode & 02) != 0)
            return NO;
    return YES;
}

@interface AgentView : NSView
@end

@implementation AgentView {
    NSString *_title, *_detail, *_path;
    NSImage *_icon;
    CLField *_name, *_password;
    NSRect _ok, _cancel;
}

- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }

- (NSDictionary *)look:(CGFloat)size weight:(int)weight white:(CGFloat)dark :(CGFloat)light
{
    return @{ NSFontAttributeName: CLFont(size, weight), NSForegroundColorAttributeName:
              [NSColor colorWithCalibratedWhite:CLGlobalPref(@"AppleInterfaceStyle") != nil ? dark : light alpha:1] };
}

- (NSDictionary *)titleLook { return [self look:13 weight:600 white:.95 :.1]; }
- (NSDictionary *)detailLook { return [self look:11.5 weight:400 white:.72 :.34]; }
- (NSDictionary *)pathLook { return [self look:10 weight:400 white:.6 :.45]; }

// zeichnet zentrierte Zeilen ab y und gibt das neue y zurück; draw NO: nur messen
- (CGFloat)text:(NSString *)text look:(NSDictionary *)look y:(CGFloat)y line:(CGFloat)line draw:(BOOL)draw
{
    NSMutableArray *rows = [NSMutableArray array];
    NSString *row = @"";

    for (NSString *word in [text componentsSeparatedByString:@" "]) {
        NSString *longer = [row length] > 0 ? [NSString stringWithFormat:@"%@ %@", row, word] : word;

        if ([row length] > 0 && [longer sizeWithAttributes:look].width > W - 2 * EDGE) {
            [rows addObject:row];
            row = word;
        } else {
            row = longer;
        }
    }
    [rows addObject:row];
    for (NSString *r in rows) {
        while ([r length] > 8 && [r sizeWithAttributes:look].width > W - 2 * EDGE)      // ein Pfad ohne Leerzeichen: vorn kürzen
            r = [@"…" stringByAppendingString:[r substringFromIndex:[r hasPrefix:@"…"] ? 2 : 1]];
        if (draw)
            [r drawAtPoint:NSMakePoint(floor((W - [r sizeWithAttributes:look].width) / 2), y) withAttributes:look];
        y += line;
    }
    return y;
}

- (CGFloat)head:(BOOL)draw
{
    CGFloat y = 20 + 64 + 12;

    if (draw)
        CLDrawIcon(_icon, NSMakeRect((W - 64) / 2, 20, 64, 64), 1);
    y = [self text:_title look:[self titleLook] y:y line:17 draw:draw] + 5;
    y = [self text:_detail look:[self detailLook] y:y line:15 draw:draw];
    if (_path != nil)
        y = [self text:_path look:[self pathLook] y:y + 5 line:13 draw:draw];
    return y + 14;
}

- (void)drawRect:(NSRect)dirty
{
    CGFloat by = NSHeight([self bounds]) - EDGE - 28;

    CLDrawSheet([self bounds]);
    [self head:YES];
    _ok = CLDrawSheetButton(CLL(@"OK"), W - EDGE, by, YES, nil, YES);
    _cancel = CLDrawSheetButton(CLL(@"Cancel"), NSMinX(_ok) - 10, by, NO, nil, YES);
}

- (void)finish
{
    const char *n = [[_name text] UTF8String], *p = [[_password text] UTF8String];

    if (n == NULL || n[0] == 0) {
        [_name focus];
        return;
    }
    if (p == NULL || p[0] == 0) {       // ein leeres Passwort gilt nie, Eingabe im Namensfeld führt weiter zum Passwort
        [_password focus];
        return;
    }
    _exit(writeAll(n, strlen(n) + 1) == 0 && writeAll(p, strlen(p) + 1) == 0 ? 0 : 1);
}

- (void)mouseDown:(NSEvent *)event
{
    NSPoint p = [self convertPoint:[event locationInWindow] fromView:nil];

    if (NSPointInRect(p, _ok))
        [self finish];
    else if (NSPointInRect(p, _cancel))
        _exit(1);
}

- (void)keyDown:(NSEvent *)event
{
    unichar c = [[event characters] length] > 0 ? [[event characters] characterAtIndex:0] : 0;

    if (c == '\r' || c == 3)
        [self finish];
    else if (c == 27)
        _exit(1);
}

- (void)show:(NSString *)program again:(BOOL)again account:(NSString *)account
{
    NSRange app = [program rangeOfString:@".app/Contents/MacOS/"];
    NSString *bundle = app.location != NSNotFound ? [program substringToIndex:app.location + 4] : nil;
    NSString *name = [[(bundle ?: program) lastPathComponent] stringByDeletingPathExtension];
    NSRect screen = [[NSScreen mainScreen] frame], frame;
    CGFloat y, h;
    NSWindow *w;

    _title = [[NSString stringWithFormat:CLL(@"“%@” wants to make changes."), name] copy];
    _detail = [(again ? CLL(@"The name or password is wrong. Try again.") : CLL(@"Enter an administrator's password to allow this.")) copy];
    _path = systemPlace(program) ? nil : [program copy];
    _icon = [(bundle != nil ? CLAppIcon(bundle) : CLNamedIcon(@"caution")) retain];
    y = [self head:NO];
    h = y + 2 * FIELD + 8 + 18 + 28 + EDGE;
    frame = NSMakeRect(floor(NSMidX(screen) - W / 2), floor(NSMaxY(screen) - NSHeight(screen) * .24 - h), W, h);
    w = [[NSWindow alloc] initWithContentRect:frame styleMask:NSTitledWindowMask | NSFullSizeContentViewWindowMask
                                      backing:NSBackingStoreBuffered defer:NO];
    [w setTitle:_title];
    [w setTitlebarAppearsTransparent:YES];
    [w setTitleVisibility:NSWindowTitleHidden];
    [w setLevel:NSFloatingWindowLevel];
    [w setFrame:frame display:NO];
    [w setContentView:self];
    [self setFrame:NSMakeRect(0, 0, W, h)];
    _name = [[CLField alloc] initWithFrame:NSMakeRect(EDGE, y, W - 2 * EDGE, FIELD) secure:NO];
    _password = [[CLField alloc] initWithFrame:NSMakeRect(EDGE, y + FIELD + 8, W - 2 * EDGE, FIELD) secure:YES];
    [_name setPlaceholder:CLL(@"Name")];
    [_password setPlaceholder:CLL(@"Password")];
    [_name setText:account ?: @""];
    for (CLField *f in @[ _name, _password ]) {
        [f setSubmit:^{ [self finish]; }];
        [f setCancel:^{ _exit(1); }];
        [f setLimit:255];
        [self addSubview:f];
    }
    [_name setNext:_password];
    [_password setNext:_name];
    [NSApp activateIgnoringOtherApps:YES];
    [w makeKeyAndOrderFront:nil];
    [[account length] > 0 ? _password : _name focus];
}
@end

int main(int argc, char **argv)
{
    ptrace(PT_DENY_ATTACH, 0, 0, 0);        // niemand liest das Passwort aus diesem Prozess
    if (argc < 4)
        return 1;
    @autoreleasepool {
        NSData *data = nil;
        NSDictionary *prefs = nil;
        struct stat sb;

        if (fstat(5, &sb) == 0 && S_ISREG(sb.st_mode)) {
            NSFileHandle *f = [[[NSFileHandle alloc] initWithFileDescriptor:5 closeOnDealloc:YES] autorelease];
            data = [f readDataToEndOfFile];
        }
        if ([data length] > 0)
            prefs = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL];
        if ([prefs isKindOfClass:[NSDictionary class]]) {
            CLUseGlobalPrefs(prefs);
            if ([prefs[@"AppleLanguages"] isKindOfClass:[NSArray class]])
                CLSetLanguage(CLLanguageMatch(prefs[@"AppleLanguages"]));
        }
        if ([NSApplication sharedApplication] == nil)
            return 1;
        NSString *account = [[NSProcessInfo processInfo] environment][@"CLOKE_ACCOUNT"];
        AgentView *v = [[AgentView alloc] initWithFrame:NSMakeRect(0, 0, W, 300)];
        [v show:[NSString stringWithUTF8String:argv[2]] ?: @"?" again:atoi(argv[1]) > 0 account:account];
        [NSApp run];
    }
    return 1;
}

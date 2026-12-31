// CLShowView.m - ClokeOS: siehe CLShowView.h
#import "CLShowView.h"
#import "PDUtility.h"
#import "CLIcons.h"
#import "CLCover.h"
#include "clpipe.h"
#include "clthumb.h"
#include <sys/stat.h>

#define LONGEST (512 * 1024)            // so viel Text ist zu sehen
#define ARCHIVER "/usr/libexec/clokeos-archive"

// ---- Symbol und Angaben, wenn es nichts zu zeigen gibt ----

@interface CLInfoView : NSView {
@public
    NSString *_path, *_kind, *_size, *_note;
    BOOL _over;
}
@end
@implementation CLInfoView
- (void)dealloc
{
    [_path release];
    [_kind release];
    [_size release];
    [_note release];
    [super dealloc];
}
- (BOOL)isFlipped { return YES; }
- (BOOL)isOpaque { return YES; }
CL_COVERED
- (void)drawRect:(NSRect)dirty
{
    NSRect b = [self bounds];
    CGFloat side = MIN(176, NSHeight(b) * .62), wide, x, y;
    NSDictionary *bold = PDText(PDFont(@"Inter-SemiBold", 20), PDInk()), *thin = PDText(PDFont(@"Inter-Regular", 13), PDFaint());
    struct stat st;

    [PDContent() setFill];
    NSRectFill(dirty);
    x = 34 + side + 30;
    wide = NSWidth(b) - x - 28;
    CLDrawIcon(CLPathIcon(_path), NSMakeRect(34, floor((NSHeight(b) - side) / 2), side, side), 1);
    y = floor(NSHeight(b) / 2 - (_note ? 62 : 48));
    [PDFitted([[NSFileManager defaultManager] displayNameAtPath:_path], bold, wide) drawAtPoint:NSMakePoint(x, y) withAttributes:bold];
    y += 32;
    if (_kind) {
        [PDFitted(_kind, thin, wide) drawAtPoint:NSMakePoint(x, y) withAttributes:thin];
        y += 21;
    }
    [PDFitted(_size ?: @"…", thin, wide) drawAtPoint:NSMakePoint(x, y) withAttributes:thin];
    y += 21;
    if (stat([_path fileSystemRepresentation], &st) == 0) {
        NSString *when = [NSDateFormatter localizedStringFromDate:[NSDate dateWithTimeIntervalSince1970:st.st_mtime] dateStyle:NSDateFormatterMediumStyle timeStyle:NSDateFormatterShortStyle];

        [PDFitted([NSString stringWithFormat:NSLocalizedString(@"Modified %@", @""), when], thin, wide) drawAtPoint:NSMakePoint(x, y) withAttributes:thin];
        y += 21;
    }
    if (_note)
        [_note drawInRect:NSMakeRect(x, y + 6, wide, 60) withAttributes:thin];
}
- (void)mouseDown:(NSEvent *)e { [[self window] performWindowDragWithEvent:e]; }

- (void)measure:(void (^)(void))done     // Ordner und Programme zählen dauert, darum nebenher
{
    NSString *path = [[_path retain] autorelease];
    struct stat st;

    if (lstat([path fileSystemRepresentation], &st) || !S_ISDIR(st.st_mode)) {
        _size = [PDBytes(st.st_size) copy];
        return;
    }
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
        BOOL app = [[path pathExtension] isEqualToString:@"app"];
        unsigned long long all = 0, seen = 0;
        NSUInteger n = [[[NSFileManager defaultManager] contentsOfDirectoryAtPath:path error:NULL] count];
        __block BOOL over = NO;

        for (NSString *f in [[NSFileManager defaultManager] enumeratorAtPath:path]) {
            struct stat s;

            if (lstat([[path stringByAppendingPathComponent:f] fileSystemRepresentation], &s) == 0 && S_ISREG(s.st_mode))
                all += (unsigned long long)s.st_size;
            if (++seen % 4096 == 0) {
                dispatch_sync(dispatch_get_main_queue(), ^{ over = _over; });
                if (over)
                    break;
            }
        }
        NSString *bytes = PDBytes(all), *count = n == 1 ? NSLocalizedString(@"1 item", @"") : [NSString stringWithFormat:NSLocalizedString(@"%lu items", @""), (unsigned long)n];
        // keine Vorlage, die ein Argument überspringt (%2$@ allein): daran stürzt PureDarwins Foundation ab
        NSString *size = app ? [bytes copy] : [[NSString alloc] initWithFormat:@"%@, %@", count, bytes];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!_over) {
                [_size release];
                _size = [size retain];
                [self setNeedsDisplay:YES];
                done();
            }
            [size release];
        });
        [pool release];
    });
}
@end

@interface CLTextView : NSTextView      // Kopieren geht auch ohne Tastatur, über das Kontextmenü
@end
@implementation CLTextView
CL_COVERED
- (BOOL)acceptsFirstMouse:(NSEvent *)e { return YES; }
- (NSMenu *)menuForEvent:(NSEvent *)e
{
    NSMenu *m = [[[NSMenu alloc] initWithTitle:@""] autorelease];

    [[m addItemWithTitle:NSLocalizedString(@"Copy", @"") action:@selector(copy:) keyEquivalent:@""] setTarget:self];
    [[m addItemWithTitle:NSLocalizedString(@"Select All", @"") action:@selector(selectAll:) keyEquivalent:@""] setTarget:self];
    return m;
}
@end

// Text aus einer Datei, die sich nicht als etwas anderes ausgibt; nil: kein Text
static NSString *readText(NSString *path)
{
    int fd = open([path fileSystemRepresentation], O_RDONLY | O_NONBLOCK);
    struct stat st;
    NSMutableData *d = nil;
    NSString *s = nil;

    if (fd < 0)
        return nil;
    if (fstat(fd, &st) == 0 && S_ISREG(st.st_mode) && st.st_size > 0) {
        d = [NSMutableData dataWithLength:(NSUInteger)MIN(st.st_size, LONGEST)];
        ssize_t n = read(fd, [d mutableBytes], [d length]);
        [d setLength:n > 0 ? (NSUInteger)n : 0];
    }
    close(fd);
    const uint8_t *p = [d bytes];
    NSUInteger n = [d length];
    if (n >= 8 && !memcmp(p, "bplist", 6) && st.st_size <= 8 << 20) {   // gepackte Einstellungsdatei: lesbar machen
        id v = [NSPropertyListSerialization propertyListWithData:[NSData dataWithContentsOfFile:path] options:0 format:NULL error:NULL];

        d = v ? (NSMutableData *)[NSPropertyListSerialization dataWithPropertyList:v format:NSPropertyListXMLFormat_v1_0 options:0 error:NULL] : nil;
        return d ? [[[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] autorelease] : nil;
    }
    if (n >= 2 && ((p[0] == 0xff && p[1] == 0xfe) || (p[0] == 0xfe && p[1] == 0xff))) {
        [d setLength:n & ~(NSUInteger)1];
        return [[[NSString alloc] initWithData:d encoding:NSUnicodeStringEncoding] autorelease];
    }
    if (n == 0 || memchr(p, 0, n))
        return nil;
    NSUInteger odd = 0;
    for (NSUInteger i = 0; i < n; i++)
        odd += p[i] < 32 && p[i] != '\n' && p[i] != '\r' && p[i] != '\t' && p[i] != 12 && p[i] != 27;
    if (odd * 50 > n)
        return nil;
    for (NSUInteger cut = 0; cut < 4 && cut < n && s == nil; cut++)     // am Ende kann ein Zeichen durchgeschnitten sein
        s = [[[NSString alloc] initWithBytes:p length:n - cut encoding:NSUTF8StringEncoding] autorelease];
    return s ?: [[[NSString alloc] initWithBytes:p length:n encoding:NSWindowsCP1252StringEncoding] autorelease];
}
static NSString *readArchive(NSString *path)    // die Namen darin
{
    const char *argv[] = { ARCHIVER, "list", [path fileSystemRepresentation], NULL };
    NSArray *kinds = @[ @"zip", @"7z", @"rar", @"tar", @"gz", @"tgz", @"bz2", @"tbz", @"tbz2", @"xz", @"txz", @"zst", @"tzst", @"lzma", @"lz", @"z", @"cpio", @"iso", @"cab", @"lha", @"lzh", @"deb", @"rpm", @"xpi", @"jar", @"apk", @"ipa", @"cbr", @"cb7" ];
    NSMutableString *all = [NSMutableString string];
    cl_pipe p = { 0 };
    char *l = NULL;
    size_t room = 0;
    int n = 0;

    if (![kinds containsObject:[[path pathExtension] lowercaseString]] || !cl_pipe_open(&p, argv))
        return nil;
    while (n < 2000 && getline(&l, &room, p.from) > 0) {
        if (!strncmp(l, "ERROR ", 6) || !strncmp(l, "PASSWORD ", 9) || !strncmp(l, "DONE", 4))
            continue;
        [all appendString:[NSString stringWithUTF8String:l] ?: @"?\n"];
        n++;
    }
    if (n == 2000)
        [all appendString:@"…\n"];
    free(l);
    if (n == 2000 && p.pid)
        kill(p.pid, SIGTERM);
    cl_pipe_close(&p);
    return n ? all : nil;
}

@implementation CLShowView
@synthesize changed, edited, locked, drags, plays;

- (instancetype)initWithFrame:(NSRect)frame
{
    if ((self = [super initWithFrame:frame])) {
        [self setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
        [self setAutoresizesSubviews:YES];
    }
    return self;
}
- (BOOL)isFlipped { return YES; }
- (NSString *)path { return _path; }
- (CLShowWhat)what { return _what; }
- (BOOL)ready { return _ready; }
- (BOOL)onDark { return _what == CLShowMovie || _what == CLShowMusic; }
- (CLDoc *)doc { return _what == CLShowPages ? _doc : nil; }
- (CLPagesView *)pages { return _what == CLShowPages ? (CLPagesView *)_inner : nil; }
- (CLPictureView *)picture { return _what == CLShowPicture ? (CLPictureView *)_inner : nil; }
- (CLModelView *)model { return _what == CLShowModel ? (CLModelView *)_inner : nil; }
- (CLMediaView *)media { return _what == CLShowMovie || _what == CLShowMusic ? (CLMediaView *)_inner : nil; }

static void finish(NSView *v, CLDoc *doc)
{
    if ([v isKindOfClass:[CLPagesView class]])
        [(CLPagesView *)v stop];
    else if ([v isKindOfClass:[CLPictureView class]] || [v isKindOfClass:[CLModelView class]]) {
        [(CLPictureView *)v setChanged:nil];
        [(CLPictureView *)v close];
    } else if ([v isKindOfClass:[CLMediaView class]])
        [(CLMediaView *)v close];
    else if ([v isKindOfClass:[CLInfoView class]])
        ((CLInfoView *)v)->_over = YES;
    [doc close];
    [doc release];
    [v removeFromSuperview];
    [v release];
}
- (void)dropNext
{
    finish(_next, _nextDoc);
    _next = nil;
    _nextDoc = nil;
}
- (void)close
{
    _round++;
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    [self dropNext];
    finish(_inner, _doc);
    _inner = nil;
    _doc = nil;
    _what = CLShowNothing;
    [_path release];
    _path = nil;
    [_text release];
    _text = nil;
}
- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [self close];
    [changed release];
    [edited release];
    [locked release];
    [super dealloc];
}
- (void)say
{
    if (changed)
        changed();
}

- (void)swap                            // das Neue ist fertig
{
    if (_next == nil)
        return;
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    finish(_inner, _doc);
    _inner = _next;
    _doc = _nextDoc;
    _what = _nextWhat;
    _next = nil;
    _nextDoc = nil;
    _ready = YES;
    [_inner setFrame:[self bounds]];
    [_inner setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
    [self addSubview:_inner];
    [self say];                         // hier bekommt das Fenster seine Größe …
    if (_what == CLShowPages)
        [(CLPagesView *)_inner reload]; // … und die Seiten danach ihre Vergrößerung
    if (plays && (_what == CLShowMovie || _what == CLShowMusic) && ![(CLMediaView *)_inner isPlaying])
        [(CLMediaView *)_inner togglePlay:nil];
}
- (void)late                            // dauert länger: Platz machen und warten
{
    if (_next == nil)
        return;
    finish(_inner, _doc);
    _inner = nil;
    _doc = nil;
    _what = CLShowNothing;
    [self setNeedsDisplay:YES];
    [self say];
}
- (void)info:(NSString *)note
{
    CLInfoView *v = [[CLInfoView alloc] initWithFrame:[self bounds]];
    NSString *e = [_path pathExtension], *kind = nil;
    BOOL dir = NO;

    [self dropNext];
    [[NSFileManager defaultManager] fileExistsAtPath:_path isDirectory:&dir];
    if ([e isEqualToString:@"app"]) {
        NSDictionary *i = [[NSBundle bundleWithPath:_path] infoDictionary];
        NSString *version = i[@"CFBundleShortVersionString"] ?: i[@"CFBundleVersion"];

        kind = version ? [NSString stringWithFormat:NSLocalizedString(@"App, version %@", @""), version] : NSLocalizedString(@"App", @"");
    } else if (dir)
        kind = NSLocalizedString(@"Folder", @"");
    else
        kind = [e length] ? [NSString stringWithFormat:NSLocalizedString(@"%@ file", @""), [e uppercaseString]] : NSLocalizedString(@"File", @"");
    v->_path = [_path copy];
    v->_kind = [kind copy];
    v->_note = [note copy];
    __block CLShowView *me = self;
    int round = _round;
    [v measure:^{
        if (round == me->_round)
            [me say];
    }];
    _next = v;
    _nextWhat = CLShowInfo;
    [self swap];
}
- (void)text:(NSString *)s
{
    NSString *e = [[_path pathExtension] lowercaseString];
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:[self bounds]];
    CLTextView *t = [[[CLTextView alloc] initWithFrame:NSMakeRect(0, 0, NSWidth([self bounds]), NSHeight([self bounds]))] autorelease];
    BOOL prose = [@[ @"txt", @"text", @"" ] containsObject:e];

    [scroll setHasVerticalScroller:YES];
    [scroll setBorderType:NSNoBorder];
    [scroll setDrawsBackground:YES];
    [scroll setBackgroundColor:PDContent()];
    [t setEditable:NO];
    [t setSelectable:YES];
    [t setRichText:NO];
    [t setBackgroundColor:PDContent()];
    [t setTextColor:PDInk()];
    [t setTextContainerInset:NSMakeSize(18, 14)];
    [t setFont:prose ? [NSFont systemFontOfSize:14] : [NSFont userFixedPitchFontOfSize:12]];
    [t setVerticallyResizable:YES];
    [t setHorizontallyResizable:NO];
    [t setAutoresizingMask:NSViewWidthSizable];
    [[t textContainer] setWidthTracksTextView:YES];
    [t setString:s];
    [scroll setDocumentView:t];
    // beim Rollen wandern die Bildpunkte, auch die der schwebenden Knöpfe: dann alles neu zeichnen
    [[scroll contentView] setPostsBoundsChangedNotifications:YES];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(rolled:) name:NSViewBoundsDidChangeNotification object:[scroll contentView]];
    _lines = 0;
    for (NSUInteger i = 0; i < [s length] && _lines < 400; i++)
        _lines += [s characterAtIndex:i] == '\n';
    [_text release];
    _text = [s copy];
    [self dropNext];
    _next = scroll;
    _nextWhat = CLShowText;
    [self swap];
}

- (void)rolled:(NSNotification *)n { CLCovered(self, [self bounds]); }

- (void)openPath:(NSString *)path
{
    __block CLShowView *me = self;
    cl_show kind;
    int round;

    round = ++_round;
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    [self dropNext];
    [path retain];
    [_path release];
    _path = path;
    _ready = NO;
    kind = cl_show_kind([path fileSystemRepresentation]);
    [self performSelector:@selector(late) withObject:nil afterDelay:.3];
    switch (kind) {
    case CL_SHOW_PICTURE: case CL_SHOW_VECTOR: {
        CLPictureView *v = [[CLPictureView alloc] initWithFrame:[self bounds]];

        v.drags = drags;
        v.changed = ^{
            if (me->_inner == v)
                [me say];
            else if ([v failed])
                [me info:nil];
            else if ([v pictureSize].width > 0)
                [me swap];
        };
        _next = v;
        _nextWhat = CLShowPicture;
        [v openPath:path];
        return;
    }
    case CL_SHOW_MODEL: {
        CLModelView *v = [[CLModelView alloc] initWithFrame:[self bounds]];

        v.changed = ^{
            if (me->_inner == v)
                [me say];
            else if ([v error])
                [me info:[[v error] isEqualToString:@"compressed"] ? NSLocalizedString(@"This model uses a compression that cannot be read yet.", @"") : nil];
            else
                [me swap];
        };
        _next = v;
        _nextWhat = CLShowModel;
        [v openPath:path];
        return;
    }
    case CL_SHOW_MOVIE: case CL_SHOW_AUDIO: {
        CLMediaView *v = [[CLMediaView alloc] initWithFrame:[self bounds]];
        NSString *why = nil;

        if (![v openPath:path error:&why]) {
            [v release];
            [self info:why];
            return;
        }
        _next = v;
        _nextWhat = [v pictureSize].width > 0 ? CLShowMovie : CLShowMusic;
        [self swap];
        return;
    }
    case CL_SHOW_PAGES: case CL_SHOW_FONT: case CL_SHOW_BUNDLE: {
        CLDoc *d = [[CLDoc alloc] initWithPath:path];
        CLPagesView *v = [[CLPagesView alloc] initWithFrame:[self bounds]];

        [v setDoc:d];
        [v setDelegate:self];
        d.changed = ^{
            if (d.state == CLDocLocked && me->_next == v) {
                if (me->locked == nil || !me->locked(d))
                    [me info:NSLocalizedString(@"This document is protected by a password. Open it to read it.", @"")];
            } else if (d.state == CLDocFailed && me->_next == v)
                [me info:nil];
            else if (d.state == CLDocReady) {
                if (me->_next == v)
                    [me swap];
                else
                    [v reload];
            }
        };
        _next = v;
        _nextDoc = d;
        _nextWhat = CLShowPages;
        return;
    }
    default: break;
    }
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
        NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
        NSString *s = [(readArchive(path) ?: readText(path)) retain];

        dispatch_async(dispatch_get_main_queue(), ^{
            if (round == _round)
                s ? [self text:s] : [self info:nil];
            [s release];
        });
        [pool release];
    });
}

- (void)pagesChanged:(CLPagesView *)v { [self say]; }
- (void)pagesEdited:(CLPagesView *)v
{
    if (edited)
        edited();
}
- (void)pages:(CLPagesView *)v clicked:(NSEvent *)e
{
    if (drags)
        [[self window] performWindowDragWithEvent:e];
}
- (void)mouseDown:(NSEvent *)e { drags ? [[self window] performWindowDragWithEvent:e] : [super mouseDown:e]; }
- (void)drawRect:(NSRect)dirty
{
    if (_inner)
        return;
    [PDContent() setFill];
    NSRectFill(dirty);
}

- (NSString *)detail
{
    NSSize s;

    switch (_what) {
    case CLShowPicture:
        s = [(CLPictureView *)_inner pictureSize];
        return [NSString stringWithFormat:@"%.0f × %.0f", s.width, s.height];
    case CLShowMovie: case CLShowMusic: {
        const struct cl_info *i = cl_info([(CLMediaView *)_inner media]);
        int t = (int)(i->duration + .5);
        NSString *time = t >= 3600 ? [NSString stringWithFormat:@"%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60] : [NSString stringWithFormat:@"%d:%02d", t / 60, t % 60];

        s = [(CLMediaView *)_inner pictureSize];
        return s.width > 0 ? [NSString stringWithFormat:@"%@   %.0f × %.0f", time, s.width, s.height] : time;
    }
    case CLShowPages: {
        int n = [_doc pages];
        return n == 1 ? NSLocalizedString(@"1 page", @"") : [NSString stringWithFormat:NSLocalizedString(@"Page %d of %d", @""), [(CLPagesView *)_inner currentPage] + 1, n];
    }
    case CLShowModel: return [(CLModelView *)_inner measures];
    case CLShowText: {
        struct stat st;
        return stat([_path fileSystemRepresentation], &st) ? @"" : PDBytes(st.st_size);
    }
    case CLShowInfo: return ((CLInfoView *)_inner)->_size ?: @"";
    default: return @"";
    }
}
- (NSSize)wishIn:(NSSize)most
{
    CGFloat back = [[self window] backingScaleFactor] ?: 1, k;
    NSSize s = NSMakeSize(520, 260);

    switch (_what) {
    case CLShowPicture:
        s = [(CLPictureView *)_inner pictureSize];
        k = MIN(1 / back, MIN(most.width / s.width, most.height / s.height));
        s = NSMakeSize(round(s.width * k), round(s.height * k));
        break;
    case CLShowMovie:
        s = [(CLMediaView *)_inner pictureSize];
        k = MAX(MIN(1, MIN(most.width / s.width, most.height / s.height)), MIN(1.5, 480 / s.width));
        s = NSMakeSize(round(s.width * k), round(s.height * k));
        break;
    case CLShowMusic: s = NSMakeSize(420, 480); break;
    case CLShowPages: {
        NSSize p = [_doc sizeOfPage:0];
        BOOL wide = p.width > p.height;

        if ([_doc pages] == 1 || wide) {        // eine Seite oder Folien: ganz
            k = MIN((most.width - 40) / p.width, (most.height - 30) / p.height);
            s = NSMakeSize(round(p.width * k) + 40, round(p.height * k) + 30);
        } else
            s = NSMakeSize(MAX(520, round((most.height - 28) * p.width / p.height) + 36), most.height);
        break;
    }
    case CLShowModel: s = NSMakeSize(MIN(most.width, 900), MIN(most.height, 620)); break;
    case CLShowText: s = NSMakeSize(760, MAX(260, MIN(most.height, _lines * 18 + 60))); break;
    default: break;
    }
    return NSMakeSize(MAX(420, MIN(s.width, most.width)), MAX(220, MIN(s.height, most.height)));
}
@end

// PVWindow.m - ClokeOS: siehe PVWindow.h; Sichern, Ausgeben und die Blätter stehen in PVActions.m
#import "PVWindow.h"
#import "PVActions.h"
#include "clthumb.h"

#define SIDE_W 176
#define MARK_H 45

@interface PVFrame : NSView {
@public
    PVWindow *owner;
}
@end
@interface PVWindow (Frame)
- (void)draw;
- (void)barDown:(NSEvent *)e;
- (BOOL)key:(NSEvent *)e;
- (void)layout;
@end
@implementation PVFrame
- (instancetype)initWithFrame:(NSRect)r
{
    if ((self = [super initWithFrame:r]))
        [self registerForDraggedTypes:@[ NSFilenamesPboardType ]];
    return self;
}
- (BOOL)isFlipped { return YES; }
- (BOOL)isOpaque { return NO; }         // sonst malt AppKit die Ampel nicht mit
- (BOOL)isCovered { return [[self subviews] count] > 5 || [owner->_top shown] > 0; }  // mehr als Ansicht, Seitenleiste, Werkzeuge, Suchfeld und Zeile
- (BOOL)acceptsFirstResponder { return YES; }
- (void)drawRect:(NSRect)dirty { [owner draw]; }
- (void)mouseDown:(NSEvent *)e { [owner barDown:e]; }
- (void)keyDown:(NSEvent *)e
{
    if (![owner key:e])
        [super keyDown:e];
}
- (void)setFrameSize:(NSSize)s
{
    [super setFrameSize:s];
    [owner layout];
}
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)i { return NSDragOperationCopy; }
- (BOOL)performDragOperation:(id<NSDraggingInfo>)i
{
    [owner->owner openFiles:[[i draggingPasteboard] propertyListForType:NSFilenamesPboardType]];
    return YES;
}
@end

@implementation PVWindow

- (instancetype)initWithOwner:(id<PVOwner>)o offset:(CGFloat)offset
{
    __block PVWindow *me = self = [super init];     // __block: die Blöcke behalten es nicht, sie leben nur so lange wie das Fenster

    if (self == nil)
        return nil;
    owner = o;
    _queue = dispatch_queue_create("com.clokeos.Preview.look", DISPATCH_QUEUE_SERIAL);
    window = [PDMakeWindow(NSMakeSize(860, 640), NSMakeSize(560, 340), offset, self) retain];
    _frame = [[[PVFrame alloc] initWithFrame:[[window contentView] frame]] autorelease];
    _frame->owner = self;
    [_frame setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
    _show = [[[CLShowView alloc] initWithFrame:NSMakeRect(0, PD_TOOLBAR_H + 1, 100, 100)] autorelease];
    _side = [[[PVSide alloc] initWithFrame:NSMakeRect(0, PD_TOOLBAR_H + 1, SIDE_W, 100)] autorelease];
    _side.delegate = self;
    _mark = [[[PVMark alloc] initWithFrame:NSMakeRect(0, PD_TOOLBAR_H + 1, 100, MARK_H)] autorelease];
    _mark.delegate = self;
    _find = [[[CLField alloc] initWithFrame:NSMakeRect(0, 0, 150, 26) secure:NO] autorelease];
    _find.plain = YES;
    [_find setHidden:YES];
    [_side setHidden:YES];
    [_mark setHidden:YES];
    _top = [[[CLFloat alloc] initWithFrame:NSZeroRect] autorelease];
    _top.film = YES;
    [_top setHidden:YES];
    for (NSView *v in @[ _show, _side, _mark, _find, _top ]) {
        [v setAutoresizingMask:0];
        [_frame addSubview:v];
    }
    _bSide = [[PDToolButton buttonWithGlyph:@"panel-left" label:nil target:self action:@selector(toggleSide:)] retain];
    _groups = [[NSMutableArray alloc] init];
    _show.changed = ^{ [me shown]; };
    _show.edited = ^{ [me edited]; };
    _show.locked = ^BOOL(CLDoc *doc) {
        [me password:doc];
        return YES;
    };
    _find.changed = ^{
        [NSObject cancelPreviousPerformRequestsWithTarget:me selector:@selector(search) object:nil];
        [me performSelector:@selector(search) withObject:nil afterDelay:.25];
    };
    _find.submit = ^{ [me findNext:nil]; };
    _find.cancel = ^{
        [me->_find setText:@""];
        [me search];
        [me->window makeFirstResponder:[me pages] ?: (id)me->_frame];
    };
    [window setContentView:_frame];
    [window makeFirstResponder:_frame];
    return self;
}
- (void)dealloc
{
    [_spot release];
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    [self endInk];
    [_side stop];
    _show.changed = nil;
    _show.edited = nil;
    _show.locked = nil;
    [_show close];
    _find.changed = _find.submit = _find.cancel = nil;
    _frame->owner = nil;
    [window setDelegate:nil];
    [window release];
    [path release];
    [_folder release];
    [self dropPicture];
    [_groups release];
    [_bSide release];
    dispatch_release(_queue);
    [super dealloc];
}

// ---- öffnen ----

- (void)dropPicture                     // liest es noch, darf es sich danach nicht mehr melden
{
    _picture.changed = nil;
    [_picture release];
    _picture = nil;
}
- (void)open:(NSString *)p
{
    cl_show kind = cl_show_kind([p fileSystemRepresentation]);

    [self endTools];
    [p retain];
    [path release];
    path = p;
    [self dropPicture];
    _edited = _canUndo = _canRedo = NO;
    _fresh = YES;
    _tries = 0;
    _wire = NO;
    [_find setText:@""];
    if (kind == CL_SHOW_PICTURE || kind == CL_SHOW_VECTOR) {
        if (![_folder containsObject:path])
            [self readFolder];
        _picture = [[PVPicture alloc] initWithPath:path];
        [self followPicture];
    } else {
        [_folder release];
        _folder = nil;
    }
    [window setTitle:[path lastPathComponent]];
    [_show openPath:path];
}
- (void)readFolder                      // die Bilder neben diesem, zum Blättern
{
    NSString *dir = [path stringByDeletingLastPathComponent];
    NSMutableArray *a = [NSMutableArray array];

    for (NSString *n in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:NULL]) {
        NSString *f = [dir stringByAppendingPathComponent:n];
        cl_show k = [n hasPrefix:@"."] ? CL_SHOW_NONE : cl_show_kind([f fileSystemRepresentation]);

        if (k == CL_SHOW_PICTURE || k == CL_SHOW_VECTOR)
            [a addObject:f];
    }
    [_folder release];
    _folder = [[a sortedArrayUsingSelector:@selector(localizedStandardCompare:)] retain];
}
- (void)openAll:(NSArray *)pictures
{
    [_folder release];
    _folder = [pictures copy];
    _sideOn = _sideSet = YES;
    [self open:pictures[0]];
}
- (void)followPicture
{
    __block PVWindow *me = self;

    _picture.changed = ^{
        pv_image p = [me->_picture pixels];

        me->_round++;
        [[me->_show picture] showImage:[me->_picture image] as:NSMakeSize(p.w, p.h)];
        [me refreshState];
    };
}
- (void)openPicture:(PVPicture *)p
{
    NSString *tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"clipboard-%d.png", getpid()]];

    // die Ansicht liest Dateien: das Bild kurz ablegen, danach gilt der Stand im Speicher
    if (PVWritePixels([p pixels], @"bmp", 0, 72, tmp, NULL)) {
        NSBeep();
        return;
    }
    [self open:tmp];
    [path release];
    path = nil;
    [_folder release];
    _folder = nil;
    [self dropPicture];
    _picture = [p retain];
    [self followPicture];
    [window setTitle:NSLocalizedString(@"Untitled", @"")];
}
- (CLPagesView *)pages { return _ink ?: [_show pages]; }
- (CLDoc *)doc { return _inkDoc ?: [_show doc]; }

- (void)shown                           // Neues ist da, oder Seite, Vergrößerung, Auswahl sind anders
{
    CLPagesView *v = [_show pages];

    if (_fresh && [_show ready]) {
        _fresh = NO;
        if (v) {
            v.editable = [[_show doc] isPDF];
            _mark.pages = v;
            _mark.unit = 1;
            _mark.picture = NO;
            [_mark prepare];
            [_side setPaths:nil];
            [_side setDoc:[_show doc]];
            _side.editable = v.editable;
            if (!_sideSet)
                _sideOn = [[_show doc] pages] > 1;
        } else {
            [_side setDoc:nil];
            [_side setPaths:_folder];
            if (![_folder count] || !_sideSet)
                _sideOn = NO;
            _side.editable = NO;
        }
        [_side setHidden:!_sideOn];
        if (!v || !v.editable)
            _markOn = NO;
        [_mark setHidden:!_markOn];
        [self makeButtons];
        if (!_sized) {
            NSRect most = [[NSScreen mainScreen] visibleFrame], now = [window frame];
            BOOL bare = [self bare];
            CGFloat side = _sideOn ? SIDE_W + 1 : 0, bar = bare ? 0 : PD_TOOLBAR_H + 1;
            NSSize s = [_show wishIn:NSMakeSize(NSWidth(most) * .82 - side, NSHeight(most) * .88 - bar)];

            _sized = YES;
            if (bare)
                [window setMinSize:NSMakeSize(360, 220)];
            s.width = MAX(bare ? 0 : (v ? 720 : 740) + side, s.width + side);
            s.height = MAX(bare ? 0 : 420, s.height + bar);
            now.origin.x = MAX(NSMinX(most) + 6, MIN(NSMidX(now) - s.width / 2, NSMaxX(most) - s.width - 6));
            now.origin.y = MAX(NSMinY(most) + 6, MIN(NSMidY(now) - s.height / 2, NSMaxY(most) - s.height - 6));
            now.size = s;
            [window setFrame:NSIntegralRect(now) display:YES];
        }
        [self layout];
        [window makeFirstResponder:v ?: (id)_frame];
    }
    if (!_shownOnce) {
        _shownOnce = YES;
        [window makeKeyAndOrderFront:nil];
    }
    if (v) {
        [_side sync];
        [self goThere];
        [_side setCurrent:[v currentPage]];
    } else if (_folder)
        [_side setCurrent:(int)[_folder indexOfObject:path ?: @""]];
    [_mark setNeedsDisplay:YES];
    if ([self bare])
        [self floats];
    else
        [_frame setNeedsDisplayInRect:NSMakeRect(0, 0, NSWidth([_frame bounds]), PD_TOOLBAR_H + 2)];
}
- (void)floats
{
    [_top setHidden:NO];
    _top.title = [window title];
    _top.detail = [self subtitle];
    _top.buttons = [_groups lastObject];
    _top.alone = [_show what] == CLShowMovie;
    [_top refresh];
}
- (void)edited
{
    [_side refresh];
    [self refreshState];
}
- (void)refreshState                    // Widerrufen, Wiederholen, geändert
{
    int round = ++_state;

    if ([self doc]) {
        [[self doc] ask:@[ @"state" ] done:^(NSArray *lines, NSString *answer) {
            NSArray *f = [answer componentsSeparatedByString:@" "];

            if (round != _state || [f count] < 4)
                return;
            _canUndo = [f[1] intValue] > 0;
            _canRedo = [f[2] intValue] > 0;
            if (!_ink)
                _edited = [f[3] intValue] > 0;
            [self tellState];
        }];
        return;
    }
    _canUndo = [_picture canUndo];
    _canRedo = [_picture canRedo];
    [self tellState];
}
- (void)tellState
{
    _mark.canUndo = _canUndo;
    _mark.canRedo = _canRedo;
    [_mark setNeedsDisplay:YES];
    [window setDocumentEdited:[self dirty]];
    [_frame setNeedsDisplay:YES];
}
- (BOOL)dirty { return _edited || [_picture dirty] || (_ink && _canUndo); }

// ---- Leiste ----

- (PDToolButton *)button:(NSString *)glyph do:(SEL)action { return [PDToolButton buttonWithGlyph:glyph label:nil target:self action:action]; }
- (void)makeButtons
{
    CLShowWhat w = [_show what];

    [_groups removeAllObjects];
    if (w == CLShowPages) {
        [_groups addObject:@[ [self button:@"info" do:@selector(showInfo:)] ]];
        if ([[_show doc] isPDF])
            [_groups addObject:@[ [self button:@"rotate-cw" do:@selector(turnRight:)], [self button:@"pencil" do:@selector(toggleMark:)] ]];
        [_groups addObject:@[ [self button:@"zoom-out" do:@selector(zoomOut:)], [self button:@"zoom-in" do:@selector(zoomIn:)] ]];
    } else if (w == CLShowPicture) {
        [_groups addObject:@[ [self button:@"info" do:@selector(showInfo:)] ]];
        [_groups addObject:@[ [self button:@"rotate-cw" do:@selector(turnRight:)], [self button:@"crop" do:@selector(crop:)], [self button:@"sliders-horizontal" do:@selector(adjustColor:)],
            [self button:@"pencil" do:@selector(toggleMark:)] ]];
        [_groups addObject:@[ [self button:@"zoom-out" do:@selector(zoomOut:)], [self button:@"zoom-in" do:@selector(zoomIn:)] ]];
        if ([_folder count] > 1)
            [_groups addObject:@[ [self button:@"chevron-left" do:@selector(previous:)], [self button:@"chevron-right" do:@selector(next:)] ]];
    } else if (w == CLShowModel) {
        [_groups addObject:@[ [self button:@"info" do:@selector(showInfo:)] ]];
        [_groups addObject:@[ [self button:@"box" do:@selector(modelViews:)], [self button:@"grid-3x3" do:@selector(toggleWire:)], [self button:@"palette" do:@selector(modelColors:)],
            [self button:@"camera" do:@selector(exportAs:)] ]];
        [_groups addObject:@[ [self button:@"zoom-out" do:@selector(zoomOut:)], [self button:@"zoom-in" do:@selector(zoomIn:)] ]];
    } else if (w != CLShowNothing)
        [_groups addObject:@[ [self button:@"info" do:@selector(showInfo:)] ]];
}
- (NSString *)subtitle
{
    CLPagesView *v = [_show pages];
    NSString *s = [_show detail] ?: @"";

    if (v && !_ink && [[_show doc] pages] > 1)
        s = [NSString stringWithFormat:NSLocalizedString(@"Page %d of %d", @""), [v currentPage] + 1, [[_show doc] pages]];
    else if ([_show picture] && [_show picture].pictureSize.width > 0) {
        NSSize z = [_show picture].pictureSize;
        CGFloat k = _ink ? [_ink scale] : [[_show picture] scale];

        s = [NSString stringWithFormat:@"%d × %d  ·  %d %%", (int)z.width, (int)z.height, (int)lrint(k * ([window backingScaleFactor] ?: 1) * 100)];
    }
    if ([self dirty])
        s = [s length] ? [NSString stringWithFormat:@"%@  ·  %@", s, NSLocalizedString(@"Edited", @"")] : NSLocalizedString(@"Edited", @"");
    return s;
}
- (BOOL)bare { return [_show onDark]; }     // Film und Musik füllen das ganze Fenster
- (void)draw
{
    NSRect b = [_frame bounds], bar = NSMakeRect(0, 0, NSWidth(b), PD_TOOLBAR_H);
    CGFloat side = _sideOn ? SIDE_W : 0, right = NSWidth(b) - PD_EDGE, left = _sideOn ? side + 17 : PD_LIGHTS_W;
    BOOL search = [_show pages] && !_ink;

    if ([self bare]) {
        [[NSColor blackColor] setFill];
        NSRectFill(b);
        return;
    }
    PDDrawToolbarWithSidebar(_frame, bar, side);
    if (side > 0)
        PDDrawSidebar(NSMakeRect(0, PD_TOOLBAR_H, side, NSHeight(b) - PD_TOOLBAR_H));
    _bSide->hidden = ![_show pages] && ![_folder count];
    if (_sideOn)
        PDLayoutButtons(@[ _bSide ], side - 6, PD_TOOLBAR_H, NO);
    else if (!_bSide->hidden)
        left = PD_LIGHTS_W + 44, PDLayoutButtons(@[ _bSide ], PD_LIGHTS_W + 42, PD_TOOLBAR_H, NO), left += 12;
    if (search) {
        NSRect r = PDSearchRect(b);
        NSInteger n = [[_show pages] hits];
        BOOL empty = ![[_find text] length];
        NSString *count = empty ? nil : n ? [NSString stringWithFormat:@"%d/%d", (int)[[_show pages] hit], (int)n] : NSLocalizedString(@"None", @"");
        CGFloat w = count ? PVTextWidth(count, 11, NO) + 14 : 10;

        PDDrawSearch(r, NSLocalizedString(@"Search", @""), empty && ![_find focused], [_find focused]);
        if (count)
            PVTextAt(count, NSMakePoint(NSMaxX(r) - w + 2, NSMidY(r) - 7), 11, PDFaint(), NO);
        [_find place:NSMakeRect(NSMinX(r) + 28, NSMinY(r) + 4, NSWidth(r) - 28 - w, NSHeight(r) - 8)];
        right = NSMinX(r) - 8;
    }
    if ([_find isHidden] == search)
        [_find setHidden:!search];
    for (NSArray *g in _groups) {
        for (PDToolButton *k in g) {
            SEL a = k->action;

            k->on = (a == @selector(toggleMark:) && (_markOn || _ink || _inkSoon)) || (a == @selector(toggleWire:) && _wire) || (a == @selector(crop:) && _crop) || (a == @selector(showInfo:) && _infoOn);
            k->enabled = [self can:a item:nil];
        }
        right = PDLayoutButtons(g, right, PD_TOOLBAR_H, NO) - 8;
    }
    if (right - left - 6 >= 46)     // sonst bliebe nur „…“
        PDDrawTitle([window title], [self subtitle], NSMakePoint(left, PD_TOOLBAR_H / 2), right - left - 6, NO);
}
- (void)layout
{
    NSRect b = [_frame bounds];
    BOOL bare = [self bare];
    CGFloat x = _sideOn && !bare ? SIDE_W + 1 : 0, y = bare ? 0 : PD_TOOLBAR_H + 1, m = _markOn && !bare ? MARK_H : 0;
    NSRect r = NSMakeRect(x, y + m, MAX(10, NSWidth(b) - x), MAX(10, NSHeight(b) - y - m));

    [_side setHidden:!_sideOn || bare];
    [_top setHidden:!bare];
    [_side setFrame:NSMakeRect(0, y, SIDE_W, NSHeight(b) - y)];
    [_mark setFrame:NSMakeRect(x, y, NSWidth(r), MARK_H)];
    [_show setFrame:r];
    [_ink setFrame:r];
    if (_crop) {
        [_crop setFrame:r];
        [self placeCrop];
    }
    [_frame setNeedsDisplay:YES];
}
- (void)barDown:(NSEvent *)e
{
    NSPoint p = [_frame convertPoint:[e locationInWindow] fromView:nil];

    if ([self bare]) {
        if (!([window styleMask] & NSFullScreenWindowMask))
            [window performWindowDragWithEvent:e];
        return;
    }
    if (PDClickButtons(@[ _bSide ], p))
        return;
    for (NSArray *g in _groups)
        if (PDClickButtons(g, p))
            return;
    if (p.y > PD_TOOLBAR_H)
        return;
    if ([_show pages] && !_ink && NSPointInRect(p, PDSearchRect([_frame bounds]))) {
        [_find focus];
        return;
    }
    if ([e clickCount] == 2)
        [window performZoom:nil];
    else
        [window performWindowDragWithEvent:e];
}
- (BOOL)key:(NSEvent *)e                // was die Ansichten übrig lassen
{
    unichar c = [[e charactersIgnoringModifiers] length] ? [[e charactersIgnoringModifiers] characterAtIndex:0] : 0;

    switch (c) {
    case NSLeftArrowFunctionKey: case NSUpArrowFunctionKey: [self previous:nil]; return YES;
    case NSRightArrowFunctionKey: case NSDownArrowFunctionKey: case ' ': [self next:nil]; return YES;
    case '+': case '=': [self zoomIn:nil]; return YES;
    case '-': [self zoomOut:nil]; return YES;
    case '0': [self zoomToFit:nil]; return YES;
    case 27:
        if (_markOn || _ink) {
            [self toggleMark:nil];
            return YES;
        }
        if ([window styleMask] & NSFullScreenWindowMask) {
            [window toggleFullScreen:nil];
            return YES;
        }
        return NO;
    }
    return NO;
}

// ---- Seitenleiste ----

- (void)toggleSide:(id)sender
{
    _sideOn = !_sideOn;
    _sideSet = YES;
    [_side setHidden:!_sideOn];
    [self layout];
    [self shown];
}
- (void)side:(PVSide *)s goTo:(int)page at:(CGFloat)y
{
    CLPagesView *v = [_show pages];

    if (y > 0)                          // eine Überschrift: sie kommt nach oben, nicht in die Mitte
        [v goToPage:page rect:NSMakeRect(0, MAX(0, y - 12), 1, NSHeight([v bounds]) / MAX(.05, [v scale]) * .92)];
    else
        [v goToPage:page];
}
- (void)side:(PVSide *)s open:(NSString *)p
{
    if ([p isEqualToString:path])
        return;
    [self leave:^(BOOL go) {
        if (go)
            [self open:p];
    }];
}
static NSString *list(NSIndexSet *set)
{
    NSMutableArray *a = [NSMutableArray array];

    for (NSUInteger i = [set firstIndex]; i != NSNotFound; i = [set indexGreaterThanIndex:i])
        [a addObject:[NSString stringWithFormat:@"%lu", (unsigned long)i]];
    return [a componentsJoinedByString:@","];
}
- (void)side:(PVSide *)s move:(NSIndexSet *)set before:(int)page
{
    int to = page;                      // vor dem Ziel weggenommene Seiten zählen dort nicht mehr mit

    for (NSUInteger i = [set firstIndex]; i != NSNotFound && (int)i < page; i = [set indexGreaterThanIndex:i])
        to--;
    [self change:@[ @"move", list(set), @(page) ] show:to count:(int)[set count]];
}
- (void)side:(PVSide *)s dropped:(NSArray *)files before:(int)page { [self insertFiles:files at:page]; }
- (NSMenu *)side:(PVSide *)s menuFor:(NSIndexSet *)set
{
    NSMenu *m = [[[NSMenu alloc] initWithTitle:@""] autorelease];
    BOOL edit = [[_show doc] isPDF];

    if (edit) {
        [PDAddItem(m, NSLocalizedString(@"Rotate Left", @""), @selector(turnLeft:), @"", 0) setTarget:self];
        [PDAddItem(m, NSLocalizedString(@"Rotate Right", @""), @selector(turnRight:), @"", 0) setTarget:self];
        [m addItem:[NSMenuItem separatorItem]];
        [PDAddItem(m, NSLocalizedString(@"Insert Blank Page", @""), @selector(insertBlank:), @"", 0) setTarget:self];
        [PDAddItem(m, NSLocalizedString(@"Insert from File…", @""), @selector(insertFile:), @"", 0) setTarget:self];
        [m addItem:[NSMenuItem separatorItem]];
        [PDAddItem(m, NSLocalizedString(@"Save as New Document…", @""), @selector(extractPages:), @"", 0) setTarget:self];
    }
    [PDAddItem(m, NSLocalizedString(@"Export…", @""), @selector(exportAs:), @"", 0) setTarget:self];
    if (edit) {
        [m addItem:[NSMenuItem separatorItem]];
        [PDAddItem(m, [set count] > 1 ? NSLocalizedString(@"Delete Pages", @"") : NSLocalizedString(@"Delete Page", @""), @selector(deletePages:), @"", 0) setTarget:self];
    }
    return m;
}
- (NSString *)pickedPages { return list(_sideOn && [_side picked] ? [_side picked] : [NSIndexSet indexSetWithIndex:(NSUInteger)[[_show pages] currentPage]]); }

// ---- Fenster ----

- (void)leave:(void (^)(BOOL))then
{
    then = [[then copy] autorelease];
    [[self pages] endEditing];
    [self settle:^{                     // was am Bild noch als Beschriftung liegt, zählt mit
        if (![self dirty]) {
            then(YES);
            return;
        }
        [window makeKeyAndOrderFront:nil];
        [PDSheet showInView:_frame icon:@"preview" title:[NSString stringWithFormat:NSLocalizedString(@"Save the changes to “%@”?", @""), [window title]]
                    message:NSLocalizedString(@"Your changes will be lost if you don’t save them.", @"") field:nil mono:nil
                    buttons:@[ NSLocalizedString(@"Don’t Save", @""), NSLocalizedString(@"Cancel", @""), NSLocalizedString(@"Save", @"") ] styles:@[ @"", @"", @"primary" ]
                       done:^(NSInteger i, NSString *f) {
            if (i == 2)
                [self save:^(BOOL ok) { then(ok); }];
            else
                then(i == 0);
        }];
    }];
}
- (BOOL)windowShouldClose:(id)w
{
    if (_busy)                          // wird gerade geschrieben
        return NO;
    if (![self dirty] && !_ink)
        return YES;
    [self leave:^(BOOL go) {
        if (go)
            [window close];
    }];
    return NO;
}
- (void)windowWillClose:(NSNotification *)n
{
    [[self retain] autorelease];
    [owner closed:self];
}
- (void)windowDidResize:(NSNotification *)n { [self layout]; }
@end

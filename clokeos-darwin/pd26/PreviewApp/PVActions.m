// PVActions.m - ClokeOS: siehe PVActions.h
#import "PVActions.h"
#import "CLGlass.h"
#include <notify.h>
#include <sys/stat.h>

static NSString *temporary(NSString *ending)
{
    static int n;

    return [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"clokeos-preview-%d-%d.%@", getpid(), ++n, ending]];
}
static BOOL seeThrough(CGImageRef i) { CGImageAlphaInfo a = i ? CGImageGetAlphaInfo(i) : kCGImageAlphaNone; return a == kCGImageAlphaPremultipliedFirst || a == kCGImageAlphaFirst; }

@implementation PVWindow (Actions)

- (void)fail:(NSString *)title text:(NSString *)text
{
    [PDSheet showInView:(NSView *)_frame icon:@"preview" title:title message:text ?: @"" field:nil mono:nil buttons:@[ NSLocalizedString(@"OK", @"") ] styles:@[ @"primary" ] done:nil];
}
- (void)redraw { [(NSView *)_frame setNeedsDisplay:YES]; }

// ---- was gerade offen ist ----

- (void)endTools
{
    if (_crop)
        [self cropRoom:0];
    [_crop removeFromSuperview];
    _crop = nil;
    [_panel dismiss];
    _panel = nil;
    _infoOn = NO;
    [self endInk];
}
- (PVPanel *)panel:(NSString *)title message:(NSString *)message right:(BOOL)right size:(NSSize)size buttons:(NSArray *)buttons done:(BOOL (^)(NSInteger))done
{
    __block PVWindow *me = self;

    [_panel dismiss];
    _infoOn = NO;
    done = [[done copy] autorelease];
    _panel = [PVPanel showIn:(NSView *)_frame right:right title:title message:message size:size buttons:buttons done:^BOOL(NSInteger i) {
        PVPanel *was = me->_panel;

        if (!done(i))
            return NO;
        if (me->_panel == was)
            me->_panel = nil;
        [me redraw];
        return YES;
    }];
    return _panel;
}
- (void)password:(CLDoc *)doc
{
    NSString *text = _tries++ ? NSLocalizedString(@"That password is not right. Try again.", @"") : NSLocalizedString(@"This document is protected. Enter its password.", @"");

    [self layout];
    [window makeKeyAndOrderFront:nil];
    _shownOnce = YES;
    PVPanel *p = [self panel:[path lastPathComponent] message:text right:NO size:NSMakeSize(320, 34) buttons:@[ NSLocalizedString(@"Cancel", @""), NSLocalizedString(@"Open", @"") ] done:^BOOL(NSInteger i) {
        if (i == 1)
            [doc unlock:[(CLField *)[[_panel.body subviews] objectAtIndex:0] text]];
        else
            [window performSelector:@selector(close) withObject:nil afterDelay:0];
        return YES;
    }];
    CLField *f = [[[CLField alloc] initWithFrame:NSMakeRect(0, 2, 320, 30) secure:YES] autorelease];
    f.submit = ^{ [p finish:1]; };
    f.cancel = ^{ [p finish:0]; };
    [p.body addSubview:f];
    [f focus];
}

// ---- Suchen und Bewegen ----

- (void)search
{
    [[_show pages] find:[_find text]];
    [self redraw];
}
- (void)focusFind:(id)sender { [_find focus]; [self redraw]; }
- (void)findNext:(id)sender { [[_show pages] findNext:1]; }
- (void)findPrevious:(id)sender { [[_show pages] findNext:-1]; }
- (id)zoomer { return [self pages] ?: (id)[_show picture] ?: (id)[_show model]; }
- (void)zoomIn:(id)sender { [[self zoomer] zoomIn:sender]; }
- (void)zoomOut:(id)sender { [[self zoomer] zoomOut:sender]; }
- (void)zoomToFit:(id)sender { [[self zoomer] zoomToFit:sender]; }
- (void)zoomToWidth:(id)sender { [[self pages] zoomToWidth:sender]; }
- (void)actualSize:(id)sender { [[self zoomer] actualSize:sender]; }
- (void)step:(int)d
{
    CLPagesView *v = [_show pages];
    NSUInteger i = path ? [_folder indexOfObject:path] : NSNotFound;

    if (v) {
        [v goToPage:[v currentPage] + d];
        return;
    }
    if (i == NSNotFound || _crop || _panel || (NSInteger)i + d < 0 || i + d >= [_folder count])
        return;
    [self side:_side open:_folder[i + d]];
}
- (void)previous:(id)sender { [self step:-1]; }
- (void)next:(id)sender { [self step:1]; }
- (void)firstPage:(id)sender { [[_show pages] goToPage:0]; }
- (void)lastPage:(id)sender { [[_show pages] goToPage:[[_show doc] pages] - 1]; }
- (void)goToPage:(id)sender
{
    int n = [[_show doc] pages];
    __block CLField *f = nil;
    PVPanel *p = [self panel:NSLocalizedString(@"Go to Page", @"") message:[NSString stringWithFormat:NSLocalizedString(@"Enter a number from 1 to %d.", @""), n] right:NO size:NSMakeSize(240, 34)
                     buttons:@[ NSLocalizedString(@"Cancel", @""), NSLocalizedString(@"Go", @"") ] done:^BOOL(NSInteger i) {
        int to = [[f text] intValue];

        if (i == 1 && (to < 1 || to > n)) {
            NSBeep();
            return NO;
        }
        if (i == 1)
            [[_show pages] goToPage:to - 1];
        return YES;
    }];
    f = [[[CLField alloc] initWithFrame:NSMakeRect(0, 2, 240, 30) secure:NO] autorelease];
    f.submit = ^{ [p finish:1]; };
    f.cancel = ^{ [p finish:0]; };
    [p.body addSubview:f];
    [f setText:[NSString stringWithFormat:@"%d", [[_show pages] currentPage] + 1]];
    [f focus];
}

// ---- Bild beschriften ----

- (void)pagesChanged:(CLPagesView *)v
{
    [_mark setNeedsDisplay:YES];
    [(NSView *)_frame setNeedsDisplayInRect:NSMakeRect(0, 0, NSWidth([(NSView *)_frame bounds]), PD_TOOLBAR_H + 2)];
}
- (void)pagesEdited:(CLPagesView *)v { [self refreshState]; }
- (void)endInk
{
    if (_ink == nil)
        return;
    [_ink stop];
    [_ink removeFromSuperview];
    [_ink release];
    _ink = nil;
    _inkDoc.changed = nil;
    [_inkDoc close];
    [_inkDoc release];
    _inkDoc = nil;
    unlink([_inkFile fileSystemRepresentation]);
    [_inkFile release];
    _inkFile = nil;
    _mark.pages = [_show pages];
    _markOn = NO;
    [_mark setHidden:YES];
    [_show setHidden:NO];
    [window makeFirstResponder:(NSView *)_frame];
    [self layout];
    [self refreshState];
}
- (void)startInk
{
    NSString *file = temporary(@"pdf");

    _busy = _inkSoon = YES;             // bei großen Bildern dauert es einen Moment, der Knopf zeigt es
    [self redraw];
    [_picture load:^(BOOL ok) {
        pv_image p = [_picture pixels];

        if (!ok) {
            _busy = _inkSoon = NO;
            [self redraw];
            NSBeep();
            return;
        }
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
            NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
            NSString *error = [PVWritePixels(p, @"page", 0, 72, file, NULL) retain];

            dispatch_async(dispatch_get_main_queue(), ^{
                _busy = _inkSoon = NO;
                if (error) {
                    [self fail:error text:nil];
                    [error release];
                    return;
                }
                __block PVWindow *me = self;
                __block BOOL first = YES;
                _inkFile = [file copy];
                _inkDoc = [[CLDoc alloc] initWithPath:file];
                _ink = [[CLPagesView alloc] initWithFrame:[_show frame]];
                _ink.editable = YES;
                _ink.delegate = self;
                _ink.paper = PDColor(0xf1f0f5, 0x1b1a1f);
                [_ink setDoc:_inkDoc];
                [_ink zoomToFit:nil];
                _inkDoc.changed = ^{
                    [me->_ink reload];
                    if (first && me->_inkDoc.state == CLDocReady) {     // erst jetzt ist das Bild da: ohne Flackern umschalten
                        first = NO;
                        [me->_ink zoomToFit:nil];
                        [me->_show setHidden:YES];
                    }
                };
                [(NSView *)_frame addSubview:_ink];
                _mark.pages = _ink;
                _mark.picture = YES;
                _mark.unit = MAX(.9, MAX(p.w, p.h) / 600.);
                [_mark prepare];
                _markOn = YES;
                [_mark setHidden:NO];
                [self layout];
                [window makeFirstResponder:_ink];
                [self refreshState];
            });
            [pool release];
        });
    }];
}
- (void)settle:(void (^)(void))then
{
    then = [[then copy] autorelease];
    if (_ink == nil) {
        then();
        return;
    }
    [_ink endEditing];
    [_inkDoc ask:@[ @"state" ] done:^(NSArray *lines, NSString *answer) {
        pv_image p = [_picture pixels];
        NSArray *f = [answer componentsSeparatedByString:@" "];

        if ([f count] < 4 || [f[1] intValue] <= 0) {            // nichts gemalt
            [self endInk];
            then();
            return;
        }
        [_inkDoc drawPage:0 width:p.w height:p.h clear:seeThrough([_picture image]) done:^(uint8_t *px) {
            [self endInk];
            if (px)
                [_picture paint:px];
            else
                NSBeep();
            then();
        }];
    }];
}
- (void)toggleMark:(id)sender
{
    if ([_show picture]) {
        [self closeSmall];
        if (_ink)
            [self settle:^{ [self redraw]; }];
        else
            [self startInk];
        return;
    }
    _markOn = !_markOn;
    if (!_markOn)
        [_show pages].tool = CLToolSelect;
    [_mark setHidden:!_markOn];
    [self layout];
}
- (void)closeSmall                      // Karte rechts und Beschneiden räumen das Feld für das nächste Werkzeug
{
    [_crop removeFromSuperview];
    _crop = nil;
    if (_panel) {
        PVPanel *p = _panel;

        _panel = nil;
        [p dismiss];
        if (_infoOn)
            _infoOn = NO;
        else if (_picture && [_picture loaded] && [_show picture]) {
            pv_image s = [_picture pixels];

            _round++;                   // die Vorschau der Farbregler zurücknehmen
            [[_show picture] showImage:[_picture image] as:NSMakeSize(s.w, s.h)];
        }
    }
}
- (void)onPicture:(void (^)(void))work  // mit fertigem Stand in voller Größe
{
    work = [[work copy] autorelease];
    [self closeSmall];
    [self settle:^{
        _busy = YES;
        [_picture load:^(BOOL ok) {
            _busy = NO;
            ok ? work() : NSBeep();
        }];
    }];
}

// ---- Unterschrift und Bild absetzen ----

static NSString *signatureFile(void) { return [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/org.clokeos.Preview/Signatures.plist"]; }
static NSMutableArray *signatures(void) { return [NSMutableArray arrayWithContentsOfFile:signatureFile()] ?: [NSMutableArray array]; }
static void keepSignatures(NSArray *a)
{
    NSString *f = signatureFile();

    [[NSFileManager defaultManager] createDirectoryAtPath:[f stringByDeletingLastPathComponent] withIntermediateDirectories:YES attributes:nil error:NULL];
    [a writeToFile:f atomically:YES];
    chmod([f fileSystemRepresentation], 0600);          // geht niemanden sonst etwas an
}
static NSArray *strokesOf(NSArray *flat)                // [[x, y, x, y …] …] -> [[NSValue …] …]
{
    NSMutableArray *all = [NSMutableArray array];

    for (NSArray *l in flat) {
        NSMutableArray *a = [NSMutableArray array];

        for (NSUInteger i = 0; i + 1 < [l count]; i += 2)
            [a addObject:[NSValue valueWithPoint:NSMakePoint([l[i] doubleValue], [l[i + 1] doubleValue])]];
        [all addObject:a];
    }
    return all;
}
static void drawStrokes(NSArray *strokes, NSRect r, CGFloat width, NSColor *color)      // 0…1 breit, Höhe im selben Maß
{
    NSBezierPath *p = [NSBezierPath bezierPath];

    [p setLineWidth:width];
    [p setLineCapStyle:NSRoundLineCapStyle];
    [p setLineJoinStyle:NSRoundLineJoinStyle];
    for (NSArray *l in strokes)
        for (NSUInteger i = 0; i < [l count]; i++) {
            NSPoint q = [l[i] pointValue], at = NSMakePoint(NSMinX(r) + q.x * NSWidth(r), NSMinY(r) + q.y * NSWidth(r));

            i ? [p lineToPoint:at] : [p moveToPoint:at];
            if ([l count] == 1)
                [p lineToPoint:NSMakePoint(at.x + .1, at.y)];
        }
    [color setStroke];
    [p stroke];
}
- (void)newSignature
{
    NSMutableArray *strokes = [NSMutableArray array];
    PVPanel *p = [self panel:NSLocalizedString(@"New Signature", @"") message:NSLocalizedString(@"Sign with the mouse or the touchpad.", @"") right:NO size:NSMakeSize(480, 190)
                     buttons:@[ NSLocalizedString(@"Clear", @""), NSLocalizedString(@"Cancel", @""), NSLocalizedString(@"Done", @"") ] done:^BOOL(NSInteger i) {
        CGFloat x0 = 1e9, y0 = 1e9, x1 = -1e9;

        if (i == 0) {
            [strokes removeAllObjects];
            [_panel setNeedsDisplay:YES];
            return NO;
        }
        if (i == 1)
            return YES;
        for (NSArray *l in strokes)
            for (NSValue *v in l) {
                x0 = MIN(x0, [v pointValue].x);
                x1 = MAX(x1, [v pointValue].x);
                y0 = MIN(y0, [v pointValue].y);
            }
        NSMutableArray *flat = [NSMutableArray array], *all = signatures();
        for (NSArray *l in strokes) {
            NSMutableArray *a = [NSMutableArray array];

            for (NSValue *v in l)
                [a addObjectsFromArray:@[ @(([v pointValue].x - x0) / MAX(20, x1 - x0)), @(([v pointValue].y - y0) / MAX(20, x1 - x0)) ]];
            [flat addObject:a];
        }
        [all insertObject:flat atIndex:0];
        keepSignatures(all);
        [[self pages] placeInk:strokesOf(flat)];
        return YES;
    }];
    PVFlipped *b = (PVFlipped *)p.body;
    __block PVFlipped *view = b;

    p.able = ^BOOL { return [strokes count] > 0; };
    b.draw = ^(NSRect r) {
        PDFillRounded(r, 12, [NSColor whiteColor]);
        [[NSColor colorWithCalibratedWhite:0 alpha:.14] setStroke];
        [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(r, .5, .5) xRadius:12 yRadius:12] stroke];
        [[NSColor colorWithCalibratedWhite:0 alpha:.2] setFill];
        NSRectFillUsingOperation(NSMakeRect(40, NSMaxY(r) - 48, NSWidth(r) - 80, 1), NSCompositeSourceOver);
        PVTextAt(@"×", NSMakePoint(26, NSMaxY(r) - 60), 15, [NSColor colorWithCalibratedWhite:0 alpha:.35], NO);
        drawStrokes(strokes, NSMakeRect(0, 0, 1, 1), 2.6, PDFixed(0x16161a));
    };
    b.mouse = ^(NSEvent *e, NSPoint q) {
        if ([e type] == NSLeftMouseDown)
            [strokes addObject:[NSMutableArray array]];
        q = NSMakePoint(MAX(3, MIN(477, q.x)), MAX(3, MIN(187, q.y)));
        NSPoint last = [[strokes lastObject] count] ? [[[strokes lastObject] lastObject] pointValue] : NSMakePoint(-99, 0);
        if ([strokes count] && hypot(q.x - last.x, q.y - last.y) > 1.2)
            [[strokes lastObject] addObject:[NSValue valueWithPoint:q]];
        [view setNeedsDisplay:YES];
        if ([e type] == NSLeftMouseUp || ([strokes count] == 1 && [strokes[0] count] < 3))
            [_panel setNeedsDisplay:YES];                       // der Knopf Fertig gilt jetzt
    };
}
- (void)useSignature:(NSMenuItem *)i
{
    NSArray *a = signatures();

    if ([i tag] < 0)
        [self newSignature];
    else if ([i tag] >= 1000 && [i tag] - 1000 < (NSInteger)[a count]) {
        NSMutableArray *m = [[a mutableCopy] autorelease];

        [m removeObjectAtIndex:(NSUInteger)[i tag] - 1000];
        keepSignatures(m);
    } else if ([i tag] < (NSInteger)[a count])
        [[self pages] placeInk:strokesOf(a[[i tag]])];
}
- (void)mark:(PVMark *)m signature:(NSEvent *)e
{
    NSMenu *menu = [[[NSMenu alloc] initWithTitle:@""] autorelease], *gone = [[[NSMenu alloc] initWithTitle:@""] autorelease];
    NSArray *all = signatures();

    if (![all count]) {
        [self newSignature];
        return;
    }
    for (NSUInteger i = 0; i < [all count] && i < 12; i++) {
        NSArray *s = strokesOf(all[i]);
        NSImage *image = [[[NSImage alloc] initWithSize:NSMakeSize(110, 34)] autorelease];
        CGFloat high = 0;

        for (NSArray *l in s)
            for (NSValue *v in l)
                high = MAX(high, [v pointValue].y);
        [image lockFocus];
        NSAffineTransform *t = [NSAffineTransform transform];
        [t translateXBy:0 yBy:34];
        [t scaleXBy:1 yBy:-1];
        [t concat];
        CGFloat w = MIN(104, 28 / MAX(high, .05));
        drawStrokes(s, NSMakeRect(3, 3, w, w), 1.3, PDInk());
        [image unlockFocus];
        for (int k = 0; k < 2; k++) {
            NSMenuItem *it = [k ? gone : menu addItemWithTitle:[NSString stringWithFormat:NSLocalizedString(@"Signature %d", @""), (int)i + 1] action:@selector(useSignature:) keyEquivalent:@""];

            [it setTarget:self];
            [it setTag:(NSInteger)i + (k ? 1000 : 0)];
            [it setImage:image];
        }
    }
    [menu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *n = [menu addItemWithTitle:NSLocalizedString(@"New Signature…", @"") action:@selector(useSignature:) keyEquivalent:@""];
    [n setTarget:self];
    [n setTag:-1];
    [[menu addItemWithTitle:NSLocalizedString(@"Remove", @"") action:NULL keyEquivalent:@""] setSubmenu:gone];
    [NSMenu popUpContextMenu:menu withEvent:e forView:m];
}
static NSArray *pictureTypes(void) { return @[ @"png", @"jpg", @"jpeg", @"heic", @"webp", @"avif", @"gif", @"tif", @"tiff", @"bmp", @"jp2" ]; }
- (void)placePicture:(NSString *)file   // MuPDF liest nicht alles, was die Bildansicht kann: über PNG
{
    int w = 0, h = 0;
    uint8_t *px = CLReadPicture(file, 3000, &w, &h);
    NSString *tmp = temporary(@"png");

    if (px == NULL) {
        NSBeep();
        return;
    }
    CLPremultiply(px, w, h);
    if (PVWritePixels((pv_image){ px, w, h }, @"png", 0, 72, tmp, NULL) == nil)
        [[self pages] place:tmp];
    free(px);
}
- (void)markPicture:(PVMark *)m
{
    NSArray *a = PVRunPanel(@{ @"purpose": @"open", @"files": @YES, @"types": pictureTypes(), @"title": NSLocalizedString(@"Choose a Picture", @""),
                               @"near": @YES, @"directory": [path stringByDeletingLastPathComponent] ?: @"" });

    if ([a count])
        [self placePicture:a[0]];
}

// ---- Verlauf und Zwischenablage ----

- (void)undo:(id)sender
{
    if ([self doc]) {
        [[self pages] endEditing];
        [[self pages] edit:@[ @"undo" ] page:-1];
    } else
        [_picture undo];
}
- (void)redo:(id)sender { [self doc] ? [[self pages] edit:@[ @"redo" ] page:-1] : [_picture redo]; }
- (void)clipboard:(pv_image)p owned:(BOOL)owned
{
    NSString *png = temporary(@"png"), *tiff = temporary(@"tiff");

    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
        NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
        BOOL ok = PVWritePixels(p, @"png", 0, 72, png, NULL) == nil && PVWritePixels(p, @"tiff", 0, 72, tiff, NULL) == nil;
        NSData *a = [[NSData alloc] initWithContentsOfFile:png], *b = [[NSData alloc] initWithContentsOfFile:tiff];

        unlink([png fileSystemRepresentation]);
        unlink([tiff fileSystemRepresentation]);
        if (owned)
            free(p.px);
        dispatch_async(dispatch_get_main_queue(), ^{
            NSPasteboard *board = [NSPasteboard generalPasteboard];

            if (ok && a && b) {
                [board declareTypes:@[ NSTIFFPboardType, @"public.png" ] owner:nil];
                [board setData:b forType:NSTIFFPboardType];
                [board setData:a forType:@"public.png"];
            } else
                NSBeep();
            [a release];
            [b release];
            [self release];
        });
        [pool release];
    });
    [self retain];
}
- (void)copy:(id)sender
{
    CLPagesView *v = [self pages];

    if (v) {
        if (_ink == nil || [v chosen] || [[v selectedText] length]) {
            if ([v chosen] || [[v selectedText] length]) {
                [v copy:sender];
                return;
            }
            NSSize s = [[_show doc] sizeOfPage:[v currentPage]];
            int w = (int)(s.width * 150 / 72), h = (int)(s.height * 150 / 72);

            [[_show doc] drawPage:[v currentPage] width:w height:h clear:NO done:^(uint8_t *px) {       // nichts gewählt: die Seite als Bild
                px ? [self clipboard:(pv_image){ px, w, h } owned:YES] : NSBeep();
            }];
            return;
        }
    }
    if ([_show picture])
        [self onPicture:^{
            pv_image p = [_picture pixels], q = pv_turn(p, 0);  // eigene Kopie, das Bild kann sich inzwischen ändern

            q.px ? [self clipboard:q owned:YES] : NSBeep();
        }];
    else if ([_show model])
        [self model:1600 clear:YES then:^(pv_image p) { [self clipboard:p owned:YES]; }];
}
NSString *PVClipboardPicture(void)
{
    NSPasteboard *b = [NSPasteboard generalPasteboard];

    for (NSArray *t in @[ @[ @"public.png", @"png" ], @[ NSTIFFPboardType, @"tiff" ], @[ @"public.tiff", @"tiff" ], @[ @"public.jpeg", @"jpg" ], @[ @"image/png", @"png" ] ]) {
        NSData *d = [b dataForType:t[0]];
        NSString *f = temporary(t[1]);

        if ([d length] && [d writeToFile:f atomically:NO])
            return f;
    }
    NSArray *files = [b propertyListForType:NSFilenamesPboardType];
    return [files count] == 1 && [pictureTypes() containsObject:[[files[0] pathExtension] lowercaseString]] ? files[0] : nil;
}
- (void)paste:(id)sender
{
    NSString *f = [self pages].editable ? PVClipboardPicture() : nil;

    f ? [self placePicture:f] : NSBeep();
}
- (void)delete:(id)sender
{
    if ([window firstResponder] == _side && [[_show doc] isPDF])
        [self deletePages:sender];
    else
        [[self pages] delete:sender];
}
- (void)selectAll:(id)sender { [[self pages] selectAll:sender]; }

// ---- drehen, spiegeln, beschneiden ----

- (void)turn:(int)q
{
    if ([[_show doc] isPDF])
        [[_show pages] edit:@[ @"rotate", [self pickedPages], @(90 * q) ] page:-1];
    else if ([_show picture])
        [self onPicture:^{ [_picture turn:q]; }];
}
- (void)turnLeft:(id)sender { [self turn:-1]; }
- (void)turnRight:(id)sender { [self turn:1]; }
- (void)flipAcross:(id)sender { [self onPicture:^{ [_picture flip:NO]; }]; }
- (void)flipDown:(id)sender { [self onPicture:^{ [_picture flip:YES]; }]; }
- (void)cropRoom:(CGFloat)n             // Platz für die Griffe rund ums Bild
{
    CLPictureView *p = [_show picture];

    if (n > 0 && ![p fits])
        [p zoomToFit:nil];
    p.top = p.bottom = p.side = n;
    [p setNeedsDisplay:YES];
    if (n <= 0 && _spot) {              // die Seite wieder so, wie sie war
        [[_show pages] goToSpot:_spot];
        [_spot release];
        _spot = nil;
    }
}
- (void)placeCrop
{
    NSView *v = [_show pages] ?: (NSView *)[_show picture];
    NSRect r = [_show pages] ? [[_show pages] rectOfPage:[[_show pages] currentPage]] : [[_show picture] place];

    _crop.area = [_crop convertRect:r fromView:v];
}
- (void)crop:(id)sender
{
    CLPagesView *v = [_show pages];
    int page = [v currentPage];
    void (^start)(NSSize) = ^(NSSize real) {
        __block PVWindow *me = self;

        _crop = [[[PVCrop alloc] initWithFrame:[_show frame]] autorelease];
        _crop.real = real;
        [(NSView *)_frame addSubview:_crop];
        [self cropRoom:22];
        [self placeCrop];
        [window makeFirstResponder:_crop];
        _crop.done = ^(BOOL take, NSRect r) {
            me->_crop = nil;
            [me cropRoom:0];
            if (take && v)
                [v edit:@[ @"crop", @(page), [NSString stringWithFormat:@"%g,%g,%g,%g", NSMinX(r) * real.width, NSMinY(r) * real.height, NSMaxX(r) * real.width, NSMaxY(r) * real.height] ] page:-1];
            else if (take)
                [me->_picture cut:r];
            [me redraw];
        };
        [self redraw];
    };

    if (_crop) {
        [_crop removeFromSuperview];
        _crop = nil;
        [self cropRoom:0];
        [self redraw];
        return;
    }
    if (v) {
        [v endEditing];
        [_spot release];
        _spot = [[v spot] retain];
        [v zoomToFit:nil];
        [v goToPage:page];
        start([[_show doc] sizeOfPage:page]);
        return;
    }
    [self onPicture:^{
        pv_image p = [_picture pixels];

        [[_show picture] zoomToFit:nil];
        start(NSMakeSize(p.w, p.h));
    }];
}
- (void)uncrop:(id)sender { [[_show pages] edit:@[ @"crop", @([[_show pages] currentPage]), @"all" ] page:-1]; }

// ---- Farben und Größe ----

- (void)adjustColor:(id)sender
{
    if (_panel) {
        [_panel finish:1];
        return;
    }
    [self onPicture:^{
        static const struct { const char *name; int at; CGFloat low; } v[] = { { N_("Exposure"), 0, -1 }, { N_("Contrast"), 1, -1 }, { N_("Highlights"), 2, -1 }, { N_("Shadows"), 3, -1 }, { N_("Saturation"), 4, -1 },
            { N_("Temperature"), 5, -1 }, { N_("Tint"), 6, -1 }, { N_("Sepia"), 7, 0 }, { N_("Sharpness"), 8, 0 } };
        pv_image p = [_picture pixels];
        CGFloat k = MIN(1, 1400. / MAX(p.w, p.h));
        // gerechnet wird beim Schieben mit einem kleinen Abbild; es gehört den Blöcken, bis der letzte fertig ist
        pv_image small = k < 1 ? pv_scale(p, MAX(1, (int)(p.w * k)), MAX(1, (int)(p.h * k))) : pv_turn(p, 0);
        NSData *keep = small.px ? [NSData dataWithBytesNoCopy:small.px length:(NSUInteger)small.w * (NSUInteger)small.h * 4 freeWhenDone:YES] : nil;
        __block pv_look look = { 0 };
        __block pv_look *l = &look;
        NSMutableData *bars = [NSMutableData dataWithLength:3 * 64 * sizeof(float)];
        NSMutableArray *sliders = [NSMutableArray array];
        dispatch_queue_t queue = _queue;

        if (keep == nil) {
            NSBeep();
            return;
        }
        (void)l;
        pv_histogram(small, [bars mutableBytes]);
        __block PVPanel *panel = nil;
        void (^show)(void) = [[^{
            pv_look now = look;
            int round = ++_round;

            [panel setNeedsDisplay:YES];
            dispatch_async(queue, ^{
                if (round != _round)    // inzwischen steht der Regler woanders
                    return;
                pv_image in = { (uint8_t *)[keep bytes], small.w, small.h }, o = pv_adjust(in, &now);
                CGImageRef i = o.px ? CLImageFromReady(o.px, o.w, o.h) : NULL;
                NSMutableData *h = [[NSMutableData alloc] initWithLength:3 * 64 * sizeof(float)];

                if (o.px)
                    pv_histogram(o, [h mutableBytes]);
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (i && round == _round && [_show picture]) {
                        [[_show picture] showImage:i as:NSMakeSize(p.w, p.h)];
                        [bars setData:h];
                        [panel.body setNeedsDisplay:YES];
                    }
                    CGImageRelease(i);
                    [h release];
                });
            });
        } copy] autorelease];
        panel = [self panel:NSLocalizedString(@"Adjust Color", @"") message:nil right:YES size:NSMakeSize(246, 74 + 9 * 42) buttons:@[ NSLocalizedString(@"Reset", @""), NSLocalizedString(@"Cancel", @""), NSLocalizedString(@"Apply", @"") ]
            done:^BOOL(NSInteger i) {
            pv_look now = look;

            if (i == 0) {
                look = (pv_look){ 0 };
                for (PVSlider *s in sliders)
                    s.value = 0;
                show();
                return NO;
            }
            _round++;
            if (i == 2 && !pv_look_is_plain(&now))
                [_picture adjust:&now];
            else
                [[_show picture] showImage:[_picture image] as:NSMakeSize(p.w, p.h)];
            return YES;
        }];
        ((PVFlipped *)panel.body).draw = ^(NSRect r) {          // Verteilung der Helligkeit
            const float (*b)[64] = [bars bytes];
            NSRect box = NSMakeRect(0, 0, NSWidth(r), 62);
            static const unsigned c[3] = { 0xff4b42, 0x35c65a, 0x3a86ff };

            PDFillRounded(box, 9, PDDark() ? PDFixed(0x1d1c21) : PDFixed(0x2b2a30));
            for (int k = 0; k < 3; k++) {
                NSBezierPath *q = [NSBezierPath bezierPath];

                [q moveToPoint:NSMakePoint(5, 58)];
                for (int i = 0; i < 64; i++)
                    [q lineToPoint:NSMakePoint(5 + (NSWidth(box) - 10) * i / 63, 58 - 52 * sqrtf(b[k][i]))];
                [q lineToPoint:NSMakePoint(NSWidth(box) - 5, 58)];
                [q closePath];
                [PDAlpha(PDFixed(c[k]), .5) setFill];
                [q fill];
            }
        };
        for (int i = 0; i < 9; i++) {
            __block PVSlider *s = nil;
            int at = v[i].at;

            s = [PVSlider sliderIn:panel.body at:NSMakeRect(0, 74 + i * 42, [panel inner].width, 36) label:NSLocalizedString([NSString stringWithUTF8String:v[i].name], @"") from:v[i].low to:1 rest:0 value:0 changed:^(BOOL done) {
                (&look.light)[at] = (float)s.value;
                show();
            }];
            [sliders addObject:s];
        }
    }];
}
- (void)adjustSize:(id)sender
{
    [self onPicture:^{
        pv_image p = [_picture pixels];
        __block CLField *w = nil, *h = nil;
        __block BOOL tied = YES;
        __block int W = p.w, H = p.h;
        PVPanel *panel = [self panel:NSLocalizedString(@"Adjust Size", @"") message:[NSString stringWithFormat:NSLocalizedString(@"This picture is %d × %d pixels.", @""), p.w, p.h] right:NO size:NSMakeSize(330, 112)
                             buttons:@[ NSLocalizedString(@"Cancel", @""), NSLocalizedString(@"Resize", @"") ] done:^BOOL(NSInteger i) {
            if (i == 1 && (W != p.w || H != p.h))
                return [_picture scaleTo:NSMakeSize(W, H)];
            return YES;
        }];
        __block PVPanel *me = panel;
        BOOL (^good)(void) = ^BOOL { return W > 0 && H > 0 && W <= 30000 && H <= 30000 && (long long)W * H <= 200000000; };

        panel.able = good;
        ((PVFlipped *)panel.body).draw = ^(NSRect r) {
            PVTextAt(NSLocalizedString(@"Width", @""), NSMakePoint(2, 0), 12, PDFaint(), NO);
            PVTextAt(NSLocalizedString(@"Height", @""), NSMakePoint(172, 0), 12, PDFaint(), NO);
            NSString *s = good() ? [NSString stringWithFormat:@"%d %%", (int)lrint(100. * W / p.w)] : @"";
            PVTextAt(s, NSMakePoint(NSWidth(r) - 2 - PVTextWidth(s, 12, NO), 60), 12, PDFaint(), NO);
        };
        for (int i = 0; i < 2; i++) {
            __block CLField *f = [[[CLField alloc] initWithFrame:NSMakeRect(i * 170, 18, 160, 30) secure:NO] autorelease];

            i ? (h = f) : (w = f);
            [f setText:[NSString stringWithFormat:@"%d", i ? p.h : p.w]];
            f.changed = ^{
                int v = [[f text] intValue];

                if (i) {
                    H = v;
                    if (tied)
                        W = v > 0 ? MAX(1, (int)lrint((double)v * p.w / p.h)) : 0, [w setText:W ? [NSString stringWithFormat:@"%d", W] : @""];
                } else {
                    W = v;
                    if (tied)
                        H = v > 0 ? MAX(1, (int)lrint((double)v * p.h / p.w)) : 0, [h setText:H ? [NSString stringWithFormat:@"%d", H] : @""];
                }
                [me setNeedsDisplay:YES];
                [me.body setNeedsDisplay:YES];
            };
            f.submit = ^{ [me finish:1]; };
            f.cancel = ^{ [me finish:0]; };
            [panel.body addSubview:f];
        }
        w.next = h;
        h.next = w;
        __block PVChoice *c = [PVChoice choiceIn:panel.body at:NSMakeRect(0, 54, 230, 28) labels:@[ NSLocalizedString(@"Proportional", @""), NSLocalizedString(@"Free", @"") ] selected:0 changed:^{
            tied = c.selected == 0;
            if (tied)
                w.changed();
        }];
        [PVChoice choiceIn:panel.body at:NSMakeRect(0, 88, 330, 26) labels:@[ @"25 %", @"50 %", @"75 %", @"150 %", @"200 %" ] selected:-1 changed:nil];
        __block PVChoice *quick = [[panel.body subviews] lastObject];
        quick.changed = ^{
            static const double k[] = { .25, .5, .75, 1.5, 2 };

            W = MAX(1, (int)lrint(p.w * k[quick.selected]));
            H = MAX(1, (int)lrint(p.h * k[quick.selected]));
            [w setText:[NSString stringWithFormat:@"%d", W]];
            [h setText:[NSString stringWithFormat:@"%d", H]];
            [me setNeedsDisplay:YES];
            [me.body setNeedsDisplay:YES];
        };
        [w focus];
    }];
}
- (void)setWallpaper:(id)sender
{
    [self onPicture:^{
        NSString *e = [[path pathExtension] lowercaseString], *use = path;

        if (use == nil || [self dirty] || ![@[ @"png", @"jpg", @"jpeg" ] containsObject:e]) {   // Dock liest die Datei bei jedem Start: ein fertiges PNG
            NSString *dir = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/org.clokeos.Preview"];

            use = [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"Wallpaper-%ld.png", (long)time(NULL)]];
            [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
            if (PVWritePixels([_picture pixels], @"png", 0, 72, use, NULL)) {
                NSBeep();
                return;
            }
        }
        CFPreferencesSetAppValue(CFSTR("DesktopPicture"), use, CFSTR("org.puredarwin.Dock"));
        CFPreferencesAppSynchronize(CFSTR("org.puredarwin.Dock"));
        notify_post("org.puredarwin.Dock.prefs");
    }];
}

// ---- Seiten ----

- (void)goThere
{
    int n = [[_show doc] pages], count = _thereCount < 0 ? n - _thereWas : _thereCount, page = _there;

    if (count <= 0 || page + count > n)
        return;                         // die neue Seitenzahl kommt erst noch
    _thereCount = 0;
    [_side pickPages:NSMakeRange((NSUInteger)page, (NSUInteger)count)];
    [[_show pages] goToPage:page];
}
- (void)change:(NSArray *)edit show:(int)page count:(int)n
{
    int was = [[_show doc] pages];

    [[_show pages] edit:edit page:-1 then:^(NSString *answer) {
        _there = page;
        _thereCount = n;
        _thereWas = was;
        [self goThere];
    }];
}
- (void)insertFiles:(NSArray *)files at:(int)page
{
    for (NSString *f in [files reverseObjectEnumerator])        // jedes kommt vor das vorige
        [self change:@[ @"insert", @(page), f ] show:page count:-1];
}
- (int)afterPicked
{
    int last = [[_show pages] currentPage];

    for (NSString *s in [[self pickedPages] componentsSeparatedByString:@","])
        last = MAX(last, [s intValue]);
    return last + 1;
}
- (void)insertBlank:(id)sender
{
    NSSize s = [[_show doc] sizeOfPage:[[_show pages] currentPage]];
    int at = [self afterPicked];

    [self change:@[ @"blank", @(at), @(s.width), @(s.height) ] show:at count:-1];
}
- (void)insertFile:(id)sender
{
    NSArray *a = PVRunPanel(@{ @"purpose": @"open", @"files": @YES, @"multiple": @YES, @"title": NSLocalizedString(@"Insert from File", @""), @"prompt": NSLocalizedString(@"Insert", @""),
                               @"near": @YES, @"directory": [path stringByDeletingLastPathComponent] ?: @"",
        @"types": [pictureTypes() arrayByAddingObjectsFromArray:@[ @"pdf", @"docx", @"rtf", @"html", @"txt", @"md", @"epub", @"xps", @"svg" ]] });

    if ([a count])
        [self insertFiles:a at:[self afterPicked]];
}
- (void)deletePages:(id)sender
{
    NSString *s = [self pickedPages];

    if ((int)[[s componentsSeparatedByString:@","] count] >= [[_show doc] pages])
        NSBeep();                       // ein Dokument ohne Seiten gibt es nicht
    else
        [[_show pages] edit:@[ @"remove", s ] page:-1];
}
- (void)extractPages:(id)sender
{
    NSString *base = [[path lastPathComponent] stringByDeletingPathExtension] ?: [window title], *pages = [self pickedPages];
    NSArray *a = PVRunPanel(@{ @"purpose": @"save", @"types": @[ @"pdf" ], @"exact": @YES, @"createDirs": @YES, @"directory": [path stringByDeletingLastPathComponent] ?: @"",
        @"name": [NSString stringWithFormat:@"%@ %d.pdf", base, [pages intValue] + 1] });

    if (![a count])
        return;
    [[_show doc] ask:@[ @"extract", pages, a[0] ] done:^(NSArray *lines, NSString *answer) {
        if ([answer isEqualToString:@"ok"])
            [owner openFiles:a];
        else
            [self fail:NSLocalizedString(@"The file could not be written.", @"") text:nil];
    }];
}

// ---- 3D ----

- (void)model:(int)side clear:(BOOL)clear then:(void (^)(pv_image p))then
{
    NSSize s = [[_show model] bounds].size;
    int w = s.width >= s.height ? side : (int)(side * s.width / s.height), h = s.width >= s.height ? (int)(side * s.height / s.width) : side;
    CGImageRef i = [[_show model] copyPictureWidth:w height:h];
    NSData *d = i ? [(NSData *)CGDataProviderCopyData(CGImageGetDataProvider(i)) autorelease] : nil;
    pv_image p = { [d length] >= (NSUInteger)w * (NSUInteger)h * 4 ? malloc((size_t)w * (size_t)h * 4) : NULL, w, h };

    CGImageRelease(i);
    if (p.px == NULL) {
        NSBeep();
        return;
    }
    memcpy(p.px, [d bytes], (size_t)w * (size_t)h * 4);
    then(p);
}
- (void)viewed:(NSMenuItem *)i
{
    static const CGFloat v[][2] = { { 0, 0 }, { 180, 0 }, { -90, 0 }, { 90, 0 }, { 0, 90 }, { 0, -90 } };

    if ([i tag] < 6)
        [[_show model] setYaw:v[[i tag]][0] pitch:v[[i tag]][1]];
    else
        [[_show model] zoomToFit:nil];
}
- (void)modelViews:(id)sender
{
    NSMenu *m = [[[NSMenu alloc] initWithTitle:@""] autorelease];
    NSArray *n = @[ NSLocalizedString(@"Front", @""), NSLocalizedString(@"Back", @""), NSLocalizedString(@"Left", @""), NSLocalizedString(@"Right", @""), NSLocalizedString(@"Top", @""), NSLocalizedString(@"Bottom", @"") ];

    for (NSUInteger i = 0; i < 7; i++) {
        if (i == 6)
            [m addItem:[NSMenuItem separatorItem]];
        NSMenuItem *it = [m addItemWithTitle:i < 6 ? n[i] : NSLocalizedString(@"Default View", @"") action:@selector(viewed:) keyEquivalent:@""];

        [it setTarget:self];
        [it setTag:(NSInteger)i];
    }
    [NSMenu popUpContextMenu:m withEvent:[NSApp currentEvent] forView:(NSView *)_frame];
}
static const unsigned paints[] = { 0, 0xf2f2f4, 0x3a3a3f, 0xe5383b, 0xff8c1a, 0xffc933, 0x35b558, 0x1fa3a8, 0x2f7de1, 0x7c5cff, 0xe667af, 0x9a6b43 };
- (void)painted:(NSMenuItem *)i { [[_show model] setPaint:[i tag] ? PDFixed(paints[[i tag]]) : nil]; }
- (void)modelColors:(id)sender
{
    NSMenu *m = [[[NSMenu alloc] initWithTitle:@""] autorelease];
    NSArray *n = @[ NSLocalizedString(@"Default", @""), NSLocalizedString(@"White", @""), NSLocalizedString(@"Black", @""), NSLocalizedString(@"Red", @""), NSLocalizedString(@"Orange", @""), NSLocalizedString(@"Yellow", @""),
        NSLocalizedString(@"Green", @""), NSLocalizedString(@"Teal", @""), NSLocalizedString(@"Blue", @""), NSLocalizedString(@"Purple", @""), NSLocalizedString(@"Pink", @""), NSLocalizedString(@"Brown", @"") ];

    for (NSUInteger i = 0; i < [n count]; i++) {
        NSMenuItem *it = [m addItemWithTitle:n[i] action:@selector(painted:) keyEquivalent:@""];

        [it setTarget:self];
        [it setTag:(NSInteger)i];
        if (i) {
            NSImage *dot = [[[NSImage alloc] initWithSize:NSMakeSize(14, 14)] autorelease];

            [dot lockFocus];
            PDFillRounded(NSMakeRect(0, 0, 14, 14), 7, PDAlpha(PDColor(0x000000, 0xffffff), .3));
            PDFillRounded(NSMakeRect(.75, .75, 12.5, 12.5), 6.25, PDFixed(paints[i]));
            [dot unlockFocus];
            [it setImage:dot];
        }
    }
    [NSMenu popUpContextMenu:m withEvent:[NSApp currentEvent] forView:(NSView *)_frame];
}
- (void)toggleWire:(id)sender
{
    _wire = !_wire;
    [[_show model] setWire:_wire];
    [self redraw];
}

// ---- sichern ----

- (void)wrote:(NSString *)file error:(NSString *)error done:(void (^)(BOOL))done
{
    _busy = NO;
    if (error) {
        [self fail:NSLocalizedString(@"The file could not be written.", @"") text:nil];
        done(NO);
        return;
    }
    if (file && ![file isEqualToString:path]) {
        [path release];
        path = [file copy];
        [window setTitle:[path lastPathComponent]];
        if ([_show picture] && ![_folder containsObject:path]) {
            [self readFolder];
            [_side setPaths:_folder];
        }
        [self layout];
    }
    [self refreshState];
    done(YES);
}
- (void)write:(NSString *)file own:(BOOL)own done:(void (^)(BOOL))done
{
    done = [[done copy] autorelease];
    file = [file stringByResolvingSymlinksInPath];              // eine Verknüpfung bleibt eine, geschrieben wird ihr Ziel
    [[self pages] endEditing];
    [self settle:^{
        _busy = YES;
        if ([_show doc]) {
            [[_show doc] ask:@[ [[_show doc] isPDF] ? @"save" : @"convert", file ] done:^(NSArray *lines, NSString *answer) {
                [self wrote:own ? file : nil error:[answer isEqualToString:@"ok"] ? nil : answer ?: @"" done:done];
            }];
            return;
        }
        [_picture load:^(BOOL ok) {
            if (!ok) {
                [self wrote:nil error:@"" done:done];
                return;
            }
            [_picture saveTo:file type:[PVPicture typeOf:file] ?: @"png" quality:92 exact:YES own:own done:^(NSString *error) { [self wrote:own ? file : nil error:error done:done]; }];
        }];
    }];
}
- (NSString *)ask:(NSString *)ending any:(BOOL)any      // wohin? any: der Name darf auch auf ein anderes Bildformat enden
{
    NSString *base = [([path lastPathComponent] ?: [window title]) stringByDeletingPathExtension];
    NSArray *types = [ending isEqualToString:@"jpg"] ? @[ ending, @"jpeg" ] : [ending isEqualToString:@"tiff"] ? @[ ending, @"tif" ] : @[ ending ];
    NSArray *a = PVRunPanel(@{ @"purpose": @"save", @"types": any ? [@[ ending ] arrayByAddingObjectsFromArray:[PVPicture endings]] : types, @"exact": @YES, @"createDirs": @YES,
        @"directory": [path stringByDeletingLastPathComponent] ?: @"", @"name": [base stringByAppendingPathExtension:ending] });

    return [a count] ? a[0] : nil;
}
- (void)save:(void (^)(BOOL))done
{
    BOOL direct = path && ([[_show doc] isPDF] || ([_show picture] && [PVPicture typeOf:path] && ![[path pathExtension] isEqualToString:@"pdf"]));
    NSString *to = direct ? path : [self ask:[_show doc] ? @"pdf" : seeThrough([_picture image]) ? @"png" : @"jpg" any:[_show picture] != nil];

    if (to)
        [self write:to own:YES done:done];
    else
        done(NO);
}
- (void)saveDocument:(id)sender { [self save:^(BOOL ok) {}]; }
- (void)saveAs:(id)sender
{
    NSString *e = [[path pathExtension] lowercaseString], *to;

    if ([_show doc])
        e = @"pdf";
    else if (![PVPicture typeOf:path ?: @""])
        e = seeThrough([_picture image]) ? @"png" : @"jpg";
    if ((to = [self ask:e any:[_show picture] != nil]))
        [self write:to own:[_show picture] || [[_show doc] isPDF] done:^(BOOL ok) {}];
}

// ---- ausgeben ----

static NSString *numbered(NSString *file, int page) { return [NSString stringWithFormat:@"%@-%d.%@", [file stringByDeletingPathExtension], page + 1, [file pathExtension]]; }
- (void)exportPages:(NSArray *)pages at:(int)i dpi:(int)dpi type:(NSString *)type quality:(int)quality to:(NSString *)file done:(void (^)(BOOL))done
{
    if (i >= (int)[pages count]) {
        done(YES);
        return;
    }
    int page = [pages[i] intValue];
    NSSize s = [[_show doc] sizeOfPage:page];
    int w = MAX(1, (int)lrint(s.width * dpi / 72)), h = MAX(1, (int)lrint(s.height * dpi / 72));
    NSString *to = [pages count] < 2 ? file : numbered(file, page);

    [[_show doc] drawPage:page width:w height:h clear:NO done:^(uint8_t *px) {
        if (px == NULL) {
            done(NO);
            return;
        }
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
            NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
            BOOL ok = PVWritePixels((pv_image){ px, w, h }, type, quality, dpi, to, NULL) == nil;

            free(px);
            dispatch_async(dispatch_get_main_queue(), ^{ ok ? [self exportPages:pages at:i + 1 dpi:dpi type:type quality:quality to:file done:done] : done(NO); });
            [pool release];
        });
    }];
}
- (void)exportAs:(id)sender
{
    CLDoc *doc = [_show doc];
    CLPagesView *v = [_show pages];
    BOOL model = [_show model] != nil;
    NSArray *types = doc ? @[ @"pdf", @"png", @"jpeg", @"tiff" ] : model ? @[ @"png", @"jpeg" ] : @[ @"png", @"jpeg", @"tiff", @"jp2", @"bmp", @"pdf" ];
    NSDictionary *names = @{ @"pdf": @"PDF", @"png": @"PNG", @"jpeg": @"JPEG", @"tiff": @"TIFF", @"jp2": @"JPEG 2000", @"bmp": @"BMP" }, *ends = @{ @"jpeg": @"jpg" };
    NSMutableArray *labels = [NSMutableArray array];
    __block int type = 0, quality = 90, dpi = 200, all = 0, side = 1;
    __block CLField *key = nil;
    __block void (^build)(void) = nil;
    int pages = [doc pages];
    NSArray *few = doc ? [[self pickedPages] componentsSeparatedByString:@","] : nil;

    [v endEditing];
    for (NSString *t in types)
        [labels addObject:names[t]];
    PVPanel *panel = [self panel:NSLocalizedString(@"Export", @"") message:nil right:NO size:NSMakeSize(400, 140) buttons:@[ NSLocalizedString(@"Cancel", @""), NSLocalizedString(@"Export…", @"") ] done:^BOOL(NSInteger i) {
        NSString *t = types[type], *lock = [[[key text] copy] autorelease], *to;

        if (i == 0)
            return YES;
        if ((to = [self ask:ends[t] ?: t any:NO]) == nil)
            return NO;
        void (^over)(BOOL) = ^(BOOL ok) {
            _busy = NO;
            if (!ok)
                [self fail:NSLocalizedString(@"The file could not be written.", @"") text:nil];
            [self redraw];
        };
        _busy = YES;
        if (doc && [t isEqualToString:@"pdf"])
            [doc ask:[doc isPDF] ? @[ @"save", to, [lock length] ? @"lock" : @"keep", lock ?: @"" ] : @[ @"convert", to ] done:^(NSArray *lines, NSString *answer) {
                [self refreshState];
                over([answer isEqualToString:@"ok"]);
            }];
        else if (doc) {
            NSMutableArray *which = [NSMutableArray array];

            for (int n = 0; all && n < pages; n++)
                [which addObject:@(n)];
            void (^go)(void) = [[^{ [self exportPages:all ? which : few at:0 dpi:dpi type:t quality:quality to:to done:over]; } copy] autorelease];
            NSArray *these = all ? which : few;
            int there = 0;

            for (NSNumber *n in [these count] > 1 ? these : @[])
                there += [[NSFileManager defaultManager] fileExistsAtPath:numbered(to, [n intValue])];
            if (there == 0)
                go();
            else {
                _busy = NO;
                dispatch_async(dispatch_get_main_queue(), ^{    // erst, wenn die Karte zum Ausgeben weg ist
                    [self panel:NSLocalizedString(@"Some of these files already exist. Replace them?", @"") message:nil right:NO size:NSMakeSize(360, 0)
                          buttons:@[ NSLocalizedString(@"Cancel", @""), NSLocalizedString(@"Replace", @"") ] done:^BOOL(NSInteger b) {
                              if (b == 1)
                                  _busy = YES, go();
                              return YES;
                          }];
                });
            }
        } else if (model) {
            [self model:1024 << side clear:YES then:^(pv_image p) {
                dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
                    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
                    BOOL ok = PVWritePixels(p, t, quality, 72, to, NULL) == nil;

                    free(p.px);
                    dispatch_async(dispatch_get_main_queue(), ^{ over(ok); });
                    [pool release];
                });
            }];
        } else {
            _busy = NO;
            [self onPicture:^{
                _busy = YES;
                [_picture saveTo:to type:t quality:quality exact:NO own:NO done:^(NSString *error) { over(error == nil); }];
            }];
        }
        return YES;
    }];
    __block PVPanel *me = panel;
    build = [[^{
        NSString *t = types[type];
        CGFloat y = 48;

        for (NSView *s in [[[me.body subviews] copy] autorelease])
            if ([s frame].origin.y > 40)
                [s removeFromSuperview];
        key = nil;
        ((PVFlipped *)me.body).draw = nil;
        if ([t isEqualToString:@"jpeg"] || [t isEqualToString:@"jp2"]) {
            __block PVSlider *q = nil;

            q = [PVSlider sliderIn:me.body at:NSMakeRect(0, y, 400, 36) label:NSLocalizedString(@"Quality", @"") from:.1 to:1 rest:.1 value:quality / 100. changed:^(BOOL done) { quality = (int)lrint(q.value * 100); }];
            q.shown = ^NSString *(CGFloat x) { return [NSString stringWithFormat:@"%d %%", (int)lrint(x * 100)]; };
            y += 46;
        }
        if (doc && ![t isEqualToString:@"pdf"]) {
            __block PVSlider *d = nil;

            d = [PVSlider sliderIn:me.body at:NSMakeRect(0, y, 400, 36) label:NSLocalizedString(@"Resolution", @"") from:72 to:600 rest:72 value:dpi changed:^(BOOL done) { dpi = (int)lrint(d.value / 4) * 4; }];
            d.shown = ^NSString *(CGFloat x) {
                NSSize s = [doc sizeOfPage:[v currentPage]];
                int n = (int)lrint(x / 4) * 4;

                return [NSString stringWithFormat:NSLocalizedString(@"%d dpi, %d × %d pixels", @""), n, (int)lrint(s.width * n / 72), (int)lrint(s.height * n / 72)];
            };
            y += 46;
            if (pages > 1) {
                __block PVChoice *c = nil;

                c = [PVChoice choiceIn:me.body at:NSMakeRect(0, y, 400, 28) labels:@[ [few count] > 1 ? NSLocalizedString(@"Selected Pages", @"") : NSLocalizedString(@"This Page", @""), NSLocalizedString(@"All Pages", @"") ]
                              selected:all changed:^{ all = (int)c.selected; }];
            }
        } else if (doc && [doc isPDF]) {
            key = [[[CLField alloc] initWithFrame:NSMakeRect(0, y + 18, 400, 30) secure:YES] autorelease];
            ((PVFlipped *)me.body).draw = ^(NSRect r) { PVTextAt(NSLocalizedString(@"Password to open it (optional)", @""), NSMakePoint(2, 48), 12, PDInk(), NO); };
            key.submit = ^{ [me finish:1]; };
            key.cancel = ^{ [me finish:0]; };
            [me.body addSubview:key];
        } else if (model) {
            __block PVChoice *c = nil;

            c = [PVChoice choiceIn:me.body at:NSMakeRect(0, y, 400, 28) labels:@[ @"1024", @"2048", @"4096" ] selected:side changed:^{ side = (int)c.selected; }];
        }
        CGFloat low = 30;
        for (NSView *s in [me.body subviews])
            low = MAX(low, NSMaxY([s frame]));
        [me fit:low];
    } copy] autorelease];
    __block PVChoice *kinds = nil;
    kinds = [PVChoice choiceIn:panel.body at:NSMakeRect(0, 0, 400, 30) labels:labels selected:0 changed:^{
        type = (int)kinds.selected;
        build();
    }];
    [[build retain] autorelease];
    objc_setAssociatedObject(panel, "build", build, OBJC_ASSOCIATION_RETAIN);
    build();
}

- (void)closeWindow:(id)sender { [window performClose:sender]; }
@end

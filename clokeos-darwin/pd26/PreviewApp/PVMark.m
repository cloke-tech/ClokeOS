// PVMark.m - ClokeOS: siehe PVMark.h
#import "PVMark.h"
#import "CLCover.h"
#import "CLSymbols.h"

static const unsigned colors[8] = { 0xff3b30, 0xff9500, 0xffd60a, 0x34c759, 0x0a84ff, 0x7c5cff, 0x1c1c1e, 0xffffff };
static const CGFloat widths[3] = { 1.2, 2.5, 5.5 };

@interface PVTool : PDToolButton {
@public
    CLTool tool;
    NSString *name;                     // im Menü der zusammengefassten Knöpfe
}
@end
@implementation PVTool
- (void)dealloc
{
    [name release];
    [super dealloc];
}
@end

@implementation PVMark
@synthesize delegate, pages, unit, picture, canUndo, canRedo;

- (PVTool *)tool:(CLTool)t glyph:(NSString *)g name:(NSString *)n
{
    PVTool *b = [[[PVTool alloc] init] autorelease];

    b->glyph = [g copy];
    b->name = [n copy];
    b->tool = t;
    b->enabled = YES;
    return b;
}
- (instancetype)initWithFrame:(NSRect)r
{
    if ((self = [super initWithFrame:r]) == nil)
        return nil;
    unit = 1;
    _single = [@[ [self tool:CLToolSelect glyph:@"mouse-pointer-2" name:NSLocalizedString(@"Select", @"")], [self tool:CLToolInk glyph:@"pencil" name:NSLocalizedString(@"Draw", @"")] ] mutableCopy];
    _marks = [@[ [self tool:CLToolHighlight glyph:@"highlighter" name:NSLocalizedString(@"Highlight", @"")], [self tool:CLToolUnderline glyph:@"underline" name:NSLocalizedString(@"Underline", @"")],
        [self tool:CLToolStrikeout glyph:@"strikethrough" name:NSLocalizedString(@"Strikethrough", @"")] ] mutableCopy];
    _shapes = [@[ [self tool:CLToolRect glyph:@"square" name:NSLocalizedString(@"Rectangle", @"")], [self tool:CLToolOval glyph:@"circle" name:NSLocalizedString(@"Oval", @"")],
        [self tool:CLToolLine glyph:@"line" name:NSLocalizedString(@"Line", @"")], [self tool:CLToolArrow glyph:@"arrow-line" name:NSLocalizedString(@"Arrow", @"")] ] mutableCopy];
    _texts = [@[ [self tool:CLToolText glyph:@"type" name:NSLocalizedString(@"Text", @"")], [self tool:CLToolNote glyph:@"sticky-note" name:NSLocalizedString(@"Note", @"")] ] mutableCopy];
    _more = [@[ [self tool:CLToolPlace glyph:@"signature" name:NSLocalizedString(@"Signature", @"")], [self tool:CLToolPlace glyph:@"image" name:NSLocalizedString(@"Picture", @"")],
        [self tool:CLToolWords glyph:@"text-cursor" name:NSLocalizedString(@"Edit Text", @"")], [self tool:CLToolRedact glyph:@"redact" name:NSLocalizedString(@"Redact", @"")] ] mutableCopy];
    _steps = [@[ [PDToolButton buttonWithGlyph:@"undo-2" label:nil target:nil action:@selector(undo:)], [PDToolButton buttonWithGlyph:@"redo-2" label:nil target:nil action:@selector(redo:)] ] mutableCopy];
    // schmales Fenster: Anstreichen und Formen werden je ein Knopf mit Menü
    _folded = [@[ [self tool:CLToolHighlight glyph:@"highlighter" name:nil], [self tool:CLToolRect glyph:@"square" name:nil], [self tool:CLToolText glyph:@"ellipsis" name:nil] ] mutableCopy];
    return self;
}
- (void)dealloc
{
    for (NSArray *a in @[ _single, _marks, _shapes, _texts, _more, _steps, _folded ])
        [a release];
    [super dealloc];
}
CL_COVERED
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)e { return YES; }
- (void)prepare
{
    pages.lineWidth = widths[1] * unit;
    pages.fontSize = (picture ? 18 : 14) * unit;
}
static CGFloat widthOf(NSArray *a)
{
    CGFloat w = 0;

    for (PDToolButton *b in a)
        w += b->hidden ? 0 : [b width];
    return w ? w + 8 : 0;
}
- (CGFloat)group:(NSArray *)a at:(CGFloat)x
{
    CGFloat w = widthOf(a);

    if (!w)
        return x;
    PDLayoutButtons(a, x + w, NSHeight([self bounds]) - 1, NO);
    return x + w + 8;
}
- (BOOL)textual { return pages.tool == CLToolText || (pages.chosen && [pages.chosen->kind isEqualToString:@"text"]); }
- (CGFloat)size { return (pages.chosen && [pages.chosen->kind isEqualToString:@"text"] && pages.chosen->width > 0 ? pages.chosen->width : pages.fontSize) / unit; }
static void hue(NSColor *c, int v[3])
{
    CGFloat r = 0, g = 0, b = 0, a;

    [[c colorUsingColorSpaceName:NSCalibratedRGBColorSpace] getRed:&r green:&g blue:&b alpha:&a];
    v[0] = (int)lrint(r * 255), v[1] = (int)lrint(g * 255), v[2] = (int)lrint(b * 255);
}
- (void)drawRect:(NSRect)dirty
{
    NSRect b = [self bounds];
    CLTool t = pages.tool;
    CGFloat x = 10, mid = floor((NSHeight(b) - 1) / 2);
    int now[3];

    [PDContent() setFill];
    NSRectFill(b);
    [PDLine() setFill];
    NSRectFillUsingOperation(NSMakeRect(0, NSMaxY(b) - 1, NSWidth(b), 1), NSCompositeSourceOver);
    for (NSArray *a in @[ _single, _marks, _shapes, _texts, _more ])
        for (PVTool *p in a)
            p->on = p->tool == t && t != CLToolPlace;
    for (PVTool *p in _marks)
        p->hidden = picture;
    ((PVTool *)_texts[1])->hidden = ((PVTool *)_more[2])->hidden = picture;
    ((PDToolButton *)_steps[0])->enabled = canUndo;
    ((PDToolButton *)_steps[1])->enabled = canRedo;
    PVTool *m = _folded[0], *s = _folded[1], *r = _folded[2];
    CGFloat rest = 20 + widthOf(_single) + widthOf(_steps) + 6 * 8, words = widthOf(_texts) + widthOf(_more);
    _tight = rest + widthOf(_marks) + widthOf(_shapes) + words + 8 * 22 + 90 <= NSWidth(b) ? 0 : rest + 2 * [s width] + 8 + words + 28 + 90 <= NSWidth(b) ? 1 : 2;
    r->hidden = _tight < 2;
    r->on = (t >= CLToolText && t <= CLToolNote) || t > CLToolPlace;
    m->hidden = picture;
    m->on = t >= CLToolHighlight && t <= CLToolStrikeout;
    s->on = t >= CLToolRect && t <= CLToolArrow;
    for (PVTool *p in _marks)
        if (p->on)
            [m->glyph autorelease], m->glyph = [p->glyph copy], m->tool = p->tool;
    for (PVTool *p in _shapes)
        if (p->on)
            [s->glyph autorelease], s->glyph = [p->glyph copy], s->tool = p->tool;
    x = [self group:_single at:x];
    if (_tight)
        x = [self group:_folded at:x];
    else {
        x = [self group:_marks at:x];
        x = [self group:_shapes at:x];
    }
    if (_tight < 2) {
        x = [self group:_texts at:x];
        x = [self group:_more at:x];
    }
    [self group:_steps at:NSWidth(b) - 10 - widthOf(_steps)];

    hue([pages color], now);
    memset(_dots, 0, sizeof _dots);
    memset(_widths, 0, sizeof _widths);
    _less = _larger = _dot = NSZeroRect;
    CGFloat end = NSWidth(b) - 18 - widthOf(_steps);
    x += 4;
    if (t == CLToolRedact || t == CLToolWords || x > end - 24)
        return;                         // beides hat keine Farbe
    if (_tight) {
        _dot = NSMakeRect(x, mid - 9, 18, 18);
        PDFillRounded(NSInsetRect(_dot, -1, -1), 10, PDAlpha(PDColor(0x000000, 0xffffff), .25));
        PDFillRounded(_dot, 9, [pages color]);
        x += 28;
    } else
        for (int i = 0; i < 8; i++) {
            unsigned v = colors[i];
            BOOL on = abs((int)(v >> 16) - now[0]) + abs((int)(v >> 8 & 255) - now[1]) + abs((int)(v & 255) - now[2]) < 12;

            _dots[i] = NSMakeRect(x, mid - 8, 16, 16);
            if (on)
                PDFillRounded(NSInsetRect(_dots[i], -3, -3), 11, PDAlpha(CLAccent(), .9)), PDFillRounded(NSInsetRect(_dots[i], -1.5, -1.5), 9.5, PDContent());
            PDFillRounded(NSInsetRect(_dots[i], -.5, -.5), 8.5, PDAlpha(PDColor(0x000000, 0xffffff), .22));
            PDFillRounded(_dots[i], 8, PDFixed(v));
            x += 22;
        }
    x += 6;
    if ([self textual] && x < end - 76) {
        NSString *n = [NSString stringWithFormat:@"%d", (int)lrint([self size])];
        NSDictionary *look = PDText(PDFont(@"Inter-Medium", 12.5), PDInk());

        _less = NSMakeRect(x, mid - 12, 24, 24);
        _larger = NSMakeRect(x + 50, mid - 12, 24, 24);
        PDDrawGlyph(@"minus", NSInsetRect(_less, 5, 5), PDInk());
        PDDrawGlyph(@"plus", NSInsetRect(_larger, 5, 5), PDInk());
        [n drawAtPoint:NSMakePoint(x + 37 - [n sizeWithAttributes:look].width / 2, mid - 8) withAttributes:look];
    } else if (t < CLToolHighlight || t > CLToolStrikeout) {
        CGFloat have = (pages.chosen && pages.chosen->width > 0 ? pages.chosen->width : pages.lineWidth) / unit;

        for (int i = 0; i < 3 && x < end - 24; i++, x += 28) {
            BOOL on = have < (widths[0] + widths[1]) / 2 ? i == 0 : have > (widths[1] + widths[2]) / 2 ? i == 2 : i == 1;

            _widths[i] = NSMakeRect(x, mid - 12, 26, 24);
            if (on)
                PDFillRounded(_widths[i], 7, PDAlpha(CLAccent(), PDDark() ? .26 : .16));
            PDFillRounded(NSMakeRect(x + 5, mid - widths[i] / 2, 16, widths[i]), widths[i] / 2, on ? CLAccent() : PDInk());
        }
    }
}

- (void)use:(CLTool)t                   // noch einmal auf dasselbe Werkzeug: zurück zum Auswählen
{
    pages.tool = pages.tool == t ? CLToolSelect : t;
    [[self window] makeFirstResponder:pages];
    [self setNeedsDisplay:YES];
}
- (void)choose:(NSMenuItem *)i
{
    if ([i tag] == -2)
        [delegate markPicture:self];
    else if ([i tag] == -1)
        [delegate mark:self signature:[NSApp currentEvent]];
    else
        [self use:(CLTool)[i tag]];
}
- (void)colored:(NSMenuItem *)i
{
    [pages setColor:PDFixed(colors[[i tag]])];
    [self setNeedsDisplay:YES];
}
- (void)menu:(NSArray *)tools event:(NSEvent *)e
{
    NSMenu *m = [[[NSMenu alloc] initWithTitle:@""] autorelease];

    for (PVTool *t in tools) {
        NSMenuItem *i = [m addItemWithTitle:t->name action:@selector(choose:) keyEquivalent:@""];

        if (t->hidden) {
            [m removeItem:i];
            continue;
        }
        [i setTarget:self];
        [i setTag:t == _more[0] ? -1 : t == _more[1] ? -2 : t->tool];
        [i setState:t->on];
        [i setImage:CLSymbolImage(t->glyph, 16, PDInk(), CLSymbolLine)];
    }
    [NSMenu popUpContextMenu:m withEvent:e forView:self];
}
- (void)resize:(int)step
{
    CGFloat s = [self size], n = s < 12 ? 1 : s < 28 ? 2 : s < 60 ? 4 : 8, to = MAX(5, MIN(200, floor(s / n + .01) * n + step * n));

    if (pages.chosen && [pages.chosen->kind isEqualToString:@"text"])
        [pages change:@"size" to:[NSString stringWithFormat:@"%g", to * unit]];
    pages.fontSize = to * unit;
    [self setNeedsDisplay:YES];
}
- (void)mouseDown:(NSEvent *)e
{
    NSPoint p = [self convertPoint:[e locationInWindow] fromView:nil];

    for (PDToolButton *b in _steps)
        if (NSPointInRect(p, b->frame)) {
            if (b->enabled)
                b == _steps[0] ? [delegate undo:self] : [delegate redo:self];
            return;
        }
    if (_tight) {
        for (PVTool *f in _folded)
            if (!f->hidden && NSPointInRect(p, f->frame)) {
                [self menu:f == _folded[0] ? _marks : f == _folded[1] ? _shapes : [_texts arrayByAddingObjectsFromArray:_more] event:e];
                return;
            }
        if (NSPointInRect(p, NSInsetRect(_dot, -4, -4))) {
            NSMenu *m = [[[NSMenu alloc] initWithTitle:@""] autorelease];
            NSArray *names = @[ NSLocalizedString(@"Red", @""), NSLocalizedString(@"Orange", @""), NSLocalizedString(@"Yellow", @""), NSLocalizedString(@"Green", @""), NSLocalizedString(@"Blue", @""),
                NSLocalizedString(@"Purple", @""), NSLocalizedString(@"Black", @""), NSLocalizedString(@"White", @"") ];

            for (int i = 0; i < 8; i++) {
                NSMenuItem *it = [m addItemWithTitle:names[i] action:@selector(colored:) keyEquivalent:@""];

                [it setTarget:self];
                [it setTag:i];
            }
            [NSMenu popUpContextMenu:m withEvent:e forView:self];
            return;
        }
    }
    for (NSArray *a in _tight > 1 ? @[ _single ] : _tight ? @[ _single, _texts, _more ] : @[ _single, _marks, _shapes, _texts, _more ])
        for (PVTool *t in a)
            if (!t->hidden && NSPointInRect(p, t->frame)) {
                if (t == _more[0])
                    [delegate mark:self signature:e];
                else if (t == _more[1])
                    [delegate markPicture:self];
                else
                    [self use:t->tool];
                return;
            }
    for (int i = 0; i < 8; i++)
        if (NSWidth(_dots[i]) > 0 && NSPointInRect(p, NSInsetRect(_dots[i], -3, -5))) {
            [pages setColor:PDFixed(colors[i])];
            [self setNeedsDisplay:YES];
            return;
        }
    for (int i = 0; i < 3; i++)
        if (NSPointInRect(p, _widths[i])) {
            if (pages.chosen && pages.chosen->width > 0)
                [pages change:@"width" to:[NSString stringWithFormat:@"%g", widths[i] * unit]];
            pages.lineWidth = widths[i] * unit;
            [self setNeedsDisplay:YES];
            return;
        }
    if (NSPointInRect(p, _less) || NSPointInRect(p, _larger))
        [self resize:NSPointInRect(p, _less) ? -1 : 1];
}
@end

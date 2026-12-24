# ClokeOS: NSBox wie unter macOS 27 (Test boxt): Kasten als schwach getönte Fläche mit Eckenradius 12, Titel darüber; Trennlinie ohne Titel (Logic Pros
# Sampler-Fenster zeigte einen Rest "Title"); eigene Farben mit Eckenradius und Rand
/^    \[attributes setObject: \[NSColor windowBackgroundColor\]$/,/^                   forKey: NSBackgroundColorAttributeName\];$/d
/^- \(NSRect\) titleRect \{$/,/^\}$/c\
- (NSRect) titleRect {\
    NSRect b = [self bounds];\
    if (_titlePosition == NSNoTitle)\
        return NSZeroRect;\
    NSSize s = [[self _attributedTitle] size];\
    /* Apples Systemschrift (San Francisco) hat 1,1934 Punkt Zeilenhöhe je Punkt Größe, unsere etwas weniger */\
    if ([[[self titleFont] fontName] hasPrefix: @".AppleSystemUIFont"])\
        s.height = MAX(s.height, [[self titleFont] pointSize] * 1.1934);\
    NSRect r = NSMakeRect(7, 0, s.width + 4, ceil(s.height));\
    if (_titlePosition == NSAboveTop || _titlePosition == NSAtTop)\
        r.origin.y = b.size.height - r.size.height;\
    else if (_titlePosition == NSBelowTop)\
        r.origin.y = b.size.height - r.size.height + 2;\
    else if (_titlePosition == NSAboveBottom)\
        r.origin.y = -2;\
    return r;\
}
/^- \(NSRect\) borderRect \{$/,/^\}$/c\
- (NSRect) borderRect {\
    NSRect r = [self bounds];\
    CGFloat t = [self titleRect].size.height - 2;\
    if (_boxType == NSBoxSeparator || _boxType == NSBoxCustom)\
        return r;\
    if (_titlePosition == NSAboveTop || _titlePosition == NSAtTop)\
        r.size.height -= t;\
    else if (_titlePosition == NSAtBottom || _titlePosition == NSBelowBottom)\
        r.origin.y += t, r.size.height -= t;\
    return r;\
}
/^- \(void\) drawRect: \(NSRect\) rect \{$/,/^\}$/c\
- (void) drawRect: (NSRect) rect {\
    NSRect r = [self borderRect];\
    if ([self isTransparent])\
        return;\
    if (_boxType == NSBoxSeparator) {\
        NSRect b = [self bounds];\
        [[NSColor separatorColor] set];\
        if (b.size.width > b.size.height)\
            NSRectFillUsingOperation(NSIntegralRect(NSMakeRect(b.origin.x, b.origin.y + (b.size.height > 1 ? b.size.height \/ 2 : 0), b.size.width, 1)), NSCompositeSourceOver);\
        else if (b.size.height > b.size.width)\
            NSRectFillUsingOperation(NSIntegralRect(NSMakeRect(b.origin.x + (b.size.width > 1 ? b.size.width \/ 2 : 0), b.origin.y, 1, b.size.height)), NSCompositeSourceOver);\
        return;\
    }\
    if (_boxType == NSBoxCustom) {\
        CGFloat w = _borderType == NSNoBorder ? 0 : [self borderWidth], c = [self cornerRadius];\
        if (w > 0) {\
            NSBezierPath *ring = [NSBezierPath bezierPathWithRoundedRect: r xRadius: c yRadius: c];\
            [ring appendBezierPathWithRoundedRect: NSInsetRect(r, w, w) xRadius: MAX(0, c - w) yRadius: MAX(0, c - w)];\
            [ring setWindingRule: NSEvenOddWindingRule];\
            [[self borderColor] set];\
            [ring fill];\
            r = NSInsetRect(r, w, w);\
            c = MAX(0, c - w);\
        }\
        [[self fillColor] set];\
        [[NSBezierPath bezierPathWithRoundedRect: r xRadius: c yRadius: c] fill];\
    } else if (_borderType != NSNoBorder) {\
        CGFloat c = MIN(12, MIN(r.size.width, r.size.height) \/ 2), grey = [[[NSColor labelColor] colorUsingColorSpaceName: NSDeviceRGBColorSpace] redComponent] > 0.5;\
        [[NSColor colorWithDeviceWhite: grey alpha: 8 \/ 255.0] set];\
        [[NSBezierPath bezierPathWithRoundedRect: r xRadius: c yRadius: c] fill];\
    }\
    if (_titlePosition != NSNoTitle \&\& _boxType != NSBoxCustom)\
        [[self _attributedTitle] drawAtPoint: NSMakePoint([self titleRect].origin.x + 2, [self titleRect].origin.y)];\
}
s/^    _titlePosition = NSAboveTop;$/    _titlePosition = NSAtTop;/
# Im Code erzeugte Kästen waren unsichtbar (_isTransparent = YES), Farben, Rand und Radius ließen sich nur nach dem Laden aus einer Nib setzen
/^- initWithFrame: \(NSRect\) frame \{$/,/^\}$/{
s/^    _isTransparent = YES;$/    _contentViewMargins = NSMakeSize(5, 5);/
s/^    _titleCell = .*$/    _titleCell = [[NSTextFieldCell alloc] initTextCell: @"Title"];\
    [_titleCell setFont: [NSFont systemFontOfSize: 11]];/
s/^    \[self setAutoresizesSubviews: YES\];$/&\
    [self _clkLayoutContent];/
}
/^- \(void\) dealloc \{$/i\
- (NSMutableDictionary *) _clkCustom {\
    if (_customData == nil)\
        _customData = [[NSMutableDictionary alloc] initWithObjectsAndKeys: [NSNumber numberWithDouble: 1], @"NSBorderWidth2", [NSNumber numberWithDouble: 0], @"NSCornerRadius2",\
            [NSColor colorWithCalibratedWhite: 0 alpha: 0.5], @"NSBorderColor2", [NSColor colorWithCalibratedWhite: 0 alpha: 0], @"NSFillColor2", nil];\
    return _customData;\
}\
\
/* Platz des Inhalts: Rand und Abstände, neben dem Titel (eigene Kästen kennen keinen Titel) */\
- (NSRect) _clkContentRect {\
    NSRect r = [self borderRect];\
    if (_boxType == NSBoxSeparator)\
        return NSZeroRect;\
    CGFloat w = _boxType == NSBoxCustom \&\& _borderType != NSNoBorder ? [self borderWidth] : 0;\
    r = NSInsetRect(r, _contentViewMargins.width + w, _contentViewMargins.height + w);\
    if (_boxType != NSBoxCustom \&\& _titlePosition == NSAboveBottom) {\
        CGFloat y = NSMaxY([self titleRect]) - 2;\
        if (r.origin.y < y) r.size.height -= y - r.origin.y, r.origin.y = y;\
    } else if (_boxType != NSBoxCustom \&\& _titlePosition == NSBelowTop)\
        r.size.height = MIN(r.size.height, [self titleRect].origin.y + 2 - r.origin.y);\
    r.size.width = MAX(0, r.size.width);\
    r.size.height = MAX(0, r.size.height);\
    return r;\
}\
\
- (void) _clkLayoutContent {\
    [[self contentView] setFrame: [self _clkContentRect]];\
}\

/^- \(void\) set(BorderType|ContentViewMargins|TitlePosition): /,/^\}$/s/^    \[self setNeedsDisplay: YES\];$/    [self _clkLayoutContent];\
&/
/^- \(void\) setBoxType: /,/^\}$/s/^    \[self setNeedsDisplay: YES\];$/    if (value == NSBoxSeparator)\
        [self _clkLayoutContent];\
&/
/^- \(void\) setContentView: /,/^\}$/{
s/^        \/\/ FIX, adjust size$/        if (_boxType != NSBoxSeparator)\
            [view setFrame: [self _clkContentRect]];\
        [view setAutoresizingMask: NSViewWidthSizable | NSViewHeightSizable];/
s/^        \[\[self subviews\]$/        [[[[self subviews] copy] autorelease]/
}
/^- \(void\) setFrameFromContentFrame: /,/^\}$/c\
- (void) setFrameFromContentFrame: (NSRect) content {\
    NSRect b = [self bounds], c = [self _clkContentRect];\
    if (_boxType == NSBoxSeparator) {\
        [self setFrame: content];\
        return;\
    }\
    content.origin.x -= c.origin.x;\
    content.origin.y -= c.origin.y;\
    content.size.width += b.size.width - c.size.width;\
    content.size.height += b.size.height - c.size.height;\
    [self setFrame: content];\
}
/^- \(void\) sizeToFit \{$/,/^\}$/c\
- (void) sizeToFit {\
    NSView *v = [self contentView];\
    NSArray *kids = [v subviews];\
    if (_boxType == NSBoxSeparator || [kids count] == 0)\
        return;\
    NSRect u = NSZeroRect, f = [self frame];\
    for (NSView *k in kids) u = NSUnionRect(u, [k frame]);\
    for (NSView *k in kids) [k setFrameOrigin: NSMakePoint([k frame].origin.x - u.origin.x, [k frame].origin.y - u.origin.y)];\
    [v setAutoresizesSubviews: NO];\
    [self setFrameFromContentFrame: NSMakeRect(f.origin.x + [v frame].origin.x + u.origin.x, f.origin.y + [v frame].origin.y + u.origin.y, u.size.width, u.size.height)];\
    if (_titlePosition != NSNoTitle \&\& _boxType != NSBoxCustom \&\& [self frame].size.width < [self titleRect].size.width + 14)\
        [self setFrameSize: NSMakeSize([self titleRect].size.width + 14, [self frame].size.height)];\
    [v setAutoresizesSubviews: YES];\
    [self _clkLayoutContent];\
}
/^- \(void\) set(BorderWidth|CornerRadius|BorderColor|FillColor): /,/^\}$/{
s/\[_customData setObject/[[self _clkCustom] setObject/
s/^\}$/    [self setNeedsDisplay: YES];\
}/
}
/^- \((CGFloat|NSColor \*)\) (borderWidth|cornerRadius|borderColor|fillColor);? \{$/,/^\}$/s/\[_customData /[[self _clkCustom] /
s/^#define TEXTGAP 4$//

# ClokeOS: neuere Archive (macOS 27) führen Radius und Randbreite als Zahl statt als NSNumber
s/^            obj = \[keyed decodeObjectForKey: @"NSCornerRadius2"\];$/            obj = [keyed decodeObjectForKey: @"NSCornerRadius2"];\
            if (obj == nil \&\& [keyed containsValueForKey: @"NSCornerRadius2"]) obj = [NSNumber numberWithDouble: [keyed decodeDoubleForKey: @"NSCornerRadius2"]];/
s/^            obj = \[keyed decodeObjectForKey: @"NSBorderWidth2"\];$/            obj = [keyed decodeObjectForKey: @"NSBorderWidth2"];\
            if (obj == nil \&\& [keyed containsValueForKey: @"NSBorderWidth2"]) obj = [NSNumber numberWithDouble: [keyed decodeDoubleForKey: @"NSBorderWidth2"]];/

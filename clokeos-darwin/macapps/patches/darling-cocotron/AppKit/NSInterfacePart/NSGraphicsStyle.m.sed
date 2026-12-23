# ClokeOS: Vorlagenbilder in Knöpfen in der Schriftfarbe (aktiv controlTextColor, sonst disabledControlTextColor), wie bei Apple; vorher
# schwarz (in der dunklen Darstellung unsichtbar). -[NSImage _clkTintedWithColor:] steht in macapps/appkit/modern.m.
/^- \(void\) drawButtonImage: \(NSImage \*\) image$/,/^\}$/s/^    CGFloat fraction = enabled \? 1.0 : 0.5;$/    CGFloat fraction = enabled ? 1.0 : 0.5;\n    if ([image isTemplate] \&\& [image respondsToSelector: @selector(_clkTintedWithColor:)]) {\n        image = [image performSelector: @selector(_clkTintedWithColor:)\n                            withObject: enabled ? [NSColor controlTextColor] : [NSColor disabledControlTextColor]];\n        fraction = 1.0;\n    }/
# ClokeOS: Druckknöpfe und Aufklappmenüs (gleicher Rahmen) in der dunklen Darstellung dunkel wie bei macOS (Füllung Weiß 37 %, Rand
# Weiß 25 %), sonst hell wie bisher. Logic Pros Inspektor zeigte seine helle Schrift auf weißen Aufklappmenüs. Hell/dunkel entscheidet
# +[NSAppearance _clokeIsDark] aus macapps/appkit/appearance.m, wie bei den Systemfarben, damit Rahmen und Schrift immer zusammenpassen.
/^- \(void\) drawPushButtonNormalInRect: \(NSRect\) rect defaulted: \(BOOL\) defaulted \{$/i\
static BOOL clk_style_dark(void) {\
    Class c = NSClassFromString(@"NSAppearance");\
    SEL s = NSSelectorFromString(@"_clokeIsDark");\
    return [c respondsToSelector: s] \&\& ((BOOL (*)(id, SEL)) [c methodForSelector: s])(c, s);\
}\

/^- \(void\) drawPushButtonNormalInRect: \(NSRect\) rect defaulted: \(BOOL\) defaulted \{$/,/^\}$/s/^    \[\[NSColor colorWithCalibratedWhite: 0.78 alpha: 1.0\] set\];$/    BOOL clk_dark = clk_style_dark();\
    [[NSColor colorWithCalibratedWhite: clk_dark ? 1.0 : 0.78 alpha: clk_dark ? 0.25 : 1.0] set];/
/^- \(void\) drawPushButtonNormalInRect: \(NSRect\) rect defaulted: \(BOOL\) defaulted \{$/,/^\}$/s/^    \[\[NSColor whiteColor\] set\];$/    [(clk_dark ? [NSColor colorWithCalibratedWhite: 0.37 alpha: 1.0] : [NSColor whiteColor]) set];/
# ClokeOS: Fortschrittsbalken wie bei macOS (schmale runde Schiene, blauer Balken) statt der Klötzchen von Windows 95
/^- \(void\) drawProgressIndicatorDeterminate: \(NSRect\) rect$/,/^\}$/{
s/^    if \(bezeled\)$/    CGFloat clk_h = MIN(6, rect.size.height);\
    NSRect clk_r = NSMakeRect(rect.origin.x + 1, rect.origin.y + floor((rect.size.height - clk_h) \/ 2), MAX(0, rect.size.width - 2), clk_h);\
    [[[_view window] backgroundColor] setFill];\
    NSRectFill(rect);\
    [[NSColor colorWithCalibratedWhite: clk_style_dark() ? 1.0 : 0.0 alpha: 0.12] setFill];\
    [[NSBezierPath bezierPathWithRoundedRect: clk_r xRadius: clk_h \/ 2 yRadius: clk_h \/ 2] fill];\
    clk_r.size.width = floor(clk_r.size.width * MIN(1, MAX(0, value)));\
    if (clk_r.size.width >= clk_h) {\
        [[NSColor colorWithCalibratedRed: 0.04 green: 0.52 blue: 1.0 alpha: 1.0] setFill];\
        [[NSBezierPath bezierPathWithRoundedRect: clk_r xRadius: clk_h \/ 2 yRadius: clk_h \/ 2] fill];\
    }\
    return;\
&/
}
# ClokeOS: Ankreuz- und Auswahlfelder wie bei macOS (14 pt, abgerundet; an = blau mit weißem Haken/Punkt) statt der 10-px-Bilder von Cocotron
/^- \(NSSize\) sizeOfButtonImage: \(NSImage \*\) image$/i\
static int clk_toggle(NSImage *image) {   /* 0 nein, 1 Kästchen, 2 Kreis; +4 = an */\
    NSString *n = [image name];\
    if ([n isEqualToString: @"NSSwitch"]) return 1;\
    if ([n isEqualToString: @"NSHighlightedSwitch"]) return 5;\
    if ([n isEqualToString: @"NSRadioButton"]) return 2;\
    if ([n isEqualToString: @"NSHighlightedRadioButton"]) return 6;\
    return 0;\
}\
static void clk_draw_toggle(int kind, NSRect r, BOOL enabled, BOOL mixed) {\
    Class c = NSClassFromString(@"NSAppearance");\
    SEL s = NSSelectorFromString(@"_clokeIsDark");\
    BOOL dark = [c respondsToSelector: s] \&\& ((BOOL (*)(id, SEL)) [c methodForSelector: s])(c, s), on = (kind \& 4) || mixed;\
    CGFloat a = enabled ? 1.0 : 0.4;\
    r = NSInsetRect(r, 0.5, 0.5);\
    CGFloat rad = (kind \& 3) == 2 ? r.size.width / 2 : 3.5;\
    NSBezierPath *p = [NSBezierPath bezierPathWithRoundedRect: r xRadius: rad yRadius: rad];\
    if (on) [[NSColor colorWithCalibratedRed: 0.0 green: 0.48 blue: 1.0 alpha: a] setFill];\
    else [[NSColor colorWithCalibratedWhite: 1.0 alpha: dark ? 0.12 * a : a] setFill];\
    [p fill];\
    if (!on) {\
        [[NSColor colorWithCalibratedWhite: dark ? 1.0 : 0.0 alpha: 0.28 * a] setStroke];\
        [p setLineWidth: 1];\
        [p stroke];\
        return;\
    }\
    CGFloat x = r.origin.x, y = r.origin.y, w = r.size.width, h = r.size.height;\
    [[NSColor colorWithCalibratedWhite: 1.0 alpha: a] set];\
    if (mixed) {\
        NSRectFill(NSMakeRect(x + w * 0.25, y + floor(h / 2) - 0.5, w * 0.5, 2));\
    } else if ((kind \& 3) == 2) {\
        [[NSBezierPath bezierPathWithOvalInRect: NSInsetRect(r, w * 0.32, h * 0.32)] fill];\
    } else {\
        NSBezierPath *m = [NSBezierPath bezierPath];\
        [m moveToPoint: NSMakePoint(x + w * 0.26, y + h * 0.48)];\
        [m lineToPoint: NSMakePoint(x + w * 0.44, y + h * 0.27)];\
        [m lineToPoint: NSMakePoint(x + w * 0.75, y + h * 0.74)];\
        [m setLineWidth: 1.8];\
        [m stroke];\
    }\
}\

/^- \(NSSize\) sizeOfButtonImage: \(NSImage \*\) image$/,/^\}$/s/^    return \[image size\];$/    return clk_toggle(image) ? NSMakeSize(14, 14) : [image size];/
/^- \(void\) drawButtonImage: \(NSImage \*\) image$/,/^\}$/s/^\{$/{\
    int clk_kind = clk_toggle(image);\
    if (clk_kind) {\
        clk_draw_toggle(clk_kind, rect, enabled, mixed);\
        return;\
    }/
# ClokeOS: Tabellenkopf flach wie bei macOS (Grund der Tabelle, Trennlinie unten) statt des erhabenen Knopfs
/^- \(void\) drawTableViewHeaderInRect: \(NSRect\) rect$/,/^\}$/{
s/^    NSDrawButton\(rect, rect\);$/    [[NSColor controlBackgroundColor] setFill];\
    NSRectFill(rect);\
    [[NSColor gridColor] setFill];\
    NSRectFill(NSMakeRect(rect.origin.x, [_view isFlipped] ? NSMaxY(rect) - 1 : rect.origin.y, rect.size.width, 1));\
    NSRectFill(NSMakeRect(NSMaxX(rect) - 1, rect.origin.y + 3, 1, MAX(0, rect.size.height - 7)));/
s/^        \[\[NSColor darkGrayColor\] setFill\];$/        [[NSColor colorWithCalibratedWhite: 0.5 alpha: 0.35] setFill];/
}
/^- \(void\) drawTableViewCornerInRect: \(NSRect\) rect \{$/,/^\}$/s/^    NSDrawButton\(rect, rect\);$/    [[NSColor controlBackgroundColor] setFill];\
    NSRectFill(rect);/
# ClokeOS: Standardknopf in der Akzentfarbe (siehe NSButtonCell.m.sed) statt mit schwarzem Rand
/^- \(void\) drawPushButtonNormalInRect: \(NSRect\) rect defaulted: \(BOOL\) defaulted \{$/,/^\}$/{
s/^        \[\[NSColor blackColor\] setFill\];$/        [[NSColor colorWithCalibratedRed: 0.04 green: 0.48 blue: 1.0 alpha: 1.0] setFill];/
s/^        NSRectFill\(rect\);$/        [[NSBezierPath bezierPathWithRoundedRect: rect xRadius: 5 yRadius: 5] fill];\
        return;/
}

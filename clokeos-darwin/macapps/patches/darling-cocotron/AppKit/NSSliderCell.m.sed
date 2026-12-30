# ClokeOS: Lage und Zeichenablauf wie bei Apple (compat-Test sldt): drawWithFrame: -> drawInteriorWithFrame: -> barRectFlipped: ->
# drawBarInside:flipped: -> drawTickMarks -> drawKnob -> knobRectFlipped: -> drawKnob:. Der Knopf läuft von Rand zu Rand, in senkrechten
# Reglern liegt der kleinste Wert unten (auch in gespiegelten Ansichten; NSSlider ist wie bei Apple gespiegelt, NSSlider.m.sed).
# Aussehen: dünner runder Balken, bis zum Knopf in der Akzentfarbe; Knopf als Kapsel.
/^- \(NSRect\) knobRectFlipped: \(BOOL\) flipped \{$/,/^\}$/c\
- (NSSize) _clkKnobSize {\
    if (_type == NSCircularSlider)\
        return [self controlSize] == NSRegularControlSize ? NSMakeSize(24, 24) : NSMakeSize(20, 20);\
    NSSize s = [self controlSize] == NSRegularControlSize ? NSMakeSize(20, 16) : _numberOfTickMarks > 0 ? NSMakeSize(10, 18) : NSMakeSize(18, 14);\
    return [self isVertical] ? NSMakeSize(s.height, s.width) : s;\
}\
\
- (NSRect) barRectFlipped: (BOOL) flipped {\
    CGFloat t = [self controlSize] == NSRegularControlSize ? 6 : 4;\
    NSRect r = _lastRect;\
\
    if (_type == NSCircularSlider)\
        return r;\
    if ([self isVertical]) {\
        r.origin.x += (r.size.width - t) / 2;\
        r.size.width = t;\
    } else {\
        r.origin.y += (r.size.height - t) / 2;\
        r.size.height = t;\
    }\
    return r;\
}\
\
- (NSRect) knobRectFlipped: (BOOL) flipped {\
    double range = _maxValue - _minValue;\
    double percent = range > 0 ? ([self doubleValue] - _minValue) / range : 0;\
    NSSize k = [self _clkKnobSize];\
    NSRect r = NSMakeRect(_lastRect.origin.x + (_lastRect.size.width - k.width) / 2,\
                          _lastRect.origin.y + (_lastRect.size.height - k.height) / 2, k.width, k.height);\
\
    if (_type == NSCircularSlider)\
        return r;\
    percent = MIN(1, MAX(0, percent));\
    if ([self isVertical])\
        r.origin.y = _lastRect.origin.y + (flipped ? 1 - percent : percent) * (_lastRect.size.height - k.height);\
    else\
        r.origin.x = _lastRect.origin.x + percent * (_lastRect.size.width - k.width);\
    return r;\
}
/^- \(void\) drawBarInside: \(NSRect\) frame flipped: \(BOOL\) isFlipped \{$/,/^\}$/c\
- (void) drawBarInside: (NSRect) frame flipped: (BOOL) isFlipped {\
    CGFloat rad = MIN(frame.size.width, frame.size.height) / 2, on = [self isEnabled] ? 1 : 0.4;\
    NSRect knob, filled = frame;\
\
    [[[NSColor controlTextColor] colorWithAlphaComponent: 0.2 * on] setFill];\
    [[NSBezierPath bezierPathWithRoundedRect: frame xRadius: rad yRadius: rad] fill];\
    if (_numberOfTickMarks > 0)\
        return;\
    knob = [self knobRectFlipped: isFlipped];\
    if ([self isVertical]) {\
        if (isFlipped)\
            filled.origin.y = NSMidY(knob);\
        filled.size.height = isFlipped ? NSMaxY(frame) - NSMidY(knob) : NSMidY(knob) - frame.origin.y;\
    } else\
        filled.size.width = NSMidX(knob) - frame.origin.x;\
    [[[NSColor alternateSelectedControlColor] colorWithAlphaComponent: on] setFill];\
    [[NSBezierPath bezierPathWithRoundedRect: filled xRadius: rad yRadius: rad] fill];\
}
/^- \(void\) drawKnob: \(NSRect\) rect \{$/,/^\}$/c\
- (void) drawKnob: (NSRect) rect {\
    NSRect r = NSInsetRect(rect, 0.5, 0.5);\
    CGFloat rad = MIN(r.size.width, r.size.height) / 2;\
    NSBezierPath *p = [NSBezierPath bezierPathWithRoundedRect: r xRadius: rad yRadius: rad];\
\
    [[NSColor colorWithCalibratedWhite: [self isHighlighted] ? 0.85 : [self isEnabled] ? 1 : 0.7 alpha: 1] setFill];\
    [p fill];\
    [[NSColor colorWithCalibratedWhite: 0 alpha: 0.25] setStroke];\
    [p setLineWidth: 1];\
    [p stroke];\
}
/^- \(void\) drawLinearSliderWithFrame: \(NSRect\) frame$/,/^\}$/s/\[self _sliderRect\]/[self barRectFlipped: [controlView isFlipped]]/
/^- \(NSRect\) rectOfTickMarkAtIndex: /,/^\}$/{
s/^            2 \* PIXELINSET;$/            (_isVertical ? [self _clkKnobSize].height : [self _clkKnobSize].width);/
s/PIXELINSET/(_isVertical ? [self _clkKnobSize].height : [self _clkKnobSize].width) \/ 2/
}
/^- \(void\) _setLinearDoubleValueFromPoint: /,/^\}$/{
s/^        length = \(_lastRect\.size\.height - \(2 \* PIXELINSET\)\);$/        length = MAX(1, _lastRect.size.height - [self _clkKnobSize].height);/
s/^        position = point\.y - \(_lastRect\.origin\.y \+ PIXELINSET\);$/        position = point.y - _lastRect.origin.y - [self _clkKnobSize].height \/ 2;\
        if ([[self controlView] isFlipped])\
            position = length - position;/
s/^        length = \(_lastRect\.size\.width - \(2 \* PIXELINSET\)\);$/        length = MAX(1, _lastRect.size.width - [self _clkKnobSize].width);/
s/^        position = point\.x - \(_lastRect\.origin\.x \+ PIXELINSET\);$/        position = point.x - _lastRect.origin.x - [self _clkKnobSize].width \/ 2;/
}
s/^- \(void\) drawWithFrame: \(NSRect\) frame inView: \(NSView \*\) control(View)? \{$/- (void) drawWithFrame: (NSRect) frame inView: (NSView *) controlView {\
    [self setControlView: controlView];\
    _lastRect = frame;\
    if (_type != NSCircularSlider)\
        _isVertical = frame.size.height > frame.size.width ? 1 : 0;\
    [self drawInteriorWithFrame: frame inView: controlView];\
}\
\
- (void) drawInteriorWithFrame: (NSRect) frame inView: (NSView *) control\1 {/
# ClokeOS: die Verfolgung bekommt Punkte der Ansicht (appkit/tracking.m)
s/\[controlView convertPoint: (startPoint|currentPoint) fromView: nil\]/\1/

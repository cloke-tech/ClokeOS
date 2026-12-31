# ClokeOS: Wird das Schlüsselfenster ausgeblendet (orderOut, Panels nach runModal), wird wie bei macOS das Hauptfenster oder sonst das
# nächste sichtbare Fenster, das es kann, zum Schlüsselfenster. Bisher blieb das unsichtbare Panel key und schluckte alle Tasten
# (Logic Pro: nach einem Export gingen Pfeiltasten und Cmd+E ans geschlossene NSOpenPanel).
/^    case NSWindowOut:$/,/^        break;$/{
/^        \[\[self platformWindow\] hideWindow\];$/a\
        if ([self isKeyWindow]) {\
            NSWindow *next = [NSApp mainWindow];\
            if (next == self || ![next isVisible] || ![next canBecomeKeyWindow]) {\
                next = nil;\
                for (NSWindow *w in [NSApp windows])\
                    if (w != self && [w isVisible] && [w canBecomeKeyWindow]) { next = w; break; }\
            }\
            [self resignKeyWindow];\
            /* NSApp-Schlüsselfenster sofort umsetzen: makeKeyWindow setzt nur den X-Fokus, und das FocusIn kommt bei einem\
               ausgeblendeten Fenster nicht zuverlässig */\
            [NSApp _setKeyWindow: next];\
            if (next != nil) {\
                [next makeKeyWindow];\
                [next becomeKeyWindow];\
            }\
        }
}
# ClokeOS: -nextEventMatchingMask:untilDate:inMode:dequeue: wiederholte die Abfrage, solange kein passendes Ereignis kam; nach
# Ablauf von untilDate liefert NSApp nil, das galt als "passt nicht": die Zeitgrenze wirkte nie. Verfolgungsschleifen, die bei
# stillstehender Maus weiterarbeiten (Rand-Scrollen beim Ziehen, Fundus), blieben stehen. Apple gibt dann nil zurück.
s/\} while \(!\(mask & NSEventMaskFromType\(\[event type\]\)\)\);/} while (event != nil \&\& !(mask \& NSEventMaskFromType([event type])));/
# ClokeOS: Fenster sind wie bei Apple deckend, solange niemand setOpaque:NO sagt (Cocotron ließ das Feld auf NO)
s/^    _backgroundColor = \[\[NSColor windowBackgroundColor\] copy\];$/&\
    _isOpaque = YES;/
# ClokeOS: representedURL (Symbol vor dem Titel, macapps/appkit/docicon.m); Cocotron: nicht umgesetzt. Ein Pfad wie bei Apple: beide Eigenschaften
# zeigen dieselbe Datei
/^- \(NSURL \*\) representedURL \{$/,/^\}$/{
s/^    NSUnimplementedMethod\(\);$/    if ([_representedFilename length])\
        return [NSURL fileURLWithPath: _representedFilename];/
}
/^- \(void\) setRepresentedURL: \(NSURL \*\) newURL \{$/,/^\}$/s/^    NSUnimplementedMethod\(\);$/    [self setRepresentedFilename: [newURL isFileURL] ? [newURL path] : @""];/
/^- \(void\) setRepresentedFilename: /,/^\}$/s/^    _representedFilename = value;$/&\
    if ([self isVisible])\
        [self display];/
# ClokeOS: schwache Verweise, die beim Freigeben des Ziels nil werden (appkit/weakrefs.m)
s/(^|\n)(@implementation NSWindow)$/\1void ClkWeakStore(id owner, id *slot, id value);\
\2/
s/(^|\n)( *)_(delegate|dataSource|target|windowController) = ([^;]+);/\1\2ClkWeakStore(self, (id *) \&_\3, \4);/
# ClokeOS: ein Blatt hat keine Titelleiste und nimmt trotzdem Tasten entgegen
/^- \(BOOL\) canBecomeKeyWindow \{$/,/^\}$/s/\(NSTitledWindowMask \| NSResizableWindowMask\)/(NSTitledWindowMask | NSResizableWindowMask | NSDocModalWindowMask)/
# ClokeOS: nach der öffentlichen Benachrichtigung die Fenstersteuerung (NSWindowController.m.sed); beim zweiten Schließen aus dem Dokument heraus
# kommt windowWillClose: nicht noch einmal
# Reihenfolge wie am Mac (compat-Test clo): erst willClose bei noch sichtbarem Fenster, dann ausblenden. Logic Pro speichert dabei, ob ein
# Plug-in-Fenster sichtbar war, und blendete es beim nächsten Öffnen sofort wieder aus.
/^- \(void\) close \{$/,/^\}$/c\
- (void) close {\
    static char closing;\
    if (objc_getAssociatedObject(self, &closing)) return;\
    objc_setAssociatedObject(self, &closing, (id) kCFBooleanTrue, OBJC_ASSOCIATION_ASSIGN);\
    [[self retain] autorelease];\
    [self postNotificationName: NSWindowWillCloseNotification];\
    [self orderOut: nil];\
    [_childWindows makeObjectsPerformSelector: @selector(_parentWindowDidClose:) withObject: self];\
    [_drawers makeObjectsPerformSelector: @selector(parentWindowDidClose:) withObject: self];\
    [self postNotificationName: @"_ClkWindowClosed"];\
    objc_setAssociatedObject(self, &closing, nil, OBJC_ASSOCIATION_ASSIGN);\
    if (_releaseWhenClosed)\
        [self autorelease];\
}
# ClokeOS: neue Größe heißt neuer Bildpuffer (WSWindow, X11Window): auch mit display: NO ganz neu zeichnen, sonst bleibt der Rest durchsichtig
/^- \(void\) setFrame: \(NSRect\) newFrame$/,/^\}$/s/^    if \(display\) \{$/    if (display || didSize) {/
# defaultButtonCell: ohne gesetzten Knopf gilt der erste mit Return als Taste
/^- \(NSButtonCell \*\) defaultButtonCell \{$/{
i\
static NSButtonCell *clk_returnButton(NSView *v) {\
    if ([v isKindOfClass: [NSButton class]] \&\& [[(NSButton *) v keyEquivalent] isEqualToString: @"\\r"])\
        return [(NSButton *) v cell];\
    for (NSView *u in [v subviews]) {\
        NSButtonCell *c = clk_returnButton(u);\
        if (c)\
            return c;\
    }\
    return nil;\
}\

n
s/^    return _defaultButtonCell;$/    return _defaultButtonCell ? _defaultButtonCell : clk_returnButton([self contentView]);/
}
# ClokeOS: Tasten, die niemand nimmt, gehen wie am Mac an den nächsten in der Antwortkette (Fenstersteuerung), nicht als Textbefehl an das Fenster.
# Vorher fragt es das Hauptmenü nach Kurzbefehlen ohne Befehlstaste (Test mhk, siehe NSApplication). Behalten: Tab wechselt das Feld, Return drückt den Vorgabeknopf, Escape schließt Blätter und Paletten.
/^#if 0$/,/^#endif$/!{
/^- \(void\) keyDown: \(NSEvent \*\) event \{$/,/^\}$/{
s/^    if \(\[self performKeyEquivalent: event\] == NO\)$/    if ([self performKeyEquivalent: event])\
        return;\
    if ([[NSApp mainMenu] performKeyEquivalent: event])\
        return;\
    NSString *zeichen = [event charactersIgnoringModifiers];\
    unichar c = [zeichen length] == 1 ? [zeichen characterAtIndex: 0] : 0;\
    if (c == 9 || c == 25) {\
        id vorher = _firstResponder;\
        if (c == 25 || ([event modifierFlags] \& NSShiftKeyMask))\
            [self selectPreviousKeyView: nil];\
        else\
            [self selectNextKeyView: nil];\
        if (_firstResponder != vorher)\
            return;\
    }\
    if (((c == 13 || c == 3) \&\& _defaultButtonCell != nil) ||\
        (c == 27 \&\& ([self isSheet] || [self isKindOfClass: [NSPanel class]] || [NSApp modalWindow] == self))) {/
s/^        \[self interpretKeyEvents: .*$/&\
        return;\
    }\
    [super keyDown: event];/
}
}
# ClokeOS: collectionBehavior merken (eine Arbeitsfläche, kein Vollbild je Fenster)
/^- \(NSWindowCollectionBehavior\) collectionBehavior \{$/,/^\}$/{
/NSUnimplementedMethod/d
s/return 0;/return [objc_getAssociatedObject(self, @selector(collectionBehavior)) unsignedIntegerValue];/
}
/^- \(void\) setCollectionBehavior: /,/^\}$/s/NSUnimplementedMethod\(\);/objc_setAssociatedObject(self, @selector(collectionBehavior), @(behavior), OBJC_ASSOCIATION_RETAIN);/

# ClokeOS: Lage auf dem Schirm wie am Mac gemessen (compat-Tests cfr, cfs): begrenzt wird erst beim Einblenden, nicht beim Anlegen; Fenster mit
# Titelleiste rücken in den sichtbaren Bereich, veränderbare schrumpfen auf ihn (Logic Pros Projektfenster lag sonst unter dem Dock), randlose rücken nur unter die Menüleiste.
s/^    _frame = \[self constrainFrameRect: _frame toScreen: \[NSScreen mainScreen\]\];$/    if ((styleMask \& NSTitledWindowMask) \&\& NSMinY(_frame) < 0)\
        _frame.origin.y += NSMinY([[NSScreen mainScreen] visibleFrame]);/
/^- \(NSRect\) constrainFrameRect: \(NSRect\) rect toScreen: \(NSScreen \*\) screen \{$/,/^\}$/c\
- (NSRect) constrainFrameRect: (NSRect) rect toScreen: (NSScreen *) screen {\
    if (!screen || ([self styleMask] & (1 << 14)))\
        return rect;\
    NSRect vis = [screen visibleFrame];\
    if (!([self styleMask] & NSTitledWindowMask)) {\
        if ([self level] == NSNormalWindowLevel && NSMaxY(rect) > NSMaxY(vis) && NSHeight(rect) <= NSHeight(vis) && NSIntersectsRect(rect, [screen frame]))\
            rect.origin.y = NSMaxY(vis) - NSHeight(rect);\
        return rect;\
    }\
    if ([self styleMask] & NSResizableWindowMask) {\
        rect.size.width = MIN(NSWidth(rect), NSWidth(vis));\
        rect.size.height = MIN(NSHeight(rect), NSHeight(vis));\
    }\
    rect.origin.x = MAX(NSMinX(vis), MIN(NSMinX(rect), NSMaxX(vis) - NSWidth(rect)));\
    rect.origin.y = MIN(MAX(NSMinY(rect), NSMinY(vis)), NSMaxY(vis) - NSHeight(rect));\
    return rect;\
}
/^- \(void\) orderWindow: /,/^\}$/s/^    \[self postNotificationName: NSWindowWillMoveNotification\];$/    if (place != NSWindowOut \&\& !_isVisible \&\& ![self isSheet]) {\
        NSRect want = [self constrainFrameRect: _frame toScreen: [self screen] ? [self screen] : [NSScreen mainScreen]];\
        if (!NSEqualRects(want, _frame))\
            [self setFrame: want display: NO];\
    }\
&/
# Sichtbare Fenster begrenzt der Mac nur, wenn die Oberkante über den sichtbaren Bereich ragt (compat-Test cfv; Logic Pro vergrößert seines auf kleinen Schirmen)
/^          animate: \(BOOL\) animate$/,/^\}$/s/^    BOOL didSize = !NSEqualSizes\(newFrame\.size, _frame\.size\);$/    if (_isVisible \&\& ![self isSheet] \&\& ![self isMiniaturized]) {\
        NSScreen *on = nil;\
        CGFloat most = 0;\
        for (NSScreen *each in [NSScreen screens]) {\
            NSRect part = NSIntersectionRect([each frame], newFrame);\
            if (NSWidth(part) * NSHeight(part) > most)\
                most = NSWidth(part) * NSHeight(part), on = each;\
        }\
        if (on != nil \&\& NSMaxY(newFrame) > NSMaxY([on visibleFrame]))\
            newFrame = [self constrainFrameRect: newFrame toScreen: on];\
    }\
&/

# ClokeOS: Wer wen aufruft, wie am Mac gemessen (compat-Test frk): setFrameOrigin: und setFrame:display: gehen je für sich in die private Methode,
# setFrameTopLeftPoint:, center und cascade… über setFrameOrigin:. Logic Pros Plug-in-Fenster verwirft Ortswechsel in setFrame:display: und blieb unter dem Bild liegen.
s/^- \(void\) setFrame: \(NSRect\) newFrame$/- (void) _clkPutFrame: (NSRect) newFrame/
/^- \(void\) setFrame: \(NSRect\) frame display: \(BOOL\) display \{$/,/^\}$/c\
- (void) setFrame: (NSRect) frame display: (BOOL) display {\
    [self _clkPutFrame: frame display: display animate: NO];\
}\
\
- (void) setFrame: (NSRect) frame display: (BOOL) display animate: (BOOL) animate {\
    if (animate)\
        [self _clkPutFrame: frame display: display animate: YES];\
    else\
        [self setFrame: frame display: display];\
}
/^- \(void\) setFrameOrigin: \(NSPoint\) point \{$/,/^\}$/s/^    \[self setFrame: frame display: NO\];$/    [self _clkPutFrame: frame display: NO animate: NO];/
/^- \(void\) setFrameTopLeftPoint: \(NSPoint\) point \{$/,/^\}$/c\
- (void) setFrameTopLeftPoint: (NSPoint) point {\
    [self setFrameOrigin: NSMakePoint(point.x, point.y - NSHeight([self frame]))];\
}
# Lage und Grenzen wie am Mac gemessen (compat-Test wnp)
/^- \(void\) center \{$/,/^\}$/c\
- (void) center {\
    NSScreen *screen = [self screen] ? [self screen] : [NSScreen screens][0];\
    NSRect vis = [screen visibleFrame], frame = [self frame];\
    CGFloat free = NSHeight(vis) - NSHeight(frame);\
    [self setFrameOrigin: NSMakePoint(floor(NSMidX(vis) - NSWidth(frame) / 2), floor(NSMinY(vis) + (free < 0 ? free : free * .75)))];\
}
/^- \(NSPoint\) cascadeTopLeftFromPoint: \(NSPoint\) topLeftPoint \{$/,/^\}$/c\
- (NSPoint) cascadeTopLeftFromPoint: (NSPoint) topLeftPoint {\
    NSRect frame = [self frame];\
    if (!NSEqualPoints(topLeftPoint, NSZeroPoint)) {\
        NSScreen *screen = [self screen] ? [self screen] : [NSScreen screens][0];\
        NSRect vis = [screen visibleFrame];\
        frame.origin = NSMakePoint(topLeftPoint.x, topLeftPoint.y - NSHeight(frame));\
        if (NSMaxX(frame) > NSMaxX(vis))\
            frame.origin.x = NSMinX(vis) + 14;\
        if (NSMinY(frame) < NSMinY(vis))\
            frame.origin.y = NSMaxY(vis) - 14 - NSHeight(frame);\
        frame = [self constrainFrameRect: frame toScreen: screen];\
        [self setFrameOrigin: frame.origin];\
        frame = [self frame];\
    }\
    return NSMakePoint(NSMinX(frame) + 29, NSMaxY(frame) - 29);\
}
/^- \(NSSize\) contentMinSize \{$/,/^\}$/c\
- (NSSize) contentMinSize {\
    if (NSEqualSizes(_minSize, NSZeroSize))\
        return NSZeroSize;\
    NSSize s = [self contentRectForFrameRect: NSMakeRect(0, 0, _minSize.width, _minSize.height)].size;\
    return NSMakeSize(MAX(0, s.width), MAX(0, s.height));\
}
/^- \(NSSize\) contentMaxSize \{$/,/^\}$/c\
- (NSSize) contentMaxSize {\
    NSSize s = [self contentRectForFrameRect: NSMakeRect(0, 0, _maxSize.width, _maxSize.height)].size;\
    return NSMakeSize(_maxSize.width >= FLT_MAX ? FLT_MAX : s.width, _maxSize.height >= FLT_MAX ? FLT_MAX : s.height);\
}
/^- \(void\) setContentMinSize: \(NSSize\) value \{$/,/^\}$/c\
- (void) setContentMinSize: (NSSize) value {\
    [self setMinSize: NSEqualSizes(value, NSZeroSize) ? value : [self frameRectForContentRect: NSMakeRect(0, 0, value.width, value.height)].size];\
}
/^- \(void\) setContentMaxSize: \(NSSize\) value \{$/,/^\}$/c\
- (void) setContentMaxSize: (NSSize) value {\
    NSSize s = [self frameRectForContentRect: NSMakeRect(0, 0, value.width, value.height)].size;\
    [self setMaxSize: NSMakeSize(value.width >= FLT_MAX ? FLT_MAX : s.width, value.height >= FLT_MAX ? FLT_MAX : s.height)];\
}
/^- \(void\) setFrameFromString: \(NSString \*\) value \{$/,/^\}$/s/^    if \(!NSIsEmptyRect\(rect\)\) \{$/&\
        CGFloat top = NSMaxY(rect);\
        rect.size.width = MAX([self minSize].width, MIN(NSWidth(rect), [self maxSize].width));\
        rect.size.height = MAX([self minSize].height, MIN(NSHeight(rect), [self maxSize].height));\
        rect.origin.y = top - NSHeight(rect);/
/^- \(NSString \*\) stringWithSavedFrame \{$/,/^\}$/c\
- (NSString *) stringWithSavedFrame {\
    NSRect f = [self frame], v = [([self screen] ? [self screen] : [NSScreen screens][0]) visibleFrame];\
    return [NSString stringWithFormat: @"%g %g %g %g %g %g %g %g ", f.origin.x, f.origin.y, f.size.width, f.size.height, v.origin.x, v.origin.y, v.size.width, v.size.height];\
}
/^- \(void\) setContentSize: \(NSSize\) size \{$/,/^\}$/s/^    \[self setFrame: frame display: YES\];$/    frame.origin.y = NSMaxY([self frame]) - NSHeight(frame); \/* Oberkante bleibt stehen *\/\
&/
# Wie bei Apple steckt das Schließen in _close: (Aktion des Schließen-Knopfs); Programme überschreiben oder rufen es (Logics Plug-in-Fenster)
s/^- \(void\) performClose: \(id\) sender \{$/- (void) performClose: (id) sender {\
    [self _close: sender];\
}\
\
- (void) _close: (id) sender {/

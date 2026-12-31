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
s/^    \[self postNotificationName: NSWindowWillCloseNotification\];$/    static char closing;\
    if (objc_getAssociatedObject(self, \&closing)) return;\
    objc_setAssociatedObject(self, \&closing, (id) kCFBooleanTrue, OBJC_ASSOCIATION_ASSIGN);\
    [[self retain] autorelease];\
&\
    [self postNotificationName: @"_ClkWindowClosed"];\
    objc_setAssociatedObject(self, \&closing, nil, OBJC_ASSOCIATION_ASSIGN);/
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

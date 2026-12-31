# ClokeOS: CLOKE_NO_UNTITLED=1 überspringt das Öffnen eines leeren Dokuments in -finishLaunching. Logic Pro hat beim Start keinen Delegaten
# (applicationShouldOpenUntitledFile: kann nicht NO sagen), sein Dokumenten-Fabrikmethode liefert nil, und AppKit zeigt eine Fehlertafel
# ohne Text, bevor didFinishLaunching kommt.
s/^( *)BOOL needsUntitled = YES;/\1BOOL needsUntitled = (getenv("CLOKE_NO_UNTITLED") == NULL);/
# ClokeOS: Apples neue .nib-Dateien (NIBArchive) lädt Cocotron nicht. Logic Pro setzt seinen Delegaten und die Oberfläche in -awakeFromNib des File's Owner
# (CLgApplication), das nur nach dem Laden der Haupt-Nib läuft. CLOKE_AWAKE_APP=1: nach dem fehlgeschlagenen Laden -awakeFromNib selbst senden.
s/^( *)NSLog\(@"Unable to load main nib file %@", nibFile\);/\1{ NSLog(@"Unable to load main nib file %@", nibFile); if (getenv("CLOKE_AWAKE_APP")) [NSApp awakeFromNib]; }/
# ClokeOS: stopModal/stopModalWithCode:/abortModal beenden wie bei Apple die gerade laufende Modalschleife (runModalForWindow:/runModalSession:),
# nicht die zuletzt begonnene Sitzung. Logic Pro beginnt während seines Hinweisdialogs eine weitere Sitzung (Fortschrittsfenster); "Continue"
# beendete dann diese, und der Dialog lief unsichtbar weiter.
s/^(- \(NSModalResponse\) runModalSession: \(NSModalSession\) session \{)$/static NSMutableArray *clk_running_sessions;\n\1\n    if (clk_running_sessions == nil)\n        clk_running_sessions = [NSMutableArray new];\n    [clk_running_sessions addObject: session];\n    NSModalResponse clk_result = [self _clkRunModalSession: session];\n    [clk_running_sessions removeObjectIdenticalTo: session];\n    return clk_result;\n}\n\n- (NSModalResponse) _clkRunModalSession: (NSModalSession) session {/
/^- \(void\) stopModalWithCode: \(NSModalResponse\) code \{$/,/^\}$/s/^    \[\[_modalStack lastObject\] stopModalWithCode: code\];$/    id running = [clk_running_sessions lastObject];\n    [(running ? running : [_modalStack lastObject]) stopModalWithCode: code];/
# ClokeOS: applicationIconImage liefert wie bei Apple immer das Symbol des Programms, auch vor dem Ende von finishLaunching (Logic Pros
# Startfenster fragt schon in willFinishLaunching danach und blieb ohne Logo); ein vom Programm gesetztes Bild bleibt.
/^- \(NSImage \*\) applicationIconImage \{$/a\
    if (_applicationIconImage == nil) {\
        NSBundle *clk_b = [NSBundle mainBundle];\
        NSString *clk_n = [[clk_b infoDictionary] objectForKey: @"CFBundleIconFile"];\
        NSString *clk_p = [clk_n length] ? [clk_b pathForResource: [clk_n stringByDeletingPathExtension] ofType: @"icns"] : nil;\
        NSImage *clk_i = clk_p ? [[[NSImage alloc] initWithContentsOfFile: clk_p] autorelease] : nil;\
        if (clk_i == nil && (clk_n = [[clk_b infoDictionary] objectForKey: @"CFBundleIconName"]) != nil)\
            clk_i = [NSImage imageNamed: clk_n];\
        if (clk_i == nil && (clk_p = [clk_b pathForResource: @"AppIcon" ofType: @"png"]) != nil)   /* ClokeOS-Bündel */\
            clk_i = [[[NSImage alloc] initWithContentsOfFile: clk_p] autorelease];\
        if (clk_i != nil)\
            [self setApplicationIconImage: clk_i];\
    }
s/^    if \(iconName\) \{$/    if (iconName \&\& [self applicationIconImage] == nil) {/
# ClokeOS: Darling beendete jede App, sobald kein Fenster mehr sichtbar war. macOS fragt nach dem Schließen des letzten Fensters den Delegaten
# (applicationShouldTerminateAfterLastWindowClosed:) und bleibt sonst offen. Logic Pro schließt seinen Projektdialog, bevor es das neue Projekt
# lädt, und war damit weg. Geprüft wird einen Umlauf später: ein Fenster, das gleich danach aufgeht, zählt.
/^- \(void\) _checkForTerminate \{$/,/^\}$/c\
- (BOOL) _clkAnyWindow {\
    for (NSWindow *w in _windows)\
        if (![w isKindOfClass: [NSPanel class]] \&\& ([w isVisible] || [w isMiniaturized]))\
            return YES;\
    return NO;\
}\
- (void) _clkLastWindowClosed {\
    if (![self _clkAnyWindow] \&\& [_delegate respondsToSelector: @selector(applicationShouldTerminateAfterLastWindowClosed:)]\
        \&\& [_delegate applicationShouldTerminateAfterLastWindowClosed: self])\
        [self terminate: self];\
}\
- (void) _checkForTerminate {\
    static BOOL had;\
    BOOL has = [self _clkAnyWindow];\
    if (had \&\& !has)\
        [self performSelector: @selector(_clkLastWindowClosed) withObject: nil afterDelay: 0];\
    had = has;\
}
# endSheet: zu einem unbekannten Blatt lief mit dem vorzeichenlosen Zähler endlos
s/while \(--count >= 0\) \{/while (count-- > 0) {/
# ClokeOS: schwache Verweise, die beim Freigeben des Ziels nil werden (appkit/weakrefs.m)
s/(^|\n)(@implementation NSApplication)$/\1void ClkWeakStore(id owner, id *slot, id value);\
\2/
s/(^|\n)( *)_(delegate|dataSource|target|windowController) = ([^;]+);/\1\2ClkWeakStore(self, (id *) \&_\3, \4);/
# ClokeOS: der Compositor nimmt und gibt den Fokus beim Klick auf ein Blatt kurz hintereinander; ein offenes Menü schließt erst, wenn das Programm wirklich inaktiv bleibt
s/(^|\n)- \(void\) _windowDidBecomeDeactive: \(NSWindow \*\) window \{/\1- (void) _clkStillDeactive {\
    if ([self isActive]) return;\
    [self postEvent: [NSEvent otherEventWithType: NSAppKitDefined location: NSZeroPoint modifierFlags: 0 timestamp: 0 windowNumber: 0 context: nil\
                                         subtype: NSApplicationDeactivated data1: 0 data2: 0] atStart: YES];\
}\
&/
s/^        \[self postEvent: appKitEvent atStart: YES\];$/        (void) appKitEvent;\
        [NSObject cancelPreviousPerformRequestsWithTarget: self selector: @selector(_clkStillDeactive) object: nil];\
        [self performSelector: @selector(_clkStillDeactive) withObject: nil afterDelay: .25 inModes: [NSArray arrayWithObjects: NSDefaultRunLoopMode, NSEventTrackingRunLoopMode, NSModalPanelRunLoopMode, nil]];/
# ClokeOS: vorab als Kurzbefehl gelten Tasten mit Befehls- oder Steuertaste und Funktionstasten, nicht die mit der Wahltaste (Test mhk)
s/^        if \(modifierFlags & \(NSCommandKeyMask \| NSAlternateKeyMask\)\)$/        if (modifierFlags \& (NSCommandKeyMask | NSControlKeyMask | NSFunctionKeyMask))/

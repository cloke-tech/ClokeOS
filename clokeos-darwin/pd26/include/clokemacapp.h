/* Mac-Programme (mit Apples SDK gebaut) mit Darlings Frameworks starten, bevor PureDarwins NSWorkspace es versucht.
 *
 * PureDarwins LaunchServices startet jedes Programm mit PureDarwins AppKit. Mac-Programme brauchen aber ClokeOS'
 * Mac-Frameworks (/Library/ClokeOS/MacFrameworks, DYLD_FRAMEWORK_PATH). /usr/libexec/clokeos-macapp (pd26/macsys) erkennt sie
 * und startet sie so; fehlt etwas, kommt seine Meldung hier als Hinweisfenster.
 *
 *   if (ClokeOpenMacApp(path, nil)) return;          // erledigt (gestartet oder Hinweis gezeigt)
 *   [[NSWorkspace sharedWorkspace] launchApplication:path];
 *
 * ClokeRunAlert ersetzt -[NSAlert runModal], das auf PureDarwin 26.5 Klicks verschluckt (siehe dort).
 *
 * Benutzt von Dock, Launchpad (pd26), Fundus (macapps/fundus) und open (pd26/macsys). Header-only, ARC oder MRC;
 * höchstens eine Übersetzungseinheit je Programm darf ihn einbinden (ClokeAlertStopper ist eine Klasse). */
#pragma once
#import <AppKit/AppKit.h>

// Die Knöpfe beenden die Sitzung selbst mit ihrer Nummer (NSAlertFirstButtonReturn + i) und wecken die Schleife
@interface ClokeAlertStopper : NSObject
- (void)press:(NSButton *)b;
@end
@implementation ClokeAlertStopper
- (void)press:(NSButton *)b
{
    [NSApp stopModalWithCode:b.tag];
    [NSApp postEvent:[NSEvent otherEventWithType:NSEventTypeApplicationDefined location:NSZeroPoint modifierFlags:0 timestamp:0
                                      windowNumber:0 context:nil subtype:0 data1:0 data2:0] atStart:NO];
}
@end

// Hinweisfenster zeigen und das Ergebnis liefern (NSAlertFirstButtonReturn …) statt -[NSAlert runModal].
// PDs NSAlert macht Knöpfe nicht breiter als ihr Titel braucht; auf Textbreite plus Rand setzen, rechtsbündig
static inline NSModalResponse ClokeRunAlert(NSAlert *a)
{
    [a layout];
    CGFloat right = 0;
    for (NSButton *b in a.buttons) right = MAX(right, NSMaxX(b.frame));
    for (NSButton *b in a.buttons) {
        NSRect f = b.frame;
        CGFloat w = MAX(f.size.width, [b.title sizeWithAttributes:@{ NSFontAttributeName : b.font ?: [NSFont systemFontOfSize:13] }].width + 32);
        f.origin.x = right - w;
        f.size.width = w;
        b.frame = f;
        right -= w + 12;
    }
    static ClokeAlertStopper *stopper;
    if (!stopper) stopper = [ClokeAlertStopper new];
    NSInteger i = 0;
    for (NSButton *b in a.buttons) {
        b.tag = NSAlertFirstButtonReturn + i++;
        b.target = stopper;
        b.action = @selector(press:);
    }
    if ([a.buttons count]) [a.buttons[0] setKeyEquivalent:@"\r"];   // Standardknopf (Return, blau)
    // eigene Modalschleife: PDs runModalForWindow: wartet in NSModalPanelRunLoopMode bis distantFuture, und die
    // Wayland-Ereignisse wecken diesen Modus nicht (Klicks kommen erst mit dem nächsten fremden Ereignis an)
    // PDs runModalSession: liefert int, Apples SDK liest NSInteger: nur die unteren 32 Bit gelten
    NSModalSession session = [NSApp beginModalSessionForWindow:a.window];
    NSModalResponse r;
    while ((r = (int)[NSApp runModalSession:session]) == NSModalResponseContinue)
        [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    [NSApp endModalSession:session];
    [a.window orderOut:nil];
    return r;
}

static inline BOOL ClokeOpenMacApp(NSString *app, NSArray<NSString *> *files)
{
    static NSString *const tool = @"/usr/libexec/clokeos-macapp";
    if (![[NSFileManager defaultManager] isExecutableFileAtPath:tool])
        return NO;
    NSTask *t = [[NSTask alloc] init];
    NSPipe *out = [NSPipe pipe];
    [t setLaunchPath:tool];
    [t setArguments:[@[ app ] arrayByAddingObjectsFromArray:files ?: @[]]];
    [t setStandardOutput:out];
    @try { [t launch]; }
    @catch (NSException *e) { return NO; }
    NSData *d = [[out fileHandleForReading] readDataToEndOfFile];
    [t waitUntilExit];
    int rc = [t terminationStatus];
    if (rc == 0)
        return YES;   // gestartet
    if (rc != 3)
        return NO;    // kein Mac-Programm (2) oder Werkzeug kaputt: wie bisher über NSWorkspace
    NSString *msg = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
    NSAlert *a = [[NSAlert alloc] init];
    [a setMessageText:[[app lastPathComponent] stringByDeletingPathExtension]];
    [a setInformativeText:[msg stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]];
    [a addButtonWithTitle:@"OK"];
    ClokeRunAlert(a);
    return YES;
}

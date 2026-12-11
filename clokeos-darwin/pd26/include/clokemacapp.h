/* Mac-Programme (mit Apples SDK gebaut) mit Darlings Frameworks starten, bevor PureDarwins NSWorkspace es versucht.
 *
 * PureDarwins LaunchServices startet jedes Programm mit PureDarwins AppKit. Mac-Programme brauchen aber ClokeOS'
 * Mac-Frameworks (/Library/ClokeOS/MacFrameworks, DYLD_FRAMEWORK_PATH). /usr/libexec/clokeos-macapp (pd26/macsys) erkennt sie
 * und startet sie so; fehlt etwas, kommt seine Meldung hier als Hinweisfenster.
 *
 *   if (ClokeOpenMacApp(path, nil)) return;          // erledigt (gestartet oder Hinweis gezeigt)
 *   [[NSWorkspace sharedWorkspace] launchApplication:path];
 *
 * Benutzt von Dock, Launchpad (pd26) und Fundus (macapps/fundus). Header-only, ARC oder MRC. */
#pragma once
#import <AppKit/AppKit.h>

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
    [a runModal];
    return YES;
}

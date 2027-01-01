/* NSSearchPathForDirectoriesInDomains kennt auf ClokeOS nur, was PureDarwins libSystem aufzählt: Dokumente, Schreibtisch, Downloads,
 * Musik, Filme, Bilder usw. fehlen dort. Hier ergänzt über __interpose (gilt für alle Teile, die gegen Foundation gebunden sind) und
 * für die gleichen Fragen an NSFileManager, die Foundation im eigenen Haus beantwortet. */
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
static NSString *rest(NSUInteger d) {
    switch (d) { case NSDocumentDirectory: return @"Documents"; case NSDesktopDirectory: return @"Desktop"; case NSDownloadsDirectory: return @"Downloads"; case NSMoviesDirectory: return @"Movies"; case NSMusicDirectory: return @"Music"; case NSPicturesDirectory: return @"Pictures"; case NSSharedPublicDirectory: return @"Public"; case NSAutosavedInformationDirectory: return @"Library/Autosave Information"; case NSInputMethodsDirectory: return @"Library/Input Methods"; case NSPreferencePanesDirectory: return @"Library/PreferencePanes"; case 23: return @"Library/Application Scripts"; case 102: return @".Trash"; case NSAllLibrariesDirectory: return @"Library"; case NSAllApplicationsDirectory: return @"Applications"; default: return nil; }
}
static NSArray *uk_paths(NSSearchPathDirectory d, NSSearchPathDomainMask m, BOOL t) { NSArray *a = NSSearchPathForDirectoriesInDomains(d, m, t); NSString *r; if (a.count || !(m & NSUserDomainMask) || !(r = rest(d))) return a; return [NSArray arrayWithObject:[t ? NSHomeDirectory() : @"~" stringByAppendingPathComponent:r]]; }
__attribute__((used, section("__DATA,__interpose"))) static struct { const void *neu, *alt; } tausch[] = {{(const void *)uk_paths, (const void *)NSSearchPathForDirectoriesInDomains}};
static NSArray *(*o_urls)(id, SEL, NSUInteger, NSUInteger); static NSURL *(*o_url)(id, SEL, NSUInteger, NSUInteger, id, BOOL, NSError **);
static NSArray *urls(id f, SEL s, NSUInteger d, NSUInteger m) { NSArray *a = o_urls(f, s, d, m); NSString *r; if (a.count || !(m & NSUserDomainMask) || !(r = rest(d))) return a; return [NSArray arrayWithObject:[NSURL fileURLWithPath:[NSHomeDirectory() stringByAppendingPathComponent:r] isDirectory:YES]]; }
static NSURL *url(id f, SEL s, NSUInteger d, NSUInteger m, id u, BOOL c, NSError **e) { NSString *r = m & NSUserDomainMask ? rest(d) : nil; if (!r) return o_url(f, s, d, m, u, c, e); NSURL *o = [f URLsForDirectory:d inDomains:m].firstObject; if (c && ![f createDirectoryAtURL:o withIntermediateDirectories:YES attributes:nil error:e]) return nil; return o; }
__attribute__((constructor(102))) static void hook(void) { Class c = [NSFileManager class]; Method m = class_getInstanceMethod(c, @selector(URLsForDirectory:inDomains:)), n = class_getInstanceMethod(c, @selector(URLForDirectory:inDomain:appropriateForURL:create:error:)); if (m) o_urls = (void *)method_setImplementation(m, (IMP)urls); if (n) o_url = (void *)method_setImplementation(n, (IMP)url); }

/* App-Gruppen: iOS gibt Programmen eines Herstellers einen gemeinsamen Ordner. Hier wie auf dem Mac ~/Library/Group Containers/<Gruppe>. */
@implementation NSFileManager (ClkGroups)
- (NSURL *)containerURLForSecurityApplicationGroupIdentifier:(NSString *)g {
    if (!g.length || [g containsString:@"/"] || [g hasPrefix:@"."]) return nil;
    NSString *p = [[NSHomeDirectory() stringByAppendingPathComponent:@"Library/Group Containers"] stringByAppendingPathComponent:g];
    for (NSString *d in @[@"Library/Application Support", @"Library/Caches", @"Library/Preferences"]) [self createDirectoryAtPath:[p stringByAppendingPathComponent:d] withIntermediateDirectories:YES attributes:nil error:NULL];
    return [NSURL fileURLWithPath:p isDirectory:YES];
}
@end

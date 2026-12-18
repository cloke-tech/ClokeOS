/* Einschub-Bibliothek für Logic Pro auf der pd26-arm64-Basis (nur zum Ausprobieren, nicht Teil des Images):
 *   clang -arch arm64 -dynamiclib -fobjc-arc -undefined dynamic_lookup -Wl,-not_for_dyld_shared_cache -framework Foundation -framework CoreServices \
 *         -o libclogic_compat.dylib macapps/logiccompat.m -install_name /usr/lib/libclogic_compat.dylib && codesign -f -s - libclogic_compat.dylib
 *   DYLD_INSERT_LIBRARIES=/usr/lib/libclokeos-availfix.dylib:/usr/lib/libcrashpc.dylib:/usr/lib/libclogictrace.dylib:/usr/lib/libclogic_compat.dylib
 * Macht fehlende Cocoa-Methoden zu Nullaufrufen (NOIMPL auf stderr), ignoriert unbekannte KVC-Schlüssel (NOKEY), liefert
 * +[NSWindow windowNumbersWithOptions:], meldet fehlende Verzeichnisse (NODIR) und ersetzt UCKeyTranslate (PDs echte Fassung stürzt
 * mit dem Platzhalter-Layout ab). Was sich bewährt, gehört in Darlings AppKit/Foundation (macapps/appkit/). */
#include <unistd.h>
#import <Foundation/Foundation.h>
#include <CoreServices/CoreServices.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <stdio.h>
/* Logic-Test: fehlende Cocoa-Methoden (Darlings AppKit/Foundation sind unvollständig) werden zu Nullaufrufen,
 * statt das Programm per Ausnahme zu beenden; jeder Fall steht auf stderr als NOIMPL. */
@interface NSURL (ClokeCompat)
+ (NSURL *)URLByResolvingAliasFileAtURL:(NSURL *)url options:(NSUInteger)opts error:(NSError **)err;
@end
@implementation NSURL (ClokeCompat)
+ (NSURL *)URLByResolvingAliasFileAtURL:(NSURL *)url options:(NSUInteger)opts error:(NSError **)err { return url; }
@end

static IMP origSig;
static NSMethodSignature *clk_sig(id self, SEL _cmd, SEL sel) {
    NSMethodSignature *s = ((NSMethodSignature *(*)(id, SEL, SEL))origSig)(self, _cmd, sel);
    if (s) return s;
    const char *n = sel_getName(sel);
    int colons = 0; for (const char *p = n; *p; p++) if (*p == ':') colons++;
    char t[64] = "@@:"; for (int i = 0; i < colons && i < 20; i++) strcat(t, "@");
    return [NSMethodSignature signatureWithObjCTypes:t];
}
static void clk_fwd(id self, SEL _cmd, NSInvocation *inv) {
    fprintf(stderr, "NOIMPL %s %s\n", object_getClassName(self), sel_getName([inv selector]));
    id nilv = nil; [inv setReturnValue:&nilv];
}
static void clk_setUndef(id self, SEL _cmd, id v, NSString *k) { fprintf(stderr, "NOKEY set %s.%s\n", object_getClassName(self), [k UTF8String]); }
static id clk_getUndef(id self, SEL _cmd, NSString *k) { fprintf(stderr, "NOKEY get %s.%s\n", object_getClassName(self), [k UTF8String]); return nil; }
__attribute__((constructor)) static void clk_init(void) {
    class_replaceMethod([NSObject class], @selector(setValue:forUndefinedKey:), (IMP)clk_setUndef, "v@:@@");
    class_replaceMethod([NSObject class], @selector(valueForUndefinedKey:), (IMP)clk_getUndef, "@@:@");
    Method m = class_getInstanceMethod([NSObject class], @selector(methodSignatureForSelector:));
    origSig = method_getImplementation(m);
    method_setImplementation(m, (IMP)clk_sig);
    class_replaceMethod([NSObject class], @selector(forwardInvocation:), (IMP)clk_fwd, "v@:@");
}

/* PDs os_log_impl reicht das Formatpuffer-Layout an fprintf weiter und stürzt bei Logics Meldungen ab: stummschalten. */
static void clk_os_log_impl(void *dso, void *log, unsigned char type, const char *fmt, unsigned char *buf, unsigned int size) {}
extern void _os_log_impl(void *, void *, unsigned char, const char *, unsigned char *, unsigned int);
__attribute__((used, section("__DATA,__interpose"))) static struct { void *n, *o; } clk_interpose[] = {
    { (void *)clk_os_log_impl, (void *)_os_log_impl },
};

/* PDs eigenes UCKeyTranslate wertet Apples uchr-Tabelle aus und stürzt mit dem Platzhalter ab: US-Belegung aus carbon.c einschieben */
#include <stdint.h>
static const unsigned short ck_us[128][2] = {
  [0] = {'a', 'A'}, [1] = {'s', 'S'}, [2] = {'d', 'D'}, [3] = {'f', 'F'}, [4] = {'h', 'H'}, [5] = {'g', 'G'}, [6] = {'z', 'Z'}, [7] = {'x', 'X'},
  [8] = {'c', 'C'}, [9] = {'v', 'V'}, [10] = {0xa7, 0xb1}, [11] = {'b', 'B'}, [12] = {'q', 'Q'}, [13] = {'w', 'W'}, [14] = {'e', 'E'},
  [15] = {'r', 'R'}, [16] = {'y', 'Y'}, [17] = {'t', 'T'}, [18] = {'1', '!'}, [19] = {'2', '@'}, [20] = {'3', '#'}, [21] = {'4', '$'},
  [22] = {'6', '^'}, [23] = {'5', '%'}, [24] = {'=', '+'}, [25] = {'9', '('}, [26] = {'7', '&'}, [27] = {'-', '_'}, [28] = {'8', '*'},
  [29] = {'0', ')'}, [30] = {']', '}'}, [31] = {'o', 'O'}, [32] = {'u', 'U'}, [33] = {'[', '{'}, [34] = {'i', 'I'}, [35] = {'p', 'P'},
  [36] = {'\r', '\r'}, [37] = {'l', 'L'}, [38] = {'j', 'J'}, [39] = {'\'', '"'}, [40] = {'k', 'K'}, [41] = {';', ':'}, [42] = {'\\', '|'},
  [43] = {',', '<'}, [44] = {'/', '?'}, [45] = {'n', 'N'}, [46] = {'m', 'M'}, [47] = {'.', '>'}, [48] = {'\t', '\t'}, [49] = {' ', ' '},
  [50] = {'`', '~'}, [51] = {8, 8}, [52] = {3, 3}, [53] = {27, 27}, [65] = {'.', '.'}, [67] = {'*', '*'}, [69] = {'+', '+'}, [71] = {27, 27},
  [75] = {'/', '/'}, [76] = {3, 3}, [78] = {'-', '-'}, [81] = {'=', '='}, [82] = {'0', '0'}, [83] = {'1', '1'}, [84] = {'2', '2'},
  [85] = {'3', '3'}, [86] = {'4', '4'}, [87] = {'5', '5'}, [88] = {'6', '6'}, [89] = {'7', '7'}, [91] = {'8', '8'}, [92] = {'9', '9'},
  [64] = {16, 16}, [79] = {16, 16}, [80] = {16, 16}, [90] = {16, 16}, [96] = {16, 16}, [97] = {16, 16}, [98] = {16, 16}, [99] = {16, 16},
  [100] = {16, 16}, [101] = {16, 16}, [103] = {16, 16}, [105] = {16, 16}, [106] = {16, 16}, [107] = {16, 16}, [109] = {16, 16},
  [111] = {16, 16}, [113] = {16, 16}, [114] = {5, 5}, [115] = {1, 1}, [116] = {11, 11}, [117] = {127, 127}, [118] = {16, 16},
  [119] = {4, 4}, [120] = {16, 16}, [121] = {12, 12}, [122] = {16, 16}, [123] = {28, 28}, [124] = {29, 29}, [125] = {31, 31}, [126] = {30, 30},
};
int32_t clk_UCKeyTranslate(const void *layout, uint16_t code, uint16_t action, uint32_t mods, uint32_t kbdType, uint32_t options,
                       uint32_t *deadKeyState, unsigned long maxLen, unsigned long *actualLen, uint16_t *out) {
  (void)layout; (void)kbdType; (void)options;
  if (deadKeyState) *deadKeyState = 0;
  if (actualLen) *actualLen = 0;
  if (action == 1) return 0;   /* kUCKeyActionUp: kein Zeichen */
  uint16_t c = code < 128 ? ck_us[code][(mods & 0x02) ? 1 : 0] : 0;
  if ((mods & 0x04) && c >= 'a' && c <= 'z') c -= 32;
  if ((mods & 0x10) && ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z'))) c &= 0x1f;
  if (c && maxLen > 0 && out) { out[0] = c; if (actualLen) *actualLen = 1; }
  return 0;
}
__attribute__((used, section("__DATA,__interpose"))) static struct { void *n, *o; } clk_interpose2[] = { { (void *)clk_UCKeyTranslate, (void *)UCKeyTranslate } };

/* +[NSWindow windowNumbersWithOptions:] fehlt in Darlings AppKit; Logic fragt es in einer Schleife (CPU voll, Start bleibt am Splash hängen). */
static NSArray *clk_windowNumbers(id self, SEL _cmd, NSUInteger opts) {
    NSMutableArray *r = [NSMutableArray array];
    id app = ((id (*)(id, SEL))objc_msgSend)(NSClassFromString(@"NSApplication"), NSSelectorFromString(@"sharedApplication"));
    for (id w in ((NSArray *(*)(id, SEL))objc_msgSend)(app, NSSelectorFromString(@"windows")))
        if (((BOOL (*)(id, SEL))objc_msgSend)(w, NSSelectorFromString(@"isVisible")))
            [r addObject:@(((NSInteger (*)(id, SEL))objc_msgSend)(w, NSSelectorFromString(@"windowNumber")))];
    return r;
}
__attribute__((constructor)) static void clk_init2(void) {
    Class c = NSClassFromString(@"NSWindow");
    if (c) {
        class_replaceMethod(object_getClass(c), @selector(windowNumbersWithOptions:), (IMP)clk_windowNumbers, "@@:Q");
        class_replaceMethod(c, @selector(windowNumbersWithOptions:), (IMP)clk_windowNumbers, "@@:Q");
    }
}

/* Diagnose: Verzeichnisse, die Logic zu lesen versucht und die fehlen */
static IMP orig_dcap;
static id clk_dcap(id self, SEL _cmd, NSString *path, id ext, NSUInteger opts, BOOL keep, NSError **err) {
    id r = ((id (*)(id, SEL, id, id, NSUInteger, BOOL, NSError **))orig_dcap)(self, _cmd, path, ext, opts, keep, err);
    if (!r) fprintf(stderr, "NODIR %s\n", [path UTF8String]);
    return r;
}
__attribute__((constructor)) static void clk_init3(void) {
    Class c = NSClassFromString(@"NSFileManager");
    Method m = c ? class_getInstanceMethod(c, NSSelectorFromString(@"directoryContentsAtPath:matchingExtension:options:keepExtension:error:")) : NULL;
    if (m) { orig_dcap = method_getImplementation(m); method_setImplementation(m, (IMP)clk_dcap); }
}

/* Test: Projekt nach dem Start über NSDocumentController öffnen (CLK_OPEN=<Pfad>) */
__attribute__((constructor)) static void clk_init4(void) {
    const char *p = getenv("CLK_OPEN"); if (!p) return;
    NSString *path = [NSString stringWithUTF8String:p];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 110 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        id dc = ((id (*)(id, SEL))objc_msgSend)(NSClassFromString(@"NSDocumentController"), NSSelectorFromString(@"sharedDocumentController"));
        fprintf(stderr, "CLK_OPEN controller %s\n", object_getClassName(dc));
        NSURL *u = [NSURL fileURLWithPath:path];
        NSError *err = nil;
        id doc = ((id (*)(id, SEL, id, BOOL, NSError **))objc_msgSend)(dc, NSSelectorFromString(@"openDocumentWithContentsOfURL:display:error:"), u, YES, &err);
        fprintf(stderr, "CLK_OPEN url-error doc=%s err=%s\n", doc ? object_getClassName(doc) : "nil", err ? [[err description] UTF8String] : "-");
        if (!doc) {
            id app = ((id (*)(id, SEL))objc_msgSend)(NSClassFromString(@"NSApplication"), NSSelectorFromString(@"sharedApplication"));
            id del = ((id (*)(id, SEL))objc_msgSend)(app, NSSelectorFromString(@"delegate"));
            BOOL ok = ((BOOL (*)(id, SEL, id, id))objc_msgSend)(del, NSSelectorFromString(@"application:openFile:"), app, path);
            fprintf(stderr, "CLK_OPEN delegate %s openFile -> %d\n", object_getClassName(del), ok);
        }
    });
}

/* Test: Continue-Dialoge wegklicken und danach File > Bounce > Projekt auslösen (CLK_BOUNCE=1) */
#define M0(T, o, s) ((T (*)(id, SEL))objc_msgSend)(o, NSSelectorFromString(s))
#define M1(T, A, o, s, a) ((T (*)(id, SEL, A))objc_msgSend)(o, NSSelectorFromString(s), a)
static void clk_buttons(id v, NSMutableArray *out) {
    if (!v) return;
    NSString *cn = [NSString stringWithUTF8String:object_getClassName(v)];
    if ([cn containsString:@"Button"]) [out addObject:v];
    for (id s in M0(NSArray *, v, @"subviews")) clk_buttons(s, out);
}
static int clk_state, clk_seen;
static void clk_poll(void) {
    id app = M0(id, NSClassFromString(@"NSApplication"), @"sharedApplication");
    BOOL tracks = NO, clicked = NO;
    for (id w in M0(NSArray *, app, @"windows")) {
        if (!M0(BOOL, w, @"isVisible")) continue;
        NSString *t = M0(id, w, @"title") ?: @"";
        NSMutableArray *bs = [NSMutableArray array];
        if ([t length] == 0 || [t hasPrefix:@"Bounce"] || [t containsString:@"New in Logic"]) clk_buttons(M0(id, w, @"contentView"), bs);
        NSMutableString *bt = [NSMutableString string];
        for (id b in bs) { NSString *bt1 = M0(id, b, @"title"); if (bt1.length || [t hasPrefix:@"Bounce"]) { if ([t hasPrefix:@"Bounce"] && [bt1 isEqualToString:@"OK"] && !clicked) { clicked = YES; M1(void, id, b, @"performClick:", nil); fprintf(stderr, "CLK_BOUNCE klicke OK\n"); } if ([t hasPrefix:@"Bounce"]) bt1 = [NSString stringWithFormat:@"%s:%@:%ld", object_getClassName(b), bt1 ?: @"", (long)((NSInteger (*)(id, SEL))objc_msgSend)(b, NSSelectorFromString(@"state"))]; [bt appendFormat:@"[%@]", bt1]; if (!clicked && [bt1 isEqualToString:@"Continue"]) { M1(void, id, b, @"performClick:", nil); clicked = YES; fprintf(stderr, "CLK_BOUNCE klicke Continue\n"); } } }
        fprintf(stderr, "CLK_BOUNCE win %s \"%s\" buttons=%s\n", object_getClassName(w), [t UTF8String], [bt UTF8String]);
        if ([bt containsString:@"Version 12"] && clk_state == 1) M1(void, id, w, @"orderOut:", nil);
        /* Titel ohne Erweiterung ("Jump - Tracks"), seit AppKit NSDocument displayName die Dokument-Erweiterung weglässt */
        if (([t hasPrefix:@"Jump"] && [t containsString:@"Tracks"])) { tracks = YES; if (clk_state == 0) { M1(void, id, w, @"makeKeyAndOrderFront:", nil); M0(void, w, @"makeMainWindow"); } }
    }
    if (clicked) { clk_seen = 0; return; }
    if (tracks && clk_state == 0 && ++clk_seen >= 2) {
        clk_state = 1;
        id mm = M0(id, app, @"mainMenu");
        id file = M0(id, M1(id, id, mm, @"itemWithTitle:", @"File"), @"submenu");
        id bounce = M0(id, M1(id, id, file, @"itemWithTitle:", @"Bounce"), @"submenu");
        NSInteger n = M0(NSInteger, bounce, @"numberOfItems");
        for (NSInteger i = 0; i < n; i++) {
            id it = M1(id, NSInteger, bounce, @"itemAtIndex:", i);
            NSString *tt = M0(id, it, @"title");
            fprintf(stderr, "CLK_BOUNCE item %ld \"%s\"\n", (long)i, [tt UTF8String]);
            if (clk_state == 1 && [tt hasPrefix:@"Project"]) {
                clk_state = 2;
                SEL act = ((SEL (*)(id, SEL))objc_msgSend)(it, NSSelectorFromString(@"action"));
                id tgt = M0(id, it, @"target");
                fprintf(stderr, "CLK_BOUNCE action %s target %s\n", act ? sel_getName(act) : "-", tgt ? object_getClassName(tgt) : "nil");
                BOOL ok = ((BOOL (*)(id, SEL, SEL, id, id))objc_msgSend)(app, NSSelectorFromString(@"sendAction:to:from:"), act, tgt, it);
                fprintf(stderr, "CLK_BOUNCE sendAction -> %d\n", ok);
                fprintf(stderr, "CLK_BOUNCE ausgeloest %ld\n", (long)i);
            }
        }
    }
}
@interface ClkPoller : NSObject
- (void)poll;
@end
@implementation ClkPoller
- (void)poll { clk_poll(); }
@end
static void *clk_thread(void *a) {
    sleep(50);
    id poller = [[NSClassFromString(@"ClkPoller") alloc] init];
    NSArray *modes = @[NSDefaultRunLoopMode, @"NSModalPanelRunLoopMode", @"NSEventTrackingRunLoopMode"];
    for (;;) { @autoreleasepool { [poller performSelectorOnMainThread:NSSelectorFromString(@"poll") withObject:nil waitUntilDone:NO modes:modes]; } sleep(6); }
    return NULL;
}
__attribute__((constructor)) static void clk_init5(void) {
    if (!getenv("CLK_BOUNCE")) return;
    pthread_t th; pthread_create(&th, NULL, clk_thread, NULL);
}

/* CoreText-Platzhalter: Schriftregistrierung ist nicht vorhanden (Platzhalter liegt nicht ausführbar), also still bejahen */
static bool clk_regfonts(CFArrayRef urls, int scope, bool enabled, void *handler) { return true; }
static bool clk_regfonts2(CFArrayRef urls, int scope, CFArrayRef *errs) { if (errs) *errs = NULL; return true; }
extern bool CTFontManagerRegisterFontURLs(CFArrayRef, int, bool, void *) __attribute__((weak_import));
extern bool CTFontManagerRegisterFontsForURLs(CFArrayRef, int, CFArrayRef *) __attribute__((weak_import));
__attribute__((used, section("__DATA,__interpose"))) static struct { void *n, *o; } clk_ip1 = { (void *)clk_regfonts, (void *)CTFontManagerRegisterFontURLs };
__attribute__((used, section("__DATA,__interpose"))) static struct { void *n, *o; } clk_ip2 = { (void *)clk_regfonts2, (void *)CTFontManagerRegisterFontsForURLs };

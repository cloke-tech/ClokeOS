/* libclokeos-appcompat: Einschub für einzelne Mac-Programme, die mehr verlangen, als Darlings Frameworks bieten (Logic Pro).
 * clokeos-macapp lädt sie nur für Programme mit einer Datei /Library/ClokeOS/AppCompat/<Bundle-ID>.plist (macapps/appcompat/).
 * install.sh baut sie zusammen mit availfix.c.
 *  - fehlende Methoden werden zu Nullaufrufen (NOIMPL auf stderr) statt zu einer Ausnahme, unbekannte KVC-Schlüssel (NOKEY) auch
 *  - +[NSWindow windowNumbersWithOptions:], +[NSURL URLByResolvingAliasFileAtURL:options:error:]
 *  - UCKeyTranslate mit US-Belegung (PureDarwins Fassung wertet Apples uchr-Tabelle aus und stürzt ab)
 *  - Schriftregistrierung über CTFontManager wird bejaht
 *  - Logic: SwiftUI-Teile im Fenster "Neues Projekt" werden zu leeren Ansichten
 * Was sich bewährt, gehört in Darlings AppKit/Foundation (macapps/appkit/). */
#import <Foundation/Foundation.h>
#include <CoreServices/CoreServices.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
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

/* PDs eigenes UCKeyTranslate wertet Apples uchr-Tabelle aus und stürzt mit dem Platzhalter ab: US-Belegung aus carbon.c einschieben */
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

/* +[NSWindow windowNumbersWithOptions:] fehlt in Darlings AppKit; Logic fragt es in einer Schleife (CPU voll, Start bleibt am Startbild hängen). */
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

/* CoreText-Platzhalter: Schriftregistrierung ist nicht vorhanden (Platzhalter liegt nicht ausführbar), also still bejahen */
static bool clk_regfonts(CFArrayRef urls, int scope, bool enabled, void *handler) { return true; }
static bool clk_regfonts2(CFArrayRef urls, int scope, CFArrayRef *errs) { if (errs) *errs = NULL; return true; }
extern bool CTFontManagerRegisterFontURLs(CFArrayRef, int, bool, void *) __attribute__((weak_import));
extern bool CTFontManagerRegisterFontsForURLs(CFArrayRef, int, CFArrayRef *) __attribute__((weak_import));
__attribute__((used, section("__DATA,__interpose"))) static struct { void *n, *o; } clk_ip1 = { (void *)clk_regfonts, (void *)CTFontManagerRegisterFontURLs };
__attribute__((used, section("__DATA,__interpose"))) static struct { void *n, *o; } clk_ip2 = { (void *)clk_regfonts2, (void *)CTFontManagerRegisterFontsForURLs };

/* Logic Pro baut Begrüßung und Kaufhinweise im Fenster "Neues Projekt" mit SwiftUI (TowerAccessViewFactory); das gibt es auf ClokeOS nicht, der Aufruf
 * endet in einem Sprung auf 0. Die drei Erzeuger (Klassenmethoden) liefern hier leere Ansichten. */
static id clk_emptyView(id self, SEL _cmd) {
    id v = [[NSClassFromString(@"NSView") alloc] init];
    ((void (*)(id, SEL, BOOL))objc_msgSend)(v, NSSelectorFromString(@"setTranslatesAutoresizingMaskIntoConstraints:"), NO);
    /* leer heißt auch: keine Höhe (unterhalb jeder Pflichtbedingung) */
    id h = ((id (*)(id, SEL, double))objc_msgSend)([v valueForKey:@"heightAnchor"], NSSelectorFromString(@"constraintEqualToConstant:"), 0);
    ((void (*)(id, SEL, float))objc_msgSend)(h, NSSelectorFromString(@"setPriority:"), 740);
    ((void (*)(id, SEL, BOOL))objc_msgSend)(h, NSSelectorFromString(@"setActive:"), YES);
    return v;
}
static void clk_patchTower(void) {
    Class c = objc_getClass("_TtC5Logic22TowerAccessViewFactory");
    unsigned n = 0;
    Method *m = c ? class_copyMethodList(object_getClass(c), &n) : NULL;
    for (unsigned i = 0; i < n; i++) {
        const char *s = sel_getName(method_getName(m[i])), *t = method_getTypeEncoding(m[i]);
        if (t && t[0] == '@' && !strncmp(s, "create", 6)) method_setImplementation(m[i], (IMP)clk_emptyView);
    }
    free(m);
}
/* erst wenn das Programm steht: im Konstruktor kennt die Laufzeit Logics Klassen noch nicht */
__attribute__((constructor)) static void clk_initTower(void) {
    [[NSNotificationCenter defaultCenter] addObserverForName:@"NSApplicationWillFinishLaunchingNotification" object:nil queue:nil
                                                  usingBlock:^(NSNotification *n) { clk_patchTower(); }];
}

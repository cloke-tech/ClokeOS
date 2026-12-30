/* Mehrzahltexte aus .stringsdict-Dateien. Darlings CFBundle las nur .strings, und __CFStringAppendFormatCore überging %#@name@ (Logic Pro zeigte
 * "0 Event(s)#Dict"). Verhalten am Mac gemessen (Test plr):
 *   - ein Eintrag in <Tabelle>.stringsdict geht dem in <Tabelle>.strings vor; das Ergebnis ist ein String mit dem Text aus NSStringLocalizedFormatKey,
 *     der seine Regeln mitträgt. Erst das Formatieren setzt sie ein.
 *   - %#@name@ verbraucht ein Argument, Angaben ohne Nummer im Text der Variablen meinen dieses Argument; Variablen dürfen einander enthalten.
 *   - "zero" gilt für 0 in jeder Sprache, sonst entscheidet die Regel der Sprache (CLDR) der .lproj, aus der die Datei stammt.
 * CoreFoundation (CFBundle_Strings.c.sed, CFString.c.sed) ruft ClkPluralLookup und ClkPluralExpand über Zeiger, weil NSString hier wohnt. */
#import <Foundation/NSString.h>
#import <Foundation/NSDictionary.h>
#import <Foundation/NSArray.h>
#import <Foundation/NSAutoreleasePool.h>
#include <CoreFoundation/CoreFoundation.h>
#include <objc/runtime.h>
#include <os/lock.h>
#include <math.h>

@interface ClkPluralString : NSString {
@public
    NSString *fmt;
    NSDictionary *rules;
    NSString *lang;
}
@end
static char copyKey;
static BOOL copies;   /* es gibt veränderliche Kopien mit Regeln */
@implementation ClkPluralString
- (NSUInteger) length { return [fmt length]; }
- (unichar) characterAtIndex: (NSUInteger) i { return [fmt characterAtIndex: i]; }
- (void) getCharacters: (unichar *) b range: (NSRange) r { [fmt getCharacters: b range: r]; }
- (id) copyWithZone: (NSZone *) z { return [self retain]; }
- (id) mutableCopyWithZone: (NSZone *) z {
    NSMutableString *m = [[NSMutableString alloc] initWithString: fmt];
    copies = YES;
    objc_setAssociatedObject(m, &copyKey, self, OBJC_ASSOCIATION_RETAIN);
    return m;
}
- (void) dealloc { [fmt release]; [rules release]; [lang release]; [super dealloc]; }
@end

/* Regeln nach Gerät und Breite: "mac" bzw. die größte Breite */
static NSString *plain(id o) {
    if ([o isKindOfClass: [NSString class]]) return o;
    if (![o isKindOfClass: [NSDictionary class]]) return nil;
    NSDictionary *d = [o objectForKey: @"NSStringDeviceSpecificRuleType"];
    if (d) return plain([d objectForKey: @"mac"] ?: [d objectForKey: @"other"]);
    if ((d = [o objectForKey: @"NSStringVariableWidthRuleType"])) {
        id best = nil;
        int w = -1;
        for (NSString *k in d) if ([k intValue] > w) { w = [k intValue]; best = [d objectForKey: k]; }
        return plain(best);
    }
    return nil;
}

/* je Bundle und Tabelle: { "d": Inhalt der Datei, "l": Sprache } oder ein leeres Wörterbuch */
static CFStringRef lookup(CFBundleRef bundle, CFStringRef key, CFStringRef table, CFStringRef loc) {
    static os_unfair_lock lock = OS_UNFAIR_LOCK_INIT;
    static CFMutableDictionaryRef cache;
    CFDictionaryRef tables, entry = NULL;
    if (!bundle || !key || !table) return NULL;
    os_unfair_lock_lock(&lock);
    if (!cache) cache = CFDictionaryCreateMutable(NULL, 0, NULL, &kCFTypeDictionaryValueCallBacks);
    tables = CFDictionaryGetValue(cache, bundle);
    if (tables && !loc && (entry = CFDictionaryGetValue(tables, table))) CFRetain(entry);
    os_unfair_lock_unlock(&lock);
    if (!entry) {
        CFMutableDictionaryRef e = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        CFURLRef url = loc ? CFBundleCopyResourceURLForLocalization(bundle, table, CFSTR("stringsdict"), NULL, loc)
                           : CFBundleCopyResourceURL(bundle, table, CFSTR("stringsdict"), NULL);
        if (url) {
            CFReadStreamRef s = CFReadStreamCreateWithFile(NULL, url);
            CFPropertyListRef p = NULL;
            if (s && CFReadStreamOpen(s)) p = CFPropertyListCreateWithStream(NULL, s, 0, kCFPropertyListImmutable, NULL, NULL);
            if (s) { CFReadStreamClose(s); CFRelease(s); }
            if (p && CFGetTypeID(p) == CFDictionaryGetTypeID()) CFDictionarySetValue(e, CFSTR("d"), p);
            if (p) CFRelease(p);
            CFURLRef dir = CFURLCreateCopyDeletingLastPathComponent(NULL, url), bare = dir ? CFURLCreateCopyDeletingPathExtension(NULL, dir) : NULL;
            CFStringRef l = bare ? CFURLCopyLastPathComponent(bare) : NULL;
            if (l) { CFDictionarySetValue(e, CFSTR("l"), l); CFRelease(l); }
            if (bare) CFRelease(bare);
            if (dir) CFRelease(dir);
            CFRelease(url);
        }
        if (!loc) {
            os_unfair_lock_lock(&lock);
            CFMutableDictionaryRef t = (CFMutableDictionaryRef) CFDictionaryGetValue(cache, bundle);
            if (!t) {
                t = CFDictionaryCreateMutable(NULL, 0, &kCFCopyStringDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
                CFDictionarySetValue(cache, bundle, t);
                CFRelease(t);
            }
            CFDictionarySetValue(t, table, e);
            os_unfair_lock_unlock(&lock);
        }
        entry = e;
    }
    CFStringRef r = NULL;
    NSDictionary *all = [(NSDictionary *) entry objectForKey: @"d"], *d = [all objectForKey: (id) key];
    if (d) {
        NSString *f = [d isKindOfClass: [NSDictionary class]] ? [d objectForKey: @"NSStringLocalizedFormatKey"] : nil;
        if (f) {
            ClkPluralString *p = [ClkPluralString new];
            p->fmt = [f copy];
            p->rules = [d retain];
            p->lang = [[(NSDictionary *) entry objectForKey: @"l"] copy];
            r = (CFStringRef) p;
        } else if ((f = plain(d)))
            r = (CFStringRef) [f copy];
    }
    CFRelease(entry);
    return r;
}

static NSString *category(NSString *lang, double v) {
    double a = fabs(v);
    long n = (long) a;
    BOOL whole = a == (double) n;
    int m = n % 10, h = n % 100;
    char l[3] = { 0 };
    if ([lang length] >= 2) l[0] = [lang characterAtIndex: 0] | 32, l[1] = [lang characterAtIndex: 1] | 32;
    #define L(x) strstr(x, l)
    if (l[0] == 0) l[0] = 'e', l[1] = 'n';
    if (L("ja zh ko th vi id ms")) return @"other";
    if (L("fr pt hi")) return a < 2 ? @"one" : @"other";
    if (!whole) return L("cs sk") ? @"many" : @"other";
    if (L("ru uk sr hr bs be pl")) {
        if (l[0] == 'p' ? n == 1 : m == 1 && h != 11) return @"one";
        if (m >= 2 && m <= 4 && (h < 12 || h > 14)) return @"few";
        return l[0] == 's' || l[0] == 'h' || (l[0] == 'b' && l[1] == 's') ? @"other" : @"many";
    }
    if (L("cs sk")) return n == 1 ? @"one" : n >= 2 && n <= 4 ? @"few" : @"other";
    if (L("sl")) return h == 1 ? @"one" : h == 2 ? @"two" : h == 3 || h == 4 ? @"few" : @"other";
    if (L("ro")) return n == 1 ? @"one" : n == 0 || (h > 0 && h < 20) ? @"few" : @"other";
    if (L("lt")) return m == 1 && (h < 11 || h > 19) ? @"one" : m >= 2 && (h < 11 || h > 19) ? @"few" : @"other";
    if (L("ar")) return n == 0 ? @"zero" : n == 1 ? @"one" : n == 2 ? @"two" : h >= 3 && h <= 10 ? @"few" : h >= 11 ? @"many" : @"other";
    if (L("he iw")) return n == 1 ? @"one" : n == 2 ? @"two" : @"other";
    return n == 1 ? @"one" : @"other";
    #undef L
}

enum { NONE, INT, LONG, DOUBLE, LDOUBLE, POINTER, MAXARG = 64 };
typedef struct { int type; union { int i; long l; double d; void *p; } v; long double ld; } Arg;
typedef struct { int pos, widthArg, precArg, type; NSRange name, head, tail; NSUInteger end; unichar conv; } Spec;   /* head: Schalter, Breite; tail: Länge, Umwandlung */
typedef struct { NSDictionary *rules, *names; NSString *lang; id opts; int next, max; Arg a[MAXARG + 1]; } State;

static int typeOf(unichar c, int lng, BOOL big) {
    switch (c) {
    case 'd': case 'i': case 'u': case 'x': case 'X': case 'o': case 'c': case 'C': return lng ? LONG : INT;
    case 'D': case 'U': case 'O': return LONG;
    case 'f': case 'F': case 'e': case 'E': case 'g': case 'G': case 'a': case 'A': return big ? LDOUBLE : DOUBLE;
    case '@': case 's': case 'S': case 'p': return POINTER;
    }
    return NONE;
}
/* liest die Angabe ab dem Zeichen hinter % */
static BOOL parse(NSString *f, NSUInteger i, Spec *s) {
    NSUInteger n = [f length], start = i;
    #define AT(k) ((k) < n ? [f characterAtIndex: (k)] : 0)
    memset(s, 0, sizeof *s);
    int num = 0;
    while (AT(i) >= '0' && AT(i) <= '9') num = num * 10 + AT(i) - '0', i++;
    if (num && AT(i) == '$') s->pos = num, start = ++i; else i = start;
    if (AT(i) == '#' && AT(i + 1) == '@') {
        NSUInteger e = i + 2;
        while (e < n && AT(e) != '@') e++;
        if (e < n) { s->name = NSMakeRange(i + 2, e - i - 2); s->end = e + 1; return YES; }
    }
    int lng = 0;
    BOOL big = NO;
    for (;; i++) {
        unichar c = AT(i);
        if (c == '*') { if (AT(i - 1) == '.') s->precArg = 1; else s->widthArg = 1; continue; }
        if (c && strchr("-+ #0123456789.'", c) && c < 128) continue;
        break;
    }
    s->head = NSMakeRange(start, i - start);
    start = i;
    for (;; i++) {
        unichar c = AT(i);
        if (c == 'l' || c == 'q' || c == 'z' || c == 't' || c == 'j') { lng = 1; continue; }
        if (c == 'L') { big = YES; continue; }
        if (c == 'h') continue;
        break;
    }
    if (i >= n) return NO;
    s->conv = AT(i);
    s->tail = NSMakeRange(start, i + 1 - start);
    s->end = i + 1;
    s->type = typeOf(s->conv, lng, big);
    return YES;
    #undef AT
}
static void need(State *st, int pos, int type) {
    if (pos < 1 || pos > MAXARG) return;
    if (st->a[pos].type == NONE) st->a[pos].type = type;
    if (pos > st->max) st->max = pos;
}
/* Argumente zählen; own ist das Argument der Variablen, in deren Text f steht */
static void collect(State *st, NSString *f, int own) {
    Spec s;
    for (NSUInteger i = 0, n = [f length]; i < n; i++) {
        if ([f characterAtIndex: i] != '%') continue;
        if (!parse(f, i + 1, &s)) return;
        i = s.end - 1;
        if (s.name.length) {
            NSString *name = [f substringWithRange: s.name];
            NSDictionary *var = [st->rules objectForKey: name];
            if (![var isKindOfClass: [NSDictionary class]] || [st->names objectForKey: name]) continue;
            int pos = s.pos ? s.pos : ++st->next;
            Spec t;
            NSString *vt = [var objectForKey: @"NSStringFormatValueTypeKey"] ?: @"d";
            need(st, pos, parse(vt, 0, &t) && t.type ? t.type : INT);
            [(NSMutableDictionary *) st->names setObject: [NSString stringWithFormat: @"%d", pos] forKey: name];
            for (NSString *k in [[var allKeys] sortedArrayUsingSelector: @selector(compare:)])
                if (![k hasPrefix: @"NSString"]) collect(st, plain([var objectForKey: k]) ?: @"", pos);
            [(NSMutableDictionary *) st->names setObject: [NSString stringWithFormat: @"%d %d", pos, st->next] forKey: name];   /* Argument, Stand danach */
            continue;
        }
        if (s.conv == '%') continue;
        if (s.widthArg) need(st, ++st->next, INT);
        if (s.precArg) need(st, ++st->next, INT);
        need(st, s.pos ? s.pos : own ? own : ++st->next, s.type);
    }
}
static double number(Arg *a) {
    switch (a->type) {
    case INT: return a->v.i;
    case LONG: return a->v.l;
    case DOUBLE: return a->v.d;
    case LDOUBLE: return (double) a->ld;
    case POINTER: return a->v.p && [(id) a->v.p respondsToSelector: @selector(doubleValue)] ? [(id) a->v.p doubleValue] : 0;
    }
    return 0;
}
static void render(State *st, NSString *f, int own, NSMutableString *out, int depth) {
    Spec s;
    NSUInteger from = 0, n = [f length];
    for (NSUInteger i = 0; i < n; i++) {
        if ([f characterAtIndex: i] != '%') continue;
        [out appendString: [f substringWithRange: NSMakeRange(from, i - from)]];
        from = i;
        if (!parse(f, i + 1, &s)) break;
        from = s.end;
        i = s.end - 1;
        if (s.name.length) {
            NSString *name = [f substringWithRange: s.name];
            NSDictionary *var = [st->rules objectForKey: name];
            int pos = [[st->names objectForKey: name] intValue];
            if (pos < 1 || pos > MAXARG || depth > 8) continue;
            double v = number(&st->a[pos]);
            NSString *t = v == 0 ? plain([var objectForKey: @"zero"]) : nil;
            if (!t) t = plain([var objectForKey: category(st->lang, v)]);
            if (!t) t = plain([var objectForKey: @"other"]);
            if (t) render(st, t, pos, out, depth + 1);
            NSString *after = [[[st->names objectForKey: name] componentsSeparatedByString: @" "] lastObject];
            if ([after intValue] > st->next) st->next = [after intValue];
            continue;
        }
        if (s.conv == '%') { [out appendString: @"%"]; continue; }
        NSString *head = [f substringWithRange: s.head];
        for (int k = 0; k < s.widthArg + s.precArg; k++) {   /* Breite und Genauigkeit aus Argumenten */
            int p = ++st->next;
            NSRange r = [head rangeOfString: @"*"];
            if (p <= MAXARG && r.length) head = [head stringByReplacingCharactersInRange: r withString: [NSString stringWithFormat: @"%d", st->a[p].v.i]];
        }
        int pos = s.pos ? s.pos : own ? own : ++st->next;
        if (pos > MAXARG) continue;
        Arg *a = &st->a[pos];
        NSString *one = [NSString stringWithFormat: @"%%%@%@", head, [f substringWithRange: s.tail]], *t = nil;
        switch (s.type) {
        case INT: t = [[NSString alloc] initWithFormat: one locale: st->opts, a->type == INT ? a->v.i : (int) number(a)]; break;
        case LONG: t = [[NSString alloc] initWithFormat: one locale: st->opts, a->type == LONG ? a->v.l : (long) number(a)]; break;
        case DOUBLE: t = [[NSString alloc] initWithFormat: one locale: st->opts, number(a)]; break;
        case LDOUBLE: t = [[NSString alloc] initWithFormat: one locale: st->opts, a->type == LDOUBLE ? a->ld : (long double) number(a)]; break;
        case POINTER: if (a->type == POINTER) t = [[NSString alloc] initWithFormat: one locale: st->opts, a->v.p]; break;
        }
        if (t) [out appendString: t];
        [t release];
    }
    if (from < n) [out appendString: [f substringFromIndex: from]];
}

/* Fertiger Text, wenn format Mehrzahlregeln trägt, sonst NULL */
static CFStringRef expand(CFDictionaryRef opts, CFStringRef format, va_list args) {
    static Class cls;
    if (!format || ((uintptr_t) format & 1) || ((intptr_t) format < 0)) return NULL;
    if (!cls) cls = [ClkPluralString class];
    ClkPluralString *p = (ClkPluralString *) format;
    NSString *text = nil;
    if (object_getClass((id) format) != cls) {
        if (!copies || !(p = objc_getAssociatedObject((id) format, &copyKey))) return NULL;
        text = (NSString *) format;
    }
    NSAutoreleasePool *pool = [NSAutoreleasePool new];
    if (!text) text = p->fmt;
    State st = { p->rules, [NSMutableDictionary dictionary], p->lang, (id) opts };
    collect(&st, text, 0);
    va_list ap;
    va_copy(ap, args);
    for (int i = 1; i <= st.max; i++) switch (st.a[i].type) {
        case INT: st.a[i].v.i = va_arg(ap, int); break;
        case DOUBLE: st.a[i].v.d = va_arg(ap, double); break;
        case LDOUBLE: st.a[i].ld = va_arg(ap, long double); break;
        case POINTER: st.a[i].v.p = va_arg(ap, void *); break;
        default: st.a[i].v.l = va_arg(ap, long); break;
    }
    va_end(ap);
    st.next = 0;
    NSMutableString *out = [NSMutableString new];
    render(&st, text, 0, out, 0);
    [pool release];
    return (CFStringRef) out;
}

extern CFStringRef (*ClkPluralLookup)(CFBundleRef, CFStringRef, CFStringRef, CFStringRef);
extern CFStringRef (*ClkPluralExpand)(CFDictionaryRef, CFStringRef, va_list);
__attribute__((constructor)) static void hook(void) { ClkPluralLookup = lookup; ClkPluralExpand = expand; }

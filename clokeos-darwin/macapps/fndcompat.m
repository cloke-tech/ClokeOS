/* Ergänzungen für Darlings Foundation auf ClokeOS.
 *
 * 1. Zahlen-Literale: Apples clang übersetzt @42, @(3.5), @(2.5f) ab macOS 11 als Ziel in feste
 *    Objekte im Programm. Apple legt deren Klassen in Foundation; Darling hat sie nicht.
 *      NSConstantIntegerNumber { isa, const char *encoding, long long value }
 *      NSConstantDoubleNumber  { isa, double value }
 *      NSConstantFloatNumber   { isa, float value }
 *    (Layout aus clangs Ausgabe, Abschnitte __objc_intobj, __objc_doubleobj, __objc_floatobj.)
 * 2. -[NSThread initWithBlock:] und +detachNewThreadWithBlock: (seit macOS 10.12), fehlen bei Darling.
 * 3. Platzhalter für NSURLRequest, NSURLResponse, NSHTTPURLResponse und NSURLConnection. Auf macOS
 *    kommen sie aus CFNetwork, das Foundation re-exportiert. Für die Foundation-Probe gibt es kein
 *    CFNetwork; Laden über http(s) meldet deshalb einen Fehler, file:-URLs gehen an NSData vorbei.
 * 4. NSNumberFormatter: minimum, maximum, attributedStringForZero/Nil/NotANumber (gespeicherte Werte; nur eingetragen, wo Darling sie
 *    nicht hat). Logic Pros Transportanzeige (TransportTempoFormatter, TransportDisplayClockFormatter) fragt sie ab; ohne sie bekam sie
 *    nil und zeigte statt Position und Tempo nur Striche. Anders als bei Apple prüft getObjectValue: die Grenzen nicht.
 * 5. Sandbox-Reste, die Darling nicht hat: -[NSURL startAccessingSecurityScopedResource] (YES, ohne Sandbox ist jede Datei
 *    erreichbar) und stopAccessing…; NSProcessInfo disable/enableSuddenTermination und …AutomaticTermination (leer, ClokeOS
 *    beendet Programme nicht von sich aus). StuffIt Expander aus dem App Store ruft beides vor dem Entpacken auf und brach ab. */
#import <Foundation/Foundation.h>
#import <Foundation/NSURLConnection.h>
#import <Foundation/NSURLRequest.h>
#import <Foundation/NSURLResponse.h>
#include <CoreFoundation/CFNumber.h>
#include <limits.h>
#include <math.h>
#import <objc/runtime.h>

#define CLOKE_IMMORTAL                                        \
  -(id)retain { return self; }                                \
  -(oneway void)release {}                                    \
  -(id)autorelease { return self; }                           \
  -(NSUInteger)retainCount { return NSUIntegerMax; }          \
  -(id)copyWithZone:(NSZone *)zone { return self; }           \
  -(void)dealloc { if (0) [super dealloc]; }

/* gemeinsame Zugriffe über long long bzw. double */
#define CLOKE_NUMBER_ACCESSORS(LL, DBL)                                      \
  -(char)charValue { return (char)(LL); }                                    \
  -(unsigned char)unsignedCharValue { return (unsigned char)(LL); }          \
  -(short)shortValue { return (short)(LL); }                                 \
  -(unsigned short)unsignedShortValue { return (unsigned short)(LL); }       \
  -(int)intValue { return (int)(LL); }                                       \
  -(unsigned int)unsignedIntValue { return (unsigned int)(LL); }             \
  -(long)longValue { return (long)(LL); }                                    \
  -(unsigned long)unsignedLongValue { return (unsigned long)(LL); }          \
  -(long long)longLongValue { return (long long)(LL); }                      \
  -(unsigned long long)unsignedLongLongValue { return (unsigned long long)(LL); } \
  -(NSInteger)integerValue { return (NSInteger)(LL); }                       \
  -(NSUInteger)unsignedIntegerValue { return (NSUInteger)(LL); }             \
  -(float)floatValue { return (float)(DBL); }                                \
  -(double)doubleValue { return (double)(DBL); }                             \
  -(BOOL)boolValue { return (DBL) != 0; }

@interface NSConstantIntegerNumber : NSNumber {
  const char *_encoding;
  long long _value;
}
@end
@interface NSConstantDoubleNumber : NSNumber {
  double _value;
}
@end
@interface NSConstantFloatNumber : NSNumber {
  float _value;
}
@end

static BOOL isFloating(NSNumber *n) {
  const char *t = [n objCType];
  return t && (*t == 'd' || *t == 'f');
}
static NSComparisonResult compareNumbers(NSNumber *a, NSNumber *b) {
  if (isFloating(a) || isFloating(b)) {
    double x = [a doubleValue], y = [b doubleValue];
    return x < y ? NSOrderedAscending : x > y ? NSOrderedDescending : NSOrderedSame;
  }
  BOOL ua = strchr("QL", [a objCType][0]) != NULL, ub = strchr("QL", [b objCType][0]) != NULL;   /* über LLONG_MAX */
  if (ua && (long long)[a unsignedLongLongValue] < 0) return ub && [b unsignedLongLongValue] >= [a unsignedLongLongValue] ? ([a unsignedLongLongValue] == [b unsignedLongLongValue] ? NSOrderedSame : NSOrderedAscending) : NSOrderedDescending;
  if (ub && (long long)[b unsignedLongLongValue] < 0) return NSOrderedAscending;
  long long x = [a longLongValue], y = [b longLongValue];
  return x < y ? NSOrderedAscending : x > y ? NSOrderedDescending : NSOrderedSame;
}
#define CLOKE_NUMBER_COMMON                                                                   \
  -(NSComparisonResult)compare:(NSNumber *)other { return compareNumbers(self, other); }      \
  -(BOOL)isEqualToNumber:(NSNumber *)other { return other && compareNumbers(self, other) == NSOrderedSame; } \
  -(BOOL)isEqual:(id)other {                                                                  \
    return self == other || ([other isKindOfClass:[NSNumber class]] && [self isEqualToNumber:other]); } \
  -(NSString *)description { return [self stringValue]; }                                     \
  -(NSString *)descriptionWithLocale:(id)locale { return [self stringValue]; }                \
  -(NSComparisonResult)_reverseCompare:(NSNumber *)other { return compareNumbers(other, self); }

/* Hashwert wie CFNumber (_CFHashInt/_CFHashDouble in ForFoundationOnly.h): gleiche Zahlen müssen gleich streuen, sonst findet
 * d[@1] nichts, was unter +numberWithInt: abgelegt wurde (Logic Pros Kopfleiste neben dem Lineal blieb deshalb weg). */
static NSUInteger hashNumber(double d) {
  if (d < 0) d = -d;
  double i = floor(d + 0.5);
  return (NSUInteger)(2654435761U * (NSUInteger)fmod(i, (double)ULONG_MAX) + (NSUInteger)((d - i) * ULONG_MAX));
}

@implementation NSConstantIntegerNumber
CLOKE_IMMORTAL
CLOKE_NUMBER_ACCESSORS(_value, _value)
CLOKE_NUMBER_COMMON
- (const char *)objCType { return _encoding; }
- (void)getValue:(void *)buffer {
  switch (_encoding ? *_encoding : 'q') {
    case 'c': case 'C': case 'B': *(char *)buffer = (char)_value; break;
    case 's': case 'S': *(short *)buffer = (short)_value; break;
    case 'i': case 'I': *(int *)buffer = (int)_value; break;
    default: *(long long *)buffer = _value; break;
  }
}
- (CFNumberType)_cfNumberType {
  switch (_encoding ? *_encoding : 'q') {
    case 'c': case 'C': case 'B': return kCFNumberCharType;
    case 's': case 'S': return kCFNumberShortType;
    case 'i': case 'I': return kCFNumberIntType;
    case 'l': return kCFNumberLongType;
    default: return kCFNumberLongLongType;
  }
}
- (NSString *)stringValue {
  if (_encoding && (*_encoding == 'Q' || *_encoding == 'L'))
    return [NSString stringWithFormat:@"%llu", (unsigned long long)_value];
  return [NSString stringWithFormat:@"%lld", _value];
}
- (NSUInteger)hash { return hashNumber(_value); }
@end

@implementation NSConstantDoubleNumber
CLOKE_IMMORTAL
CLOKE_NUMBER_ACCESSORS(_value, _value)
CLOKE_NUMBER_COMMON
- (const char *)objCType { return "d"; }
- (void)getValue:(void *)buffer { *(double *)buffer = _value; }
- (CFNumberType)_cfNumberType { return kCFNumberDoubleType; }
- (NSString *)stringValue { return [NSString stringWithFormat:@"%.17g", _value]; }
- (NSUInteger)hash { return hashNumber(_value); }
@end

@implementation NSConstantFloatNumber
CLOKE_IMMORTAL
CLOKE_NUMBER_ACCESSORS(_value, _value)
CLOKE_NUMBER_COMMON
- (const char *)objCType { return "f"; }
- (void)getValue:(void *)buffer { *(float *)buffer = _value; }
- (CFNumberType)_cfNumberType { return kCFNumberFloatType; }
- (NSString *)stringValue { return [NSString stringWithFormat:@"%.9g", (double)_value]; }
- (NSUInteger)hash { return hashNumber(_value); }
@end

/* --- NSThread mit Block ------------------------------------------------------------------------ */

@interface ClokeThreadBlock : NSObject {
@public
  void (^_block)(void);
}
- (void)run:(id)unused;
@end
@implementation ClokeThreadBlock
- (void)run:(id)unused { _block(); }
- (void)dealloc { [_block release]; [super dealloc]; }
@end

@implementation NSThread (ClokeBlocks)
- (instancetype)initWithBlock:(void (^)(void))block {
  ClokeThreadBlock *b = [[ClokeThreadBlock new] autorelease];
  b->_block = [block copy];
  return [self initWithTarget:b selector:@selector(run:) object:nil];
}
+ (void)detachNewThreadWithBlock:(void (^)(void))block {
  [[[[NSThread alloc] initWithBlock:block] autorelease] start];
}
@end

/* --- URL-Laden: Platzhalter ohne CFNetwork ----------------------------------------------------- */

@implementation NSURLRequest
+ (id)requestWithURL:(NSURL *)URL { return [[[self alloc] initWithURL:URL] autorelease]; }
- (id)initWithURL:(NSURL *)URL {
  if ((self = [super init])) _internal = (id)[URL retain];
  return self;
}
- (void)dealloc { [(id)_internal release]; [super dealloc]; }
- (NSURL *)URL { return (NSURL *)_internal; }
- (id)copyWithZone:(NSZone *)zone { return [self retain]; }
@end

@implementation NSURLResponse
@end

@implementation NSHTTPURLResponse
+ (BOOL)isErrorStatusCode:(NSInteger)statusCode { return statusCode >= 400; }
+ (NSString *)localizedStringForStatusCode:(NSInteger)statusCode {
  return [NSString stringWithFormat:@"HTTP %ld", (long)statusCode];
}
- (NSInteger)statusCode { return 0; }
@end

@implementation NSURLConnection
+ (NSData *)sendSynchronousRequest:(NSURLRequest *)request returningResponse:(NSURLResponse **)response
                             error:(NSError **)error {
  if (response) *response = nil;
  if (error)
    *error = [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorUnsupportedURL
                             userInfo:@{NSLocalizedDescriptionKey : @"ClokeOS-Foundation-Probe: kein CFNetwork, URL-Laden nicht möglich"}];
  return nil;
}
@end

/* --- 4. NSNumberFormatter: Grenzen und Texte für 0, nil, NaN ----------------------------------------------------------------------- */
static char nf_min, nf_max, nf_zero, nf_nil, nf_nan;
static id nf_get(id self, SEL s) {
    const char *n = sel_getName(s);
    char *k = strcmp(n, "minimum") == 0 ? &nf_min : strcmp(n, "maximum") == 0 ? &nf_max : strcmp(n, "attributedStringForZero") == 0 ? &nf_zero
            : strcmp(n, "attributedStringForNil") == 0 ? &nf_nil : &nf_nan;
    return objc_getAssociatedObject(self, k);
}
static void nf_set(id self, SEL s, id v) {
    const char *n = sel_getName(s);
    char *k = strcmp(n, "setMinimum:") == 0 ? &nf_min : strcmp(n, "setMaximum:") == 0 ? &nf_max : strcmp(n, "setAttributedStringForZero:") == 0 ? &nf_zero
            : strcmp(n, "setAttributedStringForNil:") == 0 ? &nf_nil : &nf_nan;
    objc_setAssociatedObject(self, k, v, OBJC_ASSOCIATION_COPY_NONATOMIC);
}
__attribute__((constructor)) static void clk_numberformatter_init(void) {
    Class C = [NSNumberFormatter class];
    const char *names[] = { "minimum", "maximum", "attributedStringForZero", "attributedStringForNil", "attributedStringForNotANumber" };
    const char *setters[] = { "setMinimum:", "setMaximum:", "setAttributedStringForZero:", "setAttributedStringForNil:", "setAttributedStringForNotANumber:" };
    for (unsigned i = 0; i < 5; i++) {
        class_addMethod(C, sel_registerName(names[i]), (IMP) nf_get, "@@:");
        class_addMethod(C, sel_registerName(setters[i]), (IMP) nf_set, "v@:@");
    }
}

/* 5. Sandbox-Reste (siehe oben) */
static BOOL url_start_access(id self, SEL s) { return YES; }
static void clk_noop(id self, SEL s) {}
static void clk_noop_obj(id self, SEL s, id reason) {}
static BOOL clk_no(id self, SEL s) { return NO; }
static void clk_set_bool(id self, SEL s, BOOL v) {}

__attribute__((constructor)) static void clk_sandbox_init(void) {
    Class u = objc_getClass("NSURL"), pi = objc_getClass("NSProcessInfo");
    class_addMethod(u, sel_registerName("startAccessingSecurityScopedResource"), (IMP) url_start_access, "c@:");
    class_addMethod(u, sel_registerName("stopAccessingSecurityScopedResource"), (IMP) clk_noop, "v@:");
    class_addMethod(pi, sel_registerName("disableSuddenTermination"), (IMP) clk_noop, "v@:");
    class_addMethod(pi, sel_registerName("enableSuddenTermination"), (IMP) clk_noop, "v@:");
    class_addMethod(pi, sel_registerName("disableAutomaticTermination:"), (IMP) clk_noop_obj, "v@:@");
    class_addMethod(pi, sel_registerName("enableAutomaticTermination:"), (IMP) clk_noop_obj, "v@:@");
    class_addMethod(pi, sel_registerName("automaticTerminationSupportEnabled"), (IMP) clk_no, "c@:");
    class_addMethod(pi, sel_registerName("setAutomaticTerminationSupportEnabled:"), (IMP) clk_set_bool, "v@:c");
}

/* Gleichheit nach Inhalt wie bei Apple; Tabellen vergleichen damit alte und neue Sortierung */
@implementation NSSortDescriptor (ClkEqual)
- (BOOL) isEqual: (id) o {
    if (o == self) return YES;
    if (![o isKindOfClass: [NSSortDescriptor class]] || [self ascending] != [o ascending] || [self selector] != [o selector]) return NO;
    NSString *a = [self key], *b = [o key];
    return (a == b || [a isEqualToString: b]) && [self comparator] == [(NSSortDescriptor *) o comparator];
}
- (NSUInteger) hash { return [[self key] hash] * 2 + [self ascending]; }
@end

/* +bundleWithIdentifier: fand ein Framework erst, nachdem CoreFoundation das Bündel einmal angelegt hatte. Auf dem Mac findet es jedes geladene.
 * Logics Plug-in-Fenster holten deshalb beim ersten Laden ihre Schriften und Farben aus dem falschen Bündel (compat-Test bid). */
static IMP o_bundle_id;
static id clk_bundle_id(id self, SEL c, NSString *ident) {
    id b = ((id (*)(id, SEL, id)) o_bundle_id)(self, c, ident);
    if (b != nil || ident == nil) return b;
    CFBundleRef cf = CFBundleGetBundleWithIdentifier((CFStringRef) ident);
    CFURLRef u = cf ? CFBundleCopyBundleURL(cf) : NULL;
    if (u == NULL) return nil;
    b = [NSBundle bundleWithURL: (NSURL *) u];
    CFRelease(u);
    return b;
}
__attribute__((constructor)) static void clk_bundle_init(void) {
    Method m = class_getClassMethod([NSBundle class], @selector(bundleWithIdentifier:));
    if (m) o_bundle_id = method_setImplementation(m, (IMP) clk_bundle_id);
}

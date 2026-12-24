// NSISO8601DateFormatter und Kleinigkeiten, die Darlings Foundation fehlen (am Mac gemessen, compat-Test gap)
#import <Foundation/Foundation.h>
#include <time.h>

enum { Y = 1, M = 2, W = 4, D = 16, T = 32, Z = 64, SpaceSep = 128, DashDate = 256, ColonTime = 512, ColonZone = 1024, Frac = 2048 };
@implementation NSISO8601DateFormatter { NSTimeZone *_zone; NSUInteger _options; }
- (id) init { if ((self = [super init])) { _options = Y | M | D | T | Z | DashDate | ColonTime | ColonZone; _zone = [[NSTimeZone timeZoneForSecondsFromGMT: 0] retain]; } return self; }
- (void) dealloc { [_zone release]; [super dealloc]; }
- (NSUInteger) formatOptions { return _options; }
- (void) setFormatOptions: (NSUInteger) o { _options = o; }
- (NSTimeZone *) timeZone { return _zone; }
- (void) setTimeZone: (NSTimeZone *) z { [z retain]; [_zone release]; _zone = z ?: [[NSTimeZone timeZoneForSecondsFromGMT: 0] retain]; }
- (NSString *) stringFromDate: (NSDate *) d {
    if (!d) return nil;
    long off = [_zone secondsFromGMTForDate: d];
    double t = [d timeIntervalSince1970] + off, whole = floor(t);
    time_t s = (time_t) whole;
    struct tm g;
    gmtime_r(&s, &g);
    NSMutableString *r = [NSMutableString string];
    const char *dash = _options & DashDate ? "-" : "", *colon = _options & ColonTime ? ":" : "";
    if (_options & Y) [r appendFormat: @"%04d", g.tm_year + 1900];
    if (_options & M) [r appendFormat: @"%s%02d", [r length] ? dash : "", g.tm_mon + 1];
    if (_options & D) [r appendFormat: _options & M ? @"%s%02d" : @"%s%03d", [r length] ? dash : "", _options & M ? g.tm_mday : g.tm_yday + 1];
    if (_options & T) {
        if ([r length]) [r appendString: _options & SpaceSep ? @" " : @"T"];
        [r appendFormat: @"%02d%s%02d%s%02d", g.tm_hour, colon, g.tm_min, colon, g.tm_sec];
        if (_options & Frac) [r appendFormat: @".%03d", (int) ((t - whole) * 1000)];
    }
    if (_options & Z) {
        long a = labs(off) / 60;
        if (!off) [r appendString: @"Z"];
        else [r appendFormat: @"%c%02ld%s%02ld", off < 0 ? '-' : '+', a / 60, _options & ColonZone ? ":" : "", a % 60];
    }
    return r;
}
- (NSDate *) dateFromString: (NSString *) str {
    const char *p = [str UTF8String];
    struct tm g = { .tm_mday = 1 };
    double frac = 0;
    long off = [_zone secondsFromGMT];
    int n = 0, v;
#define NUM(w) (sscanf(p, "%" #w "d%n", &v, &n) == 1 && n == w ? (p += n, 1) : 0)
    if (!p) return nil;
    if (_options & Y) { if (!NUM(4)) return nil; g.tm_year = v - 1900; if (*p == '-') p++; }
    if (_options & M) { if (!NUM(2)) return nil; g.tm_mon = v - 1; if (*p == '-') p++; }
    if (_options & D) { if (!NUM(2)) return nil; g.tm_mday = v; }
    if (_options & T) {
        if (*p == 'T' || *p == ' ') p++;
        if (!NUM(2)) return nil; g.tm_hour = v; if (*p == ':') p++;
        if (!NUM(2)) return nil; g.tm_min = v; if (*p == ':') p++;
        if (!NUM(2)) return nil; g.tm_sec = v;
        if (*p == '.' && _options & Frac) { char *e; frac = strtod(p, &e); p = e; }
    }
    if (_options & Z) {
        if (*p == 'Z') { off = 0; p++; }
        else if (*p == '+' || *p == '-') {
            int sg = *p++ == '-' ? -1 : 1;
            if (!NUM(2)) return nil; off = v * 3600; if (*p == ':') p++;
            if (NUM(2)) off += v * 60;
            off *= sg;
        } else return nil;
    }
    return [NSDate dateWithTimeIntervalSince1970: (double) timegm(&g) - off + frac];
}
+ (NSString *) stringFromDate: (NSDate *) d timeZone: (NSTimeZone *) z formatOptions: (NSUInteger) o {
    NSISO8601DateFormatter *f = [[[self alloc] init] autorelease];
    [f setTimeZone: z]; [f setFormatOptions: o];
    return [f stringFromDate: d];
}
- (NSString *) stringForObjectValue: (id) o { return [o isKindOfClass: [NSDate class]] ? [self stringFromDate: o] : nil; }
- (BOOL) getObjectValue: (id *) o forString: (NSString *) s errorDescription: (NSString **) e { id d = [self dateFromString: s]; if (d && o) *o = d; return d != nil; }
@end

@implementation NSIndexPath (ClkGaps)
- (void) getIndexes: (NSUInteger *) p range: (NSRange) r { for (NSUInteger i = 0; i < r.length; i++) p[i] = [self indexAtPosition: r.location + i]; }
@end

@implementation NSNumberFormatter (ClkGaps)
/* liest die Zahl am Anfang des Bereichs und liefert, wie weit sie reicht */
- (BOOL) getObjectValue: (id *) o forString: (NSString *) s range: (NSRange *) r error: (NSError **) e {
    NSRange a = r ? *r : NSMakeRange(0, [s length]);
    for (NSUInteger n = a.length; n > 0; n--) {
        if ([s characterAtIndex: a.location + n - 1] <= ' ') continue;
        id v = [self numberFromString: [s substringWithRange: NSMakeRange(a.location, n)]];
        if (!v) continue;
        if (o) *o = v;
        if (r) r->length = n;
        return YES;
    }
    if (e) *e = [NSError errorWithDomain: NSCocoaErrorDomain code: 2048 userInfo: nil];
    return NO;
}
@end

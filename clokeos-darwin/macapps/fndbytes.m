/* NSByteCountFormatter nach Messung am Mac (Test bcf): Darlings Fassung schnitt ab statt zu runden ("99 MB" statt "99,3 MB"), blieb bei vollen Tausendern
 * eine Einheit zu klein, kannte keine Einzahl, keine Trennzeichen und keine Auswahl der Einheiten. */
#import <Foundation/Foundation.h>
#include <math.h>

@implementation NSByteCountFormatter

+ (NSString *) stringFromByteCount: (long long) n countStyle: (NSByteCountFormatterCountStyle) style {
    NSByteCountFormatter *f = [[[self alloc] init] autorelease];
    [f setCountStyle: style];
    return [f stringFromByteCount: n];
}

- (instancetype) init {
    if ((self = [super init]))
        _adaptive = _allowsNonnumericFormatting = _includesUnit = _includesCount = YES;
    return self;
}

- (id) copyWithZone: (NSZone *) zone {
    NSByteCountFormatter *c = [[[self class] allocWithZone: zone] init];
    c->_allowedUnits = _allowedUnits;
    c->_countStyle = _countStyle;
    c->_allowsNonnumericFormatting = _allowsNonnumericFormatting;
    c->_includesUnit = _includesUnit;
    c->_includesCount = _includesCount;
    c->_includesActualByteCount = _includesActualByteCount;
    c->_adaptive = _adaptive;
    c->_zeroPadsFractionDigits = _zeroPadsFractionDigits;
    return c;
}

- (id) initWithCoder: (NSCoder *) coder { return [self init]; }
- (void) encodeWithCoder: (NSCoder *) coder {}
- (NSByteCountFormatterCountStyle) countStyle { return _countStyle; }
- (void) setCountStyle: (NSByteCountFormatterCountStyle) style { _countStyle = style; }
- (BOOL) isPartialStringValid: (NSString **) s proposedSelectedRange: (NSRangePointer) r originalString: (NSString *) o
        originalSelectedRange: (NSRange) q errorDescription: (NSString **) e { return NO; }
- (BOOL) getObjectValue: (id *) obj forString: (NSString *) s errorDescription: (NSString **) e { return NO; }

static NSString *number(double v, int digits, int pad) {
    NSNumberFormatter *f = [[[NSNumberFormatter alloc] init] autorelease];
    [f setFormatterBehavior: NSNumberFormatterBehavior10_4];
    [f setNumberStyle: NSNumberFormatterDecimalStyle];
    [f setMaximumFractionDigits: digits];
    [f setMinimumFractionDigits: pad];
    return [f stringFromNumber: [NSNumber numberWithDouble: v]];
}

/* genau, ohne die letzte Stelle von pow() */
static double power(double b, int n) {
    double r = 1;
    while (n-- > 0) r *= b;
    return r;
}

static double rounded(double v, int digits) {
    double p = power(10, digits);
    return floor(v * p + 0.5) / p;
}

- (NSString *) stringFromByteCount: (long long) n {
    static NSString *const names[] = { @"bytes", @"KB", @"MB", @"GB", @"TB", @"PB", @"EB", @"ZB", @"YB" };
    NSUInteger units = _allowedUnits;
    if (units == 0) units = 0xffff;
    if (n == 0 && _allowsNonnumericFormatting && _includesUnit && _includesCount)
        return (units & NSByteCountFormatterUseKB) ? @"Zero KB" : @"Zero bytes";
    double step = _countStyle == NSByteCountFormatterCountStyleBinary || _countStyle == NSByteCountFormatterCountStyleMemory ? 1024 : 1000;
    double size = fabs((double) n), v = size;
    int unit = -1, digits = 0;
    /* die größte erlaubte Einheit, in der gerundet mindestens 1 steht; sonst die kleinste erlaubte */
    for (int u = 0; u < 9; u++) {
        if (!(units & (1u << u))) continue;
        double x = size / power(step, u);
        /* angepasst: Bytes und KB ganz, MB eine Stelle, ab GB zwei; sonst drei gültige Ziffern */
        int d = u == 0 ? 0 : _adaptive ? (u == 1 ? 0 : u == 2 ? 1 : 2) : x >= 99.95 ? 0 : x >= 9.995 ? 1 : 2;
        if (unit >= 0) {
            /* erst wechseln, wenn die kleinere Einheit gerundet voll ist */
            if (rounded(size / power(step, unit), digits) < power(step, u - unit)) break;
        }
        unit = u; digits = d; v = rounded(x, d);
    }
    if (unit < 0) { unit = 0; v = size; }
    NSMutableString *s = [NSMutableString string];
    if (_includesCount) [s appendString: number(n < 0 ? -v : v, digits, _zeroPadsFractionDigits ? digits : 0)];
    if (_includesCount && _includesUnit) [s appendString: @" "];
    if (_includesUnit) [s appendString: unit == 0 && v == 1 ? @"byte" : names[unit]];
    if (_includesActualByteCount && unit > 0) [s appendFormat: @" (%@ bytes)", number((double) n, 0, 0)];
    return s;
}

- (NSString *) stringForObjectValue: (id) obj {
    return [obj isKindOfClass: [NSNumber class]] ? [self stringFromByteCount: [obj longLongValue]] : nil;
}

@end

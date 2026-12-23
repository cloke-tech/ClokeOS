// Battery.m - siehe Battery.h. Der Kernel meldet Akkus als IOPMPowerSource; Geräte ohne Akku zeigen kein Zeichen.
#import "Battery.h"
#import "CLSymbols.h"
#import <IOKit/IOKitLib.h>

static int number(NSDictionary *p, NSString *key)
{
    id v = p[key];

    return [v respondsToSelector:@selector(intValue)] ? [v intValue] : 0;
}

CKBattery CKBatteryNow(void)
{
    static CKBattery last;
    static CFAbsoluteTime read;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    io_iterator_t it = 0;
    io_service_t s;

    if (read != 0 && now - read < 5)
        return last;
    read = now;
    memset(&last, 0, sizeof(last));
    if (IOServiceGetMatchingServices(MACH_PORT_NULL, IOServiceMatching("IOPMPowerSource"), &it) != KERN_SUCCESS)
        return last;
    while ((s = IOIteratorNext(it)) != 0) {
        CFMutableDictionaryRef raw = NULL;

        if (!last.present && IORegistryEntryCreateCFProperties(s, &raw, kCFAllocatorDefault, 0) == KERN_SUCCESS && raw != NULL) {
            NSDictionary *p = CFBridgingRelease(raw);
            int max = number(p, @"MaxCapacity"), cur = number(p, @"CurrentCapacity");

            if (max > 0 && (p[@"BatteryInstalled"] == nil || [p[@"BatteryInstalled"] boolValue])) {
                last.present = YES;
                last.percent = MIN(100, MAX(0, cur * 100 / max));
                last.charging = [p[@"IsCharging"] boolValue];
                last.external = [p[@"ExternalConnected"] boolValue];
                last.minutes = number(p, @"TimeRemaining");
                if (last.minutes < 0 || last.minutes >= 65535)
                    last.minutes = 0;
            }
        }
        IOObjectRelease(s);
    }
    IOObjectRelease(it);
    return last;
}

void CKDrawBattery(CKBattery b, NSRect r, NSColor *color)
{
    CGFloat h = NSHeight(r), cap = 2, w = NSWidth(r) - cap - 1, in = 2.2;
    NSRect body = NSMakeRect(NSMinX(r) + .5, NSMinY(r) + .5, w - 1, h - 1), level = NSInsetRect(body, in - .5, in - .5);
    NSBezierPath *shell = [NSBezierPath bezierPathWithRoundedRect:body xRadius:h * .32 yRadius:h * .32];

    [[color colorWithAlphaComponent:.5] setStroke];
    [shell setLineWidth:1];
    [shell stroke];
    [[color colorWithAlphaComponent:.5] setFill];
    [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(NSMinX(r) + w + .8, NSMidY(r) - h * .18, cap, h * .36) xRadius:1 yRadius:1] fill];
    level.size.width = MAX(2, NSWidth(level) * b.percent / 100);
    [(b.percent <= 20 && !b.external ? [NSColor colorWithCalibratedRed:1 green:.27 blue:.23 alpha:1] : color) setFill];
    [[NSBezierPath bezierPathWithRoundedRect:level xRadius:MIN(1.8, NSWidth(level) / 2) yRadius:1.8] fill];
    if (b.charging || b.external)
        CLDrawSymbol(@"zap", NSMakeRect(NSMidX(body) - h * .55, NSMidY(body) - h * .55, h * 1.1, h * 1.1),
                     b.percent > 45 ? [NSColor colorWithCalibratedWhite:[color brightnessComponent] > .5 ? 0 : 1 alpha:1] : color, CLSymbolFill, 1);
}

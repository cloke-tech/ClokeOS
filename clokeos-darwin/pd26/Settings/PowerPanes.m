// PowerPanes.m - ClokeOS: die Seiten „Batterie“ (ohne Akku „Energie“) und „Sperrbildschirm“.
// Beide zeigen, was cloke-powerd (power/) tut: "get" nennt die gültigen Werte, "set" schreibt sie als root und prüft sie selbst.

#import "SettingsKit.h"

#define POWERD @"/usr/libexec/cloke-powerd"

static NSMutableDictionary *power;      // Name → Zahl aus "get", nil: noch nicht geladen oder kein Dienst
static NSArray *awake;                  // wer den Rechner gerade wach hält
static BOOL powerMissing;

static int option(NSString *name) { return [power[name] intValue]; }

@implementation SettingsView (PowerPanes)

- (void)loadPower
{
    NSMutableDictionary *found = [[NSMutableDictionary alloc] init];
    NSMutableArray *holders = [[NSMutableArray alloc] init];

    [self retain];
    CKRunTool(@[ POWERD, @"get" ], ^(NSString *line) {
        NSRange eq = [line rangeOfString:@"="];

        if (eq.location != NSNotFound)
            found[[line substringToIndex:eq.location]] = @([[line substringFromIndex:eq.location + 1] intValue]);
    }, ^(int status) {
        powerMissing = status != 0 || [found count] == 0;
        if (!powerMissing) {
            [power release];
            power = [found retain];
        }
        [found release];
        [self display];
        [self release];
    });
    [self retain];
    CKRunTool(@[ POWERD, @"awake" ], ^(NSString *line) {
        if ([line length] > 0)
            [holders addObject:line];
    }, ^(int status) {
        [awake release];
        awake = status == 0 ? [holders copy] : nil;
        [holders release];
        [self display];
        [self release];
    });
}

// zeigt den neuen Wert gleich; lehnt der Dienst ab (kein Verwalter), kommt der alte zurück und die Seite nennt den Grund
- (void)setPower:(NSString *)name to:(int)value
{
    if (option(name) == value)
        return;
    power[name] = @(value);
    [self setNeedsDisplay:YES];
    [self admin:@[ POWERD, @"set", [NSString stringWithFormat:@"%@=%d", name, value] ] done:^(BOOL ok) {
        if (ok)
            [self loadPower];
    }];
}

static NSString *spell(int minutes)
{
    return minutes == 0 ? T(@"Never") : minutes == 1 ? T(@"For 1 minute") : minutes == 60 ? T(@"For 1 hour")
         : minutes % 60 == 0 ? [NSString stringWithFormat:T(@"For %d hours"), minutes / 60] : [NSString stringWithFormat:T(@"For %d minutes"), minutes];
}

// Auswahl aus festen Werten; steht etwas anderes in der Datei, kommt es dazu
- (NSDictionary *)choice:(NSString *)label sub:(NSString *)sub option:(NSString *)name values:(NSArray *)values text:(NSString *(^)(int))text
{
    NSMutableArray *all = [NSMutableArray arrayWithArray:values], *names = [NSMutableArray array];

    if (![all containsObject:@(option(name))])
        [all insertObject:@(option(name)) atIndex:0];
    for (NSNumber *v in all)
        [names addObject:text([v intValue])];
    return [self popupRow:label sub:sub items:names selected:[all indexOfObject:@(option(name))] pick:^(NSUInteger i) {
        [self setPower:name to:[all[i] intValue]];
    }];
}

- (NSDictionary *)timeRow:(NSString *)label option:(NSString *)name
{
    return [self choice:label sub:nil option:name values:@[ @1, @2, @3, @5, @10, @15, @20, @30, @45, @60, @120, @180, @0 ] text:^NSString *(int m) { return spell(m); }];
}

static NSString *duration(int minutes)
{
    return minutes < 60 ? [NSString stringWithFormat:T(@"%d min"), minutes] : [NSString stringWithFormat:T(@"%d h %02d min"), minutes / 60, minutes % 60];
}

- (NSDictionary *)batteryRow:(NSDictionary *)b
{
    int percent = [b[@"percent"] intValue], minutes = [b[@"minutes"] intValue];
    BOOL charging = [b[@"charging"] boolValue], low = percent <= 20 && !charging;
    NSString *state = [b[@"full"] boolValue] ? T(@"Fully charged") : charging ? (minutes > 0 ? [NSString stringWithFormat:T(@"Charging, full in %@"), duration(minutes)] : T(@"Charging"))
                    : [b[@"external"] boolValue] ? T(@"Power adapter connected, not charging") : minutes > 0 ? [NSString stringWithFormat:T(@"%@ remaining"), duration(minutes)] : T(@"On battery power");

    return [self row:76 draw:^(NSRect r) {
        NSDictionary *big = attrs(@"Inter-SemiBold", 22, ink());
        NSString *p = [NSString stringWithFormat:@"%d %%", percent];
        NSRect bar = NSMakeRect(NSMinX(r) + INSET, NSMaxY(r) - 22, NSWidth(r) - 2 * INSET, 8);
        CGFloat w = [p sizeWithAttributes:big].width;

        [p drawAtPoint:NSMakePoint(NSMinX(r) + INSET, NSMinY(r) + 12) withAttributes:big];
        [self drawLabel:state sub:nil in:NSMakeRect(NSMinX(r) + INSET + w + 12, NSMinY(r) + 13, NSWidth(r) - 2 * INSET - w - 12, 28) code:NO];
        fillRounded(bar, 4, trough());
        fillRounded(NSMakeRect(NSMinX(bar), NSMinY(bar), MAX(8, NSWidth(bar) * percent / 100), 8), 4, low ? bad() : good());
    }];
}

- (NSString *)awakeName:(NSString *)line
{
    // "d|s <pid> <Grund>"; der Grund ist ein Programm oder ein fester Text
    NSArray *f = [line componentsSeparatedByString:@"\t"];

    return [f count] < 3 ? line : [f[2] length] > 0 ? T(f[2]) : [NSString stringWithFormat:T(@"Process %@"), f[1]];
}

- (CGFloat)drawPowerAt:(CGFloat)y
{
    NSDictionary *b = PDBattery();
    BOOL battery = b != nil;
    NSMutableArray *rows;

    if (battery) {
        rows = [NSMutableArray arrayWithObject:[self batteryRow:b]];
        if (b[@"health"] != nil) {
            int health = [b[@"health"] intValue];

            [rows addObject:[self valueRow:T(@"Battery health") value:[NSString stringWithFormat:health >= 80 ? T(@"Normal (%d %% of the original capacity)") : T(@"Service recommended (%d %% of the original capacity)"), health]]];
        }
        if (b[@"cycles"] != nil)
            [rows addObject:[self valueRow:T(@"Charge cycles") value:[b[@"cycles"] description]]];
        y = [self card:rows at:y];
    }
    y = [self noticeAt:y];
    if (power == nil) {
        if (powerMissing)
            y = [self card:@[ [self textRow:T(@"The power service is not running, so sleep and display settings are not available.")] ] at:y];
        return y;
    }
    if (option(@"HAS_EPP") == 1) {
        NSArray *values = battery ? @[ @0, @1, @2, @3 ] : @[ @0, @1 ];

        y = [self card:@[ [self choice:T(@"Low Power Mode") sub:T(@"The processor stays at lower speeds to save energy.") option:@"LOWPOWER" values:values text:^NSString *(int v) {
            return v == 0 ? T(@"Never") : v == 1 ? T(@"Always") : v == 2 ? T(@"Only on battery") : T(@"Only on power adapter");
        }] ] at:y];
    }
    y = [self title:T(@"Sleep") at:y];
    rows = [NSMutableArray array];
    if (battery)
        [rows addObject:[self timeRow:T(@"Sleep on battery when inactive") option:@"SLEEP_BATTERY"]];
    [rows addObject:[self timeRow:battery ? T(@"Sleep on power adapter when inactive") : T(@"Sleep when inactive") option:@"SLEEP_POWER"]];
    if (option(@"HAS_LID") == 1)
        [rows addObject:[self choice:T(@"When the lid is closed") sub:nil option:@"LID" values:@[ @2, @1, @0 ] text:^NSString *(int v) {
            return v == 2 ? T(@"Sleep") : v == 1 ? T(@"Turn the display off") : T(@"Do nothing");
        }]];
    [rows addObject:[self choice:T(@"Power button") sub:nil option:@"BUTTON" values:@[ @-1, @1, @2, @0 ] text:^NSString *(int v) {
        return v == 1 ? T(@"Sleep") : v == 2 ? T(@"Shut Down") : v == 0 ? T(@"Do nothing") : [NSString stringWithFormat:T(@"Automatic (%@)"), battery ? T(@"Sleep") : T(@"Shut Down")];
    }]];
    y = [self card:rows at:y];
    y = [self card:@[ [self pageRow:@"lock" value:nil] ] at:y];

    y = [self title:T(@"Keeping the Computer Awake") at:y];
    if ([awake count] == 0)
        return [self card:@[ [self valueRow:T(@"Nothing") value:T(@"The computer can sleep")] ] at:y];
    rows = [NSMutableArray array];
    for (NSString *line in awake)
        [rows addObject:[self valueRow:[self awakeName:line] value:[line hasPrefix:@"d"] ? T(@"Computer and display") : T(@"Computer")]];
    return [self card:rows at:y];
}

- (CGFloat)drawLockAt:(CGFloat)y
{
    BOOL battery = PDBattery() != nil;
    NSMutableArray *rows = [NSMutableArray array];
    NSArray *delays = @[ @0, @5, @60, @300, @900, @3600, @14400, @28800 ];
    NSMutableArray *names = [NSMutableArray arrayWithObject:T(@"Never")];
    NSUInteger selected;

    y = [self noticeAt:y];
    if (power == nil) {
        if (powerMissing)
            y = [self card:@[ [self textRow:T(@"The power service is not running, so sleep and display settings are not available.")] ] at:y];
        return y;
    }
    if (battery)
        [rows addObject:[self timeRow:T(@"Turn display off on battery when inactive") option:@"DISPLAY_BATTERY"]];
    [rows addObject:[self timeRow:battery ? T(@"Turn display off on power adapter when inactive") : T(@"Turn display off when inactive") option:@"DISPLAY_POWER"]];
    y = [self card:rows at:y];

    for (NSNumber *d in delays) {
        int s = [d intValue];

        [names addObject:s == 0 ? T(@"Immediately") : s < 60 ? [NSString stringWithFormat:T(@"After %d seconds"), s] : s == 60 ? T(@"After 1 minute")
                       : s < 3600 ? [NSString stringWithFormat:T(@"After %d minutes"), s / 60] : s == 3600 ? T(@"After 1 hour") : [NSString stringWithFormat:T(@"After %d hours"), s / 3600]];
    }
    selected = 0;
    if (option(@"PASSWORD") != 0) {
        // die nächste Stufe, die nicht länger wartet als eingestellt
        for (NSUInteger i = 0; i < [delays count]; i++)
            if ([delays[i] intValue] <= option(@"PASSWORD_DELAY"))
                selected = i + 1;
    }
    y = [self card:@[
        [self popupRow:T(@"Require password after the display turns off") items:names selected:selected pick:^(NSUInteger i) {
            NSMutableArray *argv = [NSMutableArray arrayWithObjects:POWERD, @"set", i == 0 ? @"PASSWORD=0" : @"PASSWORD=1", nil];

            power[@"PASSWORD"] = @(i != 0);
            if (i != 0) {
                power[@"PASSWORD_DELAY"] = delays[i - 1];
                [argv addObject:[NSString stringWithFormat:@"PASSWORD_DELAY=%@", delays[i - 1]]];
            }
            [self setNeedsDisplay:YES];
            [self admin:argv done:^(BOOL ok) {
                if (ok)
                    [self loadPower];
            }];
        }],
    ] at:y];
    y = [self lead:T(@"“Lock Screen” in the ClokeOS menu and Control-Command-Q always ask for the password.") at:y];
    return [self card:@[ [self pageRow:@"power" value:nil], [self pageRow:@"password" value:nil] ] at:y];
}

@end

// BluetoothPane.m - ClokeOS: Bluetooth in den Einstellungen: eigene Geräte, Geräte in der Nähe, und je Gerät eine Seite
// (Akku, Geräuschmodus, Raumklang, Trageerkennung bei AirPods)
#import "SettingsKit.h"
#import "AccountSheet.h"
#import "CLAsk.h"
#import "CLBluetooth.h"
#import "PDWiFiUI.h"

static NSString *shown;      // Kennung des Geräts, dessen Seite offen ist
static BOOL looking;

NSString *CKBluetoothTitle(void)
{
    NSDictionary *d = CLBluetoothDevice(shown);

    return d != nil ? CLBluetoothName(d) : T(@"Device");
}

@implementation SettingsView (BluetoothPane)

- (void)bluetoothChanged:(NSNotification *)n
{
    if ([CLBluetoothState() count] == 0)
        looking = NO;                   // der Dienst ist neu gestartet und weiß nichts mehr davon
    if ([_pane isEqualToString:@"bluetooth"] || [_pane isEqualToString:@"device"])
        [self setNeedsDisplay:YES];
}

// gesucht wird nur, solange die Seite offen ist und das Fenster vorn
- (void)bluetoothWatch:(NSNotification *)n
{
    BOOL want = [_pane isEqualToString:@"bluetooth"] && [[self window] isKeyWindow] && ![[n name] isEqualToString:NSWindowDidResignKeyNotification] &&
                ![[n name] isEqualToString:NSWindowWillCloseNotification];

    if (want == looking)
        return;
    looking = want;
    CLBluetoothSend(want ? @"scan on" : @"scan off");
}

- (void)loadBluetooth
{
    static BOOL observing;
    NSNotificationCenter *c = [NSNotificationCenter defaultCenter];

    if (!observing) {
        observing = YES;
        [c addObserver:self selector:@selector(bluetoothChanged:) name:CLBluetoothChanged object:nil];
        for (NSString *n in @[ NSWindowDidBecomeKeyNotification, NSWindowDidResignKeyNotification, NSWindowWillCloseNotification ])
            [c addObserver:self selector:@selector(bluetoothWatch:) name:n object:[self window]];
    }
    CLBluetoothStart();
    looking = NO;
}

- (void)showDevice:(NSString *)ident
{
    [shown release];
    shown = [ident copy];
    [self showPane:@"device"];
}

#pragma mark Zeilen

// Batterie mit ihrem Füllstand, beim Laden mit Blitz daneben
static void drawBattery(NSRect r, int level, BOOL charging)
{
    NSColor *c = charging ? good() : level <= 20 ? bad() : ink();
    NSBezierPath *frame = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(NSMakeRect(NSMinX(r), NSMinY(r), NSWidth(r) - 3, NSHeight(r)), .6, .6) xRadius:3.4 yRadius:3.4];

    [[ink() colorWithAlphaComponent:.45] setStroke];
    [frame setLineWidth:1.2];
    [frame stroke];
    fillRounded(NSMakeRect(NSMaxX(r) - 2, NSMidY(r) - 2, 2, 4), 1, [ink() colorWithAlphaComponent:.45]);
    fillRounded(NSMakeRect(NSMinX(r) + 2.2, NSMinY(r) + 2.2, MAX(2.5, (NSWidth(r) - 7.4) * level / 100.0), NSHeight(r) - 4.4), 1.6, c);
}

// Zeichen im Kreis, Name, Zustand, Knöpfe
- (NSDictionary *)deviceRow:(NSDictionary *)d sub:(NSString *)sub actions:(NSArray *)actions
{
    BOOL on = [d[@"connected"] boolValue], busy = [d[@"pairing"] boolValue] || [d[@"state"] isEqualToString:@"connecting"];
    NSString *symbol = CLBluetoothSymbol(d), *name = CLBluetoothName(d);

    return [self row:sub != nil ? 52 : 46 draw:^(NSRect r) {
        NSRect circle = NSMakeRect(NSMinX(r) + INSET, NSMidY(r) - 15, 30, 30);
        CGFloat right = NSMaxX(r) - INSET, x = NSMaxX(circle) + 12;

        [(on ? accent() : rgba(127, 127, 127, .16)) setFill];
        [[NSBezierPath bezierPathWithOvalInRect:circle] fill];
        CLDrawSymbol(symbol, NSInsetRect(circle, 6, 6), on ? [NSColor whiteColor] : ink(), [symbol hasPrefix:@"earbud"] ? CLSymbolFill : CLSymbolLine, 2.2);
        for (NSArray *act in [actions reverseObjectEnumerator])
            right = [self control:act[0] button:[act[1] boolValue] right:right mid:NSMidY(r) action:act[2]];
        if (busy) {
            PDDrawWiFiSpinner(NSMakeRect(right - 14, NSMidY(r) - 7, 14, 14), accent());
            right -= 20;
            [self setNeedsDisplay:YES];
        }
        [self drawLabel:name sub:sub in:NSMakeRect(x, NSMinY(r), right - x - 10, NSHeight(r)) code:NO];
    }];
}

// eine Wahl aus runden Knöpfen mit Namen darunter: items @[ @[ Wert, Name, Zeichen ], … ]
- (NSDictionary *)choiceRow:(NSArray *)items selected:(int)value pick:(void (^)(int value))pick
{
    return [self row:92 draw:^(NSRect r) {
        CGFloat w = floor((NSWidth(r) - 2 * INSET) / [items count]);

        for (NSUInteger i = 0; i < [items count]; i++) {
            NSArray *item = items[i];
            int v = [item[0] intValue];
            NSRect cell = NSMakeRect(NSMinX(r) + INSET + i * w, NSMinY(r), w, NSHeight(r));
            NSRect circle = NSMakeRect(floor(NSMidX(cell) - 21), NSMinY(r) + 12, 42, 42);
            NSDictionary *a = attrs(v == value ? @"Inter-SemiBold" : @"Inter-Regular", 11.5, v == value ? ink() : soft());
            NSString *s = fitted(item[1], a, w - 6);

            if (v == value)
                [accent() setFill];
            else
                [rgba(127, 127, 127, .16) setFill];
            [[NSBezierPath bezierPathWithOvalInRect:circle] fill];
            CLDrawSymbol(item[2], NSInsetRect(circle, 10, 10), v == value ? [NSColor whiteColor] : ink(), [item[2] hasPrefix:@"circle"] ? CLSymbolLine : CLSymbolFill, 2);
            [s drawAtPoint:NSMakePoint(floor(NSMidX(cell) - [s sizeWithAttributes:a].width / 2), NSMaxY(circle) + 9) withAttributes:a];
            [self hit:cell block:^(NSPoint p, BOOL dragging) {
                if (!dragging && v != value)
                    pick(v);
            }];
        }
    }];
}

// die Ohrhörer groß mit ihren Ständen
- (NSDictionary *)batteryRow:(NSDictionary *)d
{
    NSDictionary *levels = d[@"battery"];
    NSArray *charging = d[@"charging"];
    NSMutableArray *parts = [NSMutableArray array];

    for (NSArray *p in @[ @[ @"left", @"earbud-left", T(@"Left") ], @[ @"right", @"earbud-right", T(@"Right") ], @[ @"case", @"earbuds-case", T(@"Case") ],
                          @[ @"single", CLBluetoothSymbol(d), @"" ] ])
        if (levels[p[0]] != nil)
            [parts addObject:p];
    if ([parts count] == 0)
        return nil;
    return [self row:134 draw:^(NSRect r) {
        CGFloat w = MIN(150, floor(NSWidth(r) / [parts count])), x = floor(NSMidX(r) - w * [parts count] / 2);

        for (NSArray *p in parts) {
            int level = [levels[p[0]] intValue];
            BOOL plugged = [charging containsObject:p[0]];
            NSString *text = [NSString stringWithFormat:@"%d %%", level];
            NSDictionary *a = attrs(@"Inter-SemiBold", 13, ink()), *small = attrs(@"Inter-Regular", 11, faint());
            CGFloat tw = [text sizeWithAttributes:a].width, mid = x + w / 2, bw = plugged ? 40 : 28, left = floor(mid - (tw + bw) / 2);

            CLDrawSymbol(p[1], NSMakeRect(floor(mid - 29), NSMinY(r) + 12, 58, 58), ink(), CLSymbolDuo, 1.3);
            drawBattery(NSMakeRect(left, NSMinY(r) + 83, 24, 12), level, plugged);
            if (plugged)
                CLDrawSymbol(@"zap", NSMakeRect(left + 25, NSMinY(r) + 82, 14, 14), good(), CLSymbolFill, 1.6);
            [text drawAtPoint:NSMakePoint(left + bw + 1, NSMinY(r) + 81) withAttributes:a];
            [p[2] drawAtPoint:NSMakePoint(floor(mid - [p[2] sizeWithAttributes:small].width / 2), NSMinY(r) + 104) withAttributes:small];
            x += w;
        }
    }];
}

#pragma mark Bluetooth

- (CGFloat)drawBluetoothAt:(CGFloat)y
{
    NSMutableArray *mine = [NSMutableArray array], *near = [NSMutableArray array];
    NSDictionary *ask = CLBluetoothState()[@"ask"];

    if (!looking)
        [self bluetoothWatch:nil];
    if (!CLBluetoothUsable())
        return [self card:@[ [self valueRow:@"Bluetooth" value:T(@"No Bluetooth hardware")] ] at:y];
    y = [self card:@[ [self switchRow:@"Bluetooth" sub:T(@"For headphones, speakers, keyboards and mice nearby.") on:CLBluetoothPower() toggle:^(BOOL on) {
        CLBluetoothSend(on ? @"power on" : @"power off");
    }] ] at:y];
    if ([CLBluetoothState()[@"missing"] length] > 0)
        y = [self lead:[NSString stringWithFormat:T(@"The Bluetooth part of this computer needs the firmware file “%@”, which is not installed. Without it, connections may fail."), CLBluetoothState()[@"missing"]] at:y];
    if (!CLBluetoothPower())
        return y;

    if ([ask[@"code"] length] > 0) {
        NSString *code = ask[@"code"], *name = CLBluetoothName(CLBluetoothDevice(ask[@"id"]) ?: ask);
        BOOL compare = [ask[@"kind"] isEqualToString:@"compare"];

        if ([code length] == 6)
            code = [NSString stringWithFormat:@"%@ %@", [code substringToIndex:3], [code substringFromIndex:3]];
        y = [self title:T(@"Pairing") at:y];
        y = [self card:@[ [self itemRow:code sub:[NSString stringWithFormat:compare ? T(@"Does “%@” show the same code?") : T(@"Type this code on “%@” and press Return."), name]
                                   icon:nil actions:compare ? @[ action(T(@"Cancel"), NO, ^{ CLBluetoothSend(@"answer no"); }), action(T(@"Pair"), YES, ^{ CLBluetoothSend(@"answer yes"); }) ]
                                                            : @[ action(T(@"Cancel"), NO, ^{ CLBluetoothSend(@"answer no"); }) ]] ] at:y];
    }

    for (NSDictionary *d in CLBluetoothDevices()) {
        NSString *ident = d[@"id"];
        BOOL up = [d[@"connected"] boolValue], input = [d[@"kind"] isEqualToString:@"input"];

        if ([d[@"paired"] boolValue]) {
            NSMutableArray *acts = [NSMutableArray arrayWithObject:action(T(@"Details…"), NO, ^{ [self showDevice:ident]; })];

            if (!input)     // Tastaturen und Mäuse melden sich selbst
                [acts addObject:action(up ? T(@"Disconnect") : T(@"Connect"), YES, ^{ CLBluetoothSend([NSString stringWithFormat:up ? @"disconnect %@" : @"connect %@", ident]); })];
            [mine addObject:[self deviceRow:d sub:CLBluetoothStatus(d) actions:acts]];
        } else if ([d[@"near"] boolValue] || [d[@"pairing"] boolValue]) {
            [near addObject:[self deviceRow:d sub:CLBluetoothStatus(d) actions:[d[@"pairing"] boolValue] ? @[] : @[
                action(T(@"Connect"), YES, ^{ CLBluetoothSend([NSString stringWithFormat:@"pair %@", ident]); }) ]]];
        }
    }
    if ([mine count] > 0) {
        y = [self title:T(@"My Devices") at:y];
        y = [self card:mine at:y];
    }
    if ([near count] == 0)
        [near addObject:[self row:ROW_MIN draw:^(NSRect r) {
            PDDrawWiFiSpinner(NSMakeRect(NSMinX(r) + INSET, NSMidY(r) - 7, 14, 14), accent());
            [self setNeedsDisplay:YES];
            [self drawLabel:T(@"Looking for devices…") sub:nil in:NSMakeRect(NSMinX(r) + INSET + 24, NSMinY(r), NSWidth(r) - 60, NSHeight(r)) code:NO];
        }]];
    y = [self title:T(@"Nearby Devices") at:y];
    y = [self card:near at:y];
    return [self lead:T(@"AirPods: open the case next to the computer and hold the button on its back until the light flashes white.") at:y];
}

#pragma mark Ein Gerät

- (void)renameDevice:(NSDictionary *)d
{
    NSString *ident = d[@"id"];

    [AccountSheet symbol:CLBluetoothSymbol(d) tile:@"blue"];
    [AccountSheet showTitle:T(@"Change the name of the device.") message:T(@"The headphones keep the name, other devices see it too.")
                     fields:@[ @[ T(@"Name:"), @NO, d[@"name"] ] ] check:nil choices:nil pictures:nil selected:nil button:T(@"Change") destructive:NO accent:accent()
                     submit:^NSString *(NSArray *v, BOOL checked, NSInteger choice, NSString *picture) {
        NSString *name = [v[0] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];

        if ([name length] == 0 || strlen([name UTF8String]) > 32)
            return T(@"Enter a name with up to 32 characters.");
        CLBluetoothSend([NSString stringWithFormat:@"rename %@ %@", ident, name]);
        return nil;
    } done:nil];
}

- (void)forgetDevice:(NSDictionary *)d
{
    NSString *ident = d[@"id"];

    [CLAsk ask:[NSString stringWithFormat:T(@"Remove “%@”?"), CLBluetoothName(d)] message:T(@"To use the device again, it has to be connected anew.") symbol:CLBluetoothSymbol(d) color:@"blue"
            go:T(@"Remove") destructive:YES cancel:T(@"Cancel") done:^(BOOL yes) {
        if (!yes)
            return;
        CLBluetoothSend([@"forget " stringByAppendingString:ident]);
        [self showPane:@"bluetooth"];
    }];
}

- (CGFloat)drawDeviceAt:(CGFloat)y
{
    NSDictionary *d = CLBluetoothDevice(shown);
    NSString *ident = shown;
    BOOL up = [d[@"connected"] boolValue], pods = [d[@"kind"] hasPrefix:@"airpods"], input = [d[@"kind"] isEqualToString:@"input"];
    NSArray *modes = CLBluetoothModes(d), *spatial = CLBluetoothSpatial(d);
    NSMutableArray *rows = [NSMutableArray array];
    NSDictionary *battery;
    void (^set)(NSString *, int) = ^(NSString *key, int value) { CLBluetoothSend([NSString stringWithFormat:@"set %@ %@ %d", ident, key, value]); };
    void (^turn)(int) = [[^(int v) { set(@"spatial", v); } copy] autorelease];

    if (d == nil)
        return [self card:@[ [self textRow:T(@"This device is not paired with the computer any more.")] ] at:y];
    battery = up ? [self batteryRow:d] : nil;
    if (battery != nil)
        [rows addObject:battery];
    [rows addObject:[self deviceRow:d sub:CLBluetoothStatus(d) actions:input ? @[] : @[ action(up ? T(@"Disconnect") : T(@"Connect"), YES, ^{
        CLBluetoothSend([NSString stringWithFormat:up ? @"disconnect %@" : @"connect %@", ident]);
    }) ]]];
    y = [self card:rows at:y];

    if ([modes count] > 0) {
        int mode = [d[@"mode"] intValue], amount = [d[@"adaptive"] intValue];

        rows = [NSMutableArray arrayWithObject:[self choiceRow:modes selected:mode pick:^(int v) { set(@"mode", v); }]];
        if (mode == 4)
            [rows addObject:[self sliderRow:T(@"Adaptive amount") low:T(@"More Noise") high:T(@"Less Noise") value:(amount < 0 ? 50 : amount) / 100.0 change:^(CGFloat v, BOOL dragging) {
                static NSTimeInterval last;      // beim Ziehen höchstens zehnmal je Sekunde zum Kopfhörer

                if (dragging && [NSDate timeIntervalSinceReferenceDate] - last < .1)
                    return;
                last = [NSDate timeIntervalSinceReferenceDate];
                set(@"adaptive", (int)(v * 100 + .5));
            }]];
        if ([d[@"conversation"] intValue] >= 0)
            [rows addObject:[self switchRow:T(@"Conversation Awareness") sub:T(@"Turns other sound down while you speak.") on:[d[@"conversation"] boolValue] toggle:^(BOOL on) {
                set(@"conversation", on);
            }]];
        y = [self title:T(@"Noise Control") at:y];
        y = [self card:rows at:y];
    }

    if ([spatial count] > 0) {
        y = [self title:T(@"Spatial Audio") at:y];
        y = [self card:@[ [self choiceRow:spatial selected:[d[@"spatial"] intValue] pick:turn] ] at:y];
        y = [self lead:[spatial count] > 2 ? T(@"Fixed places the sound in front of you. Head Tracked keeps it at the screen while you turn your head.")
                                           : T(@"Fixed places the sound in front of you.") at:y];
    }

    rows = [NSMutableArray array];
    if (pods && [d[@"earDetection"] intValue] >= 0 && up)
        [rows addObject:[self switchRow:T(@"Automatic Ear Detection") sub:nil on:[d[@"earDetection"] boolValue] toggle:^(BOOL on) { set(@"ear", on); }]];
    if (pods)
        [rows addObject:[self switchRow:T(@"Pause when you take them out") sub:nil on:[d[@"autopause"] boolValue] toggle:^(BOOL on) { set(@"autopause", on); }]];
    [rows addObject:pods && up ? [self itemRow:T(@"Name") sub:d[@"name"] icon:nil actions:@[ action(T(@"Change…"), YES, ^{ [self renameDevice:d]; }) ]]
                               : [self valueRow:T(@"Name") value:CLBluetoothName(d)]];
    if ([d[@"model"] length] > 0)
        [rows addObject:[self valueRow:T(@"Model") value:[d[@"number"] length] > 0 ? [NSString stringWithFormat:@"%@ (%@)", d[@"model"], d[@"number"]] : d[@"model"]]];
    if ([d[@"firmware"] length] > 0)
        [rows addObject:[self valueRow:T(@"Firmware") value:d[@"firmware"]]];
    if ([d[@"codec"] length] > 0)
        [rows addObject:[self valueRow:T(@"Sound format") value:[NSString stringWithFormat:@"%@, %g kHz", d[@"codec"], [d[@"rate"] doubleValue] / 1000]]];
    if ([d[@"audio"] boolValue] && ![d[@"kind"] isEqualToString:@"speaker"])
        [rows addObject:[self valueRow:T(@"Microphone") value:T(@"Not supported yet")]];
    [rows addObject:[self valueRow:T(@"Address") value:[[ident componentsSeparatedByString:@"/"][0] uppercaseString]]];
    y = [self title:T(@"About This Device") at:y];
    y = [self card:rows at:y];
    if ([d[@"paired"] boolValue])
        y = [self card:@[ [self buttonRow:T(@"Remove This Device…") note:nil action:^{ [self forgetDevice:d]; }] ] at:y];
    return y;
}

@end

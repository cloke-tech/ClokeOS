/* Ersatz für fehlende SF Symbols: Apples Zeichen gehören nicht ins Abbild, viele Mac-Programme beschriften aber Knöpfe und Werkzeugleisten nur
 * mit imageWithSystemSymbolName:. Fehlt /Library/ClokeOS/Symbols/<Name>.png, zeichnet modern.m hier das passende Zeichen aus dem ClokeOS-Satz
 * (pd26/glass/CLSymbols.m, Pfade aus Lucide, ISC). Zusätze am Namen: ".fill" füllt, ".circle" und ".square" setzen das Zeichen in einen
 * Rahmen, was darüber hinaus nicht bekannt ist (".badge.plus", ".trianglebadge…"), fällt von hinten weg. */
#include "../../pd26/glass/CLSymbols.m"

/* SF-Name (ohne .fill/.circle/.square am Ende) → Zeichen im ClokeOS-Satz; Namen, die mit "-" statt "." übereinstimmen, fehlen hier */
static const char *const kNames[][2] = {
    {"gearshape", "settings"}, {"gearshape.2", "cog"}, {"gear", "settings"}, {"waveform", "audio-lines"}, {"waveform.path", "audio-lines"},
    {"waveform.path.ecg", "activity"}, {"record", "disc"}, {"smallcircle.filled", "disc"}, {"slider.horizontal.3", "sliders-horizontal"},
    {"slider.horizontal.2.square", "sliders-horizontal"}, {"slider.vertical.3", "@sliders-vertical"}, {"switch.2", "toggle-left"},
    {"eye.slash", "eye-off"}, {"person", "user"}, {"person.2", "users"}, {"person.3", "users"}, {"person.crop", "user"},
    {"person.badge.plus", "user-plus"}, {"magnifyingglass", "search"}, {"plus.magnifyingglass", "zoom-in"}, {"minus.magnifyingglass", "zoom-out"},
    {"xmark", "x"}, {"multiply", "x"}, {"checkmark", "check"}, {"questionmark", "@?"}, {"exclamationmark", "@!"}, {"exclamationmark.triangle", "triangle-alert"},
    {"exclamationmark.octagon", "octagon-alert"}, {"ellipsis", "ellipsis"}, {"line.3.horizontal", "menu"}, {"line.horizontal.3", "menu"},
    {"line.3.horizontal.decrease", "align-center"}, {"list.bullet", "list"}, {"list.dash", "list"}, {"list.number", "list-ordered"}, {"checklist", "list-checks"},
    {"square.grid.2x2", "layout-grid"}, {"rectangle.grid.2x2", "layout-grid"}, {"square.grid.3x3", "grid-3x3"}, {"square.grid.3x2", "grid-3x3"},
    {"tablecells", "table"}, {"rectangle.split.3x1", "columns-3"}, {"rectangle.split.2x1", "columns-2"}, {"sidebar.left", "panel-left"},
    {"sidebar.leading", "panel-left"}, {"sidebar.right", "side-left"}, {"macwindow", "app-window"}, {"dock.rectangle", "dock"},
    {"square.and.arrow.up", "share"}, {"square.and.arrow.down", "download"}, {"arrow.down.circle", "download"}, {"arrow.down.to.line", "download"},
    {"arrow.up.to.line", "upload"}, {"tray.and.arrow.down", "inbox"}, {"tray.full", "inbox"}, {"tray", "inbox"}, {"icloud", "cloud"},
    {"icloud.and.arrow.down", "cloud-download"}, {"arrow.clockwise", "rotate-cw"}, {"arrow.counterclockwise", "rotate-ccw"},
    {"arrow.triangle.2.circlepath", "refresh-cw"}, {"arrow.2.circlepath", "refresh-cw"}, {"arrow.uturn.backward", "undo-2"}, {"arrow.uturn.left", "undo-2"},
    {"arrow.uturn.forward", "redo-2"}, {"arrow.uturn.right", "redo-2"}, {"arrow.left.and.right", "expand"}, {"arrow.up.left.and.arrow.down.right", "maximize-2"},
    {"arrow.down.right.and.arrow.up.left", "minimize-2"}, {"arrow.up.right.square", "external-link"}, {"arrow.up.forward.square", "external-link"},
    {"arrow.up.forward.app", "external-link"}, {"arrow.up.and.down.and.arrow.left.and.right", "move"}, {"arrow.backward", "arrow-left"},
    {"arrow.forward", "arrow-right"}, {"chevron.backward", "chevron-left"}, {"chevron.forward", "chevron-right"}, {"chevron.up.chevron.down", "chevrons-up-down"},
    {"chevron.compact.left", "chevron-left"}, {"chevron.compact.right", "chevron-right"}, {"chevron.compact.up", "chevron-up"}, {"chevron.compact.down", "chevron-down"},
    {"arrowtriangle.down", "chevron-down"}, {"arrowtriangle.up", "chevron-up"}, {"arrowtriangle.left", "chevron-left"}, {"arrowtriangle.right", "chevron-right"},
    {"doc", "file"}, {"document", "file"}, {"doc.text", "file-text"}, {"doc.plaintext", "file-text"}, {"doc.richtext", "file-text"}, {"doc.on.doc", "copy"},
    {"document.on.document", "copy"}, {"doc.on.clipboard", "clipboard"}, {"document.on.clipboard", "clipboard"}, {"doc.zipper", "file-archive"},
    {"square.on.square", "copy"}, {"plus.square.on.square", "copy"}, {"photo", "image"}, {"photo.on.rectangle", "images"}, {"camera.viewfinder", "scan"},
    {"viewfinder", "scan"}, {"music.note", "music"}, {"music.note.list", "list-music"}, {"music.quarternote.3", "music"}, {"music.mic", "mic-vocal"},
    {"pianokeys", "keyboard"}, {"pianokeys.inverse", "keyboard"}, {"metronome", "timer"}, {"tuningfork", "audio-waveform"}, {"microphone", "mic"},
    {"mic.slash", "mic-off"}, {"speaker.slash", "volume-x"}, {"speaker.wave.1", "volume-1"}, {"speaker.wave.2", "volume-2"}, {"speaker.wave.3", "volume-2"},
    {"hifispeaker", "speaker"}, {"hifispeaker.2", "speaker"}, {"airpods", "earbuds"}, {"stop", "@stop"}, {"backward", "skip-back"}, {"backward.end", "skip-back"},
    {"forward", "skip-forward"}, {"forward.end", "skip-forward"}, {"repeat.1", "repeat-1"}, {"pencil.and.outline", "square-pen"}, {"square.and.pencil", "square-pen"},
    {"paintbrush", "palette"}, {"paintpalette", "palette"}, {"eyedropper", "droplet"}, {"drop", "droplet"}, {"wand.and.stars", "sparkles"}, {"wand.and.rays", "sparkles"},
    {"bolt", "zap"}, {"bolt.horizontal", "zap"}, {"power", "power"}, {"lock.open", "lock-open"}, {"key", "key-round"}, {"shield.lefthalf.filled", "shield"},
    {"checkmark.shield", "shield-check"}, {"checkmark.seal", "circle-check"}, {"envelope", "mail"}, {"message", "message-circle"}, {"bubble.left", "message-circle"},
    {"bubble.right", "message-circle"}, {"text.bubble", "message-circle"}, {"paperplane", "send"}, {"at", "at-sign"}, {"network", "network"}, {"globe.europe.africa", "earth"},
    {"globe.americas", "earth"}, {"safari", "compass"}, {"location", "map-pin"}, {"mappin", "map-pin"}, {"antenna.radiowaves.left.and.right", "radio"},
    {"dot.radiowaves.left.and.right", "radio"}, {"wifi.slash", "wifi-off"}, {"wifi.exclamationmark", "wifi-off"}, {"internaldrive", "hard-drive"},
    {"externaldrive", "external-drive"}, {"opticaldisc", "disc-3"}, {"desktopcomputer", "monitor"}, {"display", "monitor"}, {"laptopcomputer", "laptop"},
    {"iphone", "smartphone"}, {"ipad", "tablet"}, {"keyboard.chevron.compact.down", "keyboard"}, {"computermouse", "mouse"}, {"cursorarrow", "mouse-pointer-2"},
    {"gamecontroller", "gamepad-2"}, {"cart", "store"}, {"bag", "shopping-bag"}, {"shippingbox", "package"}, {"cube", "box"}, {"cube.transparent", "box"},
    {"puzzlepiece", "puzzle"}, {"puzzlepiece.extension", "puzzle"}, {"hammer", "hammer"}, {"wrench.and.screwdriver", "wrench"}, {"ladybug", "bug"}, {"ant", "bug"},
    {"cpu", "cpu"}, {"memorychip", "memory-stick"}, {"square.3.layers.3d", "layers"}, {"square.stack.3d.up", "layers"}, {"square.3.stack.3d.top", "layers"},
    {"square.stack", "layers"}, {"rectangle.stack", "layers"}, {"chart.bar", "gauge"}, {"chart.pie", "chart-pie"}, {"speedometer", "gauge"}, {"gauge.medium", "gauge"},
    {"book", "book-open"}, {"books.vertical", "library"}, {"building.columns", "landmark"}, {"clock.arrow.circlepath", "history"}, {"hourglass", "hourglass"},
    {"lifepreserver", "life-buoy"}, {"hand.raised", "hand"}, {"hand.draw", "hand"}, {"textformat", "type"}, {"textformat.size", "type"}, {"character.cursor.ibeam", "text-cursor"},
    {"text.cursor", "text-cursor"}, {"text.alignleft", "align-left"}, {"text.aligncenter", "align-center"}, {"text.alignright", "align-right"},
    {"character.book.closed", "languages"}, {"chevron.left.forwardslash.chevron.right", "code"}, {"apple.terminal", "terminal"}, {"video.slash", "video"},
    {"play.rectangle", "presentation"}, {"tv.and.mediabox", "tv"}, {"rectangle", "app-window"}, {"scribble", "activity"}, {"crop.rotate", "crop"}, {"flag", "bookmark"},
    {"tag", "tag"}, {"rosette", "crown"}, {"trophy", "crown"}, {"graduationcap", "book-open"}, {"lightbulb", "lightbulb"}, {"thermometer.medium", "thermometer"},
    {"flame", "flame"}, {"circle.lefthalf.filled", "contrast"}, {"circle.righthalf.filled", "contrast"}, {"moon.zzz", "moon"}, {"sun.max", "sun"}, {"sun.min", "sun"},
    {"accessibility", "accessibility"}, {"menubar.rectangle", "panel-top"}, {"rectangle.on.rectangle", "copy"}, {"rectangle.connected.to.line.below", "network"},
};

/* Zeichen für einen Namen ohne Zusatz, nil wenn unbekannt */
static NSString *plain(NSString *n) {
    for (size_t i = 0; i < sizeof(kNames) / sizeof(kNames[0]); i++)
        if (strcmp([n UTF8String], kNames[i][0]) == 0) return [NSString stringWithUTF8String: kNames[i][1]];
    NSString *dash = [n stringByReplacingOccurrencesOfString: @"." withString: @"-"];
    return CLHasSymbol(dash) ? dash : nil;
}

static void glyph(NSString *g, NSRect r, NSColor *c, BOOL fill) {
    CGFloat s = NSWidth(r), x = NSMinX(r), y = NSMinY(r);
    if (![g hasPrefix: @"@"]) { CLDrawSymbol(g, r, c, fill ? CLSymbolFill : CLSymbolLine, 0); return; }
    [c set];
    if ([g isEqualToString: @"@stop"]) {
        [[NSBezierPath bezierPathWithRoundedRect: NSInsetRect(r, s * .18, s * .18) xRadius: s * .1 yRadius: s * .1] fill];
    } else if ([g isEqualToString: @"@sliders-vertical"]) {      /* drei Regler wie am Mischpult */
        static const CGFloat knob[3] = {.36, .66, .28};
        for (int i = 0; i < 3; i++) {
            CGFloat cx = x + s * (.2 + .3 * i), w = MAX(1, s * .075), k = s * .1;
            NSRect line = NSMakeRect(cx - w / 2, y + s * .08, w, s * .84), dot = NSMakeRect(cx - k, y + s * knob[i] - k, 2 * k, 2 * k);
            NSRectFill(NSMakeRect(line.origin.x, line.origin.y, w, MAX(0, NSMinY(dot) - NSMinY(line))));
            NSRectFill(NSMakeRect(line.origin.x, NSMaxY(dot), w, MAX(0, NSMaxY(line) - NSMaxY(dot))));
            NSBezierPath *p = [NSBezierPath bezierPathWithOvalInRect: NSInsetRect(dot, w / 2, w / 2)];
            [p setLineWidth: w];
            [p stroke];
        }
    } else {                                                     /* einzelnes Satzzeichen */
        NSDictionary *a = @{NSFontAttributeName: [NSFont boldSystemFontOfSize: s * .85], NSForegroundColorAttributeName: c};
        NSString *t = [g substringFromIndex: 1];
        NSSize z = [t sizeWithAttributes: a];
        [t drawAtPoint: NSMakePoint(x + (s - z.width) / 2, y + (s - z.height) / 2) withAttributes: a];
    }
}

/* Vorlagenbild (schwarz) in side × side Punkten; nil, wenn auch der ClokeOS-Satz nichts Passendes hat */
NSImage *ClkSymbolImage(NSString *name, CGFloat side) {
    if (![name isKindOfClass: [NSString class]] || [name length] == 0 || side < 1) return nil;
    NSMutableArray *parts = [[[name componentsSeparatedByString: @"."] mutableCopy] autorelease];
    BOOL fill = NO;
    NSString *frame = nil, *g = nil;
    while ([parts count]) {
        NSString *last = [parts lastObject];
        if ([last isEqualToString: @"fill"] || [last isEqualToString: @"inverse"]) { fill = YES; [parts removeLastObject]; continue; }
        if ((g = plain([parts componentsJoinedByString: @"."]))) break;
        frame = [last isEqualToString: @"circle"] || [last isEqualToString: @"square"] ? last : nil;
        [parts removeLastObject];
    }
    if (!g) return nil;
    NSImage *img = [[[NSImage alloc] initWithSize: NSMakeSize(side, side)] autorelease];
    NSRect r = NSMakeRect(0, 0, side, side);
    [img lockFocus];
    if (!frame) glyph(g, r, [NSColor blackColor], fill);
    else {
        CGFloat w = MAX(1, side * .075), rad = [frame isEqualToString: @"circle"] ? side / 2 : side * .22;
        NSRect box = NSInsetRect(r, side * .04 + w / 2, side * .04 + w / 2);
        NSBezierPath *p = [NSBezierPath bezierPathWithRoundedRect: box xRadius: rad - side * .04 yRadius: rad - side * .04];
        NSRect in = NSInsetRect(r, side * .24, side * .24);
        [[NSColor blackColor] set];
        [p setLineWidth: w];
        [p stroke];
        if (fill) {                                              /* gefüllt: Zeichen ausgespart */
            NSImage *cut = [[[NSImage alloc] initWithSize: in.size] autorelease];
            [cut lockFocus];
            glyph(g, NSMakeRect(0, 0, NSWidth(in), NSHeight(in)), [NSColor blackColor], NO);
            [cut unlockFocus];
            [p fill];
            [cut drawInRect: in fromRect: NSZeroRect operation: NSCompositeDestinationOut fraction: 1];
        } else
            glyph(g, in, [NSColor blackColor], NO);
    }
    [img unlockFocus];
    [img setTemplate: YES];
    return img;
}

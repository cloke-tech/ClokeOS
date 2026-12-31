/* Systembilder nach Namen (NSAddTemplate, NSActionTemplate, NSFolder, NSStatusAvailable …). Apples Bilder gehören nicht ins Abbild; Größe und
 * Vorlagenkennzeichen sind am Mac gemessen (Test nim), die Zeichen kommen aus dem ClokeOS-Satz (symbols.m). modern.m fragt hier nach, wenn
 * weder AppKit noch das Programm ein Bild mit dem Namen hat. */
#import <AppKit/AppKit.h>

NSImage *ClkSymbolImage(NSString *name, CGFloat side);

static const struct { const char *name, *symbol; unsigned char w, h; } kTemplates[] = {
    {"NSActionTemplate", "ellipsis.circle", 20, 20},
    {"NSAddTemplate", "plus", 18, 17},
    {"NSBluetoothTemplate", "bluetooth", 16, 21},
    {"NSBookmarksTemplate", "book", 22, 18},
    {"NSColumnViewTemplate", "rectangle.split.3x1", 24, 18},
    {"NSEnterFullScreenTemplate", "arrow.up.left.and.arrow.down.right", 20, 19},
    {"NSExitFullScreenTemplate", "arrow.down.right.and.arrow.up.left", 20, 19},
    {"NSFlowViewTemplate", "rectangle.on.rectangle", 18, 10},
    {"NSFollowLinkFreestandingTemplate", "arrow.right.circle", 20, 20},
    {"NSGoBackTemplate", "chevron.left", 12, 17},
    {"NSGoForwardTemplate", "chevron.right", 12, 17},
    {"NSGoLeftTemplate", "chevron.left", 12, 17},
    {"NSGoRightTemplate", "chevron.right", 12, 17},
    {"NSHomeTemplate", "house", 24, 21},
    {"NSIChatTheaterTemplate", "star", 15, 13},
    {"NSIconViewTemplate", "square.grid.2x2", 19, 18},
    {"NSInvalidDataFreestandingTemplate", "arrow.left.circle.fill", 20, 20},
    {"NSLeftFacingTriangleTemplate", "chevron.left", 12, 17},
    {"NSListViewTemplate", "list.bullet", 21, 15},
    {"NSLockLockedTemplate", "lock", 17, 19},
    {"NSLockUnlockedTemplate", "lock.open", 21, 19},
    {"NSMenuMixedStateTemplate", "minus", 18, 5},
    {"NSMenuOnStateTemplate", "checkmark", 18, 17},
    {"NSPathTemplate", "list.bullet", 25, 15},
    {"NSQuickLookTemplate", "eye", 26, 17},
    {"NSRefreshFreestandingTemplate", "arrow.clockwise.circle.fill", 20, 20},
    {"NSRefreshTemplate", "arrow.clockwise", 18, 21},
    {"NSRemoveTemplate", "minus", 18, 5},
    {"NSRevealFreestandingTemplate", "magnifyingglass.circle.fill", 20, 20},
    {"NSRightFacingTriangleTemplate", "chevron.right", 12, 17},
    {"NSShareTemplate", "square.and.arrow.up", 19, 23},
    {"NSSlideshowTemplate", "play.rectangle", 24, 18},
    {"NSSmartBadgeTemplate", "gearshape.fill", 14, 14},
    {"NSStopProgressFreestandingTemplate", "xmark.circle.fill", 20, 20},
    {"NSStopProgressTemplate", "xmark", 17, 16},
    {"NSTouchBarAddDetailTemplate", "plus.circle", 20, 20},
    {"NSTouchBarAddTemplate", "plus", 18, 17},
    {"NSTouchBarAlarmTemplate", "clock", 19, 20},
    {"NSTouchBarAudioInputMuteTemplate", "mic.slash", 17, 21},
    {"NSTouchBarAudioInputTemplate", "mic", 17, 21},
    {"NSTouchBarAudioOutputMuteTemplate", "speaker.slash", 17, 21},
    {"NSTouchBarAudioOutputVolumeHighTemplate", "speaker.wave.3", 27, 19},
    {"NSTouchBarAudioOutputVolumeLowTemplate", "speaker.wave.1", 20, 18},
    {"NSTouchBarAudioOutputVolumeMediumTemplate", "speaker.wave.2", 24, 18},
    {"NSTouchBarAudioOutputVolumeOffTemplate", "volume", 17, 18},
    {"NSTouchBarBookmarksTemplate", "book", 22, 18},
    {"NSTouchBarCommunicationAudioTemplate", "phone", 20, 19},
    {"NSTouchBarCommunicationVideoTemplate", "video", 24, 17},
    {"NSTouchBarComposeTemplate", "square.and.pencil", 21, 21},
    {"NSTouchBarDeleteTemplate", "trash", 19, 22},
    {"NSTouchBarDownloadTemplate", "arrow.down.circle", 20, 20},
    {"NSTouchBarEnterFullScreenTemplate", "arrow.up.left.and.arrow.down.right", 20, 19},
    {"NSTouchBarExitFullScreenTemplate", "arrow.down.right.and.arrow.up.left", 20, 19},
    {"NSTouchBarFastForwardTemplate", "forward.fill", 25, 16},
    {"NSTouchBarFolderCopyToTemplate", "folder.plus", 25, 19},
    {"NSTouchBarFolderMoveToTemplate", "folder", 23, 18},
    {"NSTouchBarFolderTemplate", "folder", 23, 18},
    {"NSTouchBarGetInfoTemplate", "info", 20, 20},
    {"NSTouchBarGoBackTemplate", "chevron.left", 12, 17},
    {"NSTouchBarGoDownTemplate", "chevron.down", 18, 11},
    {"NSTouchBarGoForwardTemplate", "chevron.right", 12, 17},
    {"NSTouchBarGoUpTemplate", "chevron.up", 18, 11},
    {"NSTouchBarHistoryTemplate", "clock", 20, 20},
    {"NSTouchBarIconViewTemplate", "square.grid.2x2", 19, 18},
    {"NSTouchBarListViewTemplate", "list.bullet", 21, 15},
    {"NSTouchBarMailTemplate", "envelope", 24, 17},
    {"NSTouchBarNewFolderTemplate", "folder.plus", 25, 20},
    {"NSTouchBarNewMessageTemplate", "message", 22, 19},
    {"NSTouchBarOpenInBrowserTemplate", "safari", 20, 20},
    {"NSTouchBarPauseTemplate", "pause.fill", 14, 17},
    {"NSTouchBarPlayPauseTemplate", "play.fill", 28, 16},
    {"NSTouchBarPlayTemplate", "play.fill", 15, 17},
    {"NSTouchBarQuickLookTemplate", "eye", 26, 17},
    {"NSTouchBarRecordStartTemplate", "@punkt", 20, 20},
    {"NSTouchBarRecordStopTemplate", "stop.fill", 18, 17},
    {"NSTouchBarRefreshTemplate", "arrow.clockwise", 18, 21},
    {"NSTouchBarRemoveTemplate", "minus", 18, 5},
    {"NSTouchBarRewindTemplate", "backward.fill", 25, 16},
    {"NSTouchBarRotateLeftTemplate", "arrow.counterclockwise", 19, 21},
    {"NSTouchBarRotateRightTemplate", "arrow.clockwise", 19, 21},
    {"NSTouchBarSearchTemplate", "magnifyingglass", 20, 20},
    {"NSTouchBarShareTemplate", "square.and.arrow.up", 19, 23},
    {"NSTouchBarSidebarTemplate", "sidebar.left", 24, 18},
    {"NSTouchBarSkipAhead15SecondsTemplate", "arrow.clockwise", 20, 22},
    {"NSTouchBarSkipAhead30SecondsTemplate", "arrow.clockwise", 20, 22},
    {"NSTouchBarSkipAheadTemplate", "forward.fill", 30, 16},
    {"NSTouchBarSkipBack15SecondsTemplate", "arrow.counterclockwise", 20, 22},
    {"NSTouchBarSkipBack30SecondsTemplate", "arrow.counterclockwise", 20, 22},
    {"NSTouchBarSkipBackTemplate", "backward.fill", 30, 16},
    {"NSTouchBarSkipToEndTemplate", "forward.end.fill", 19, 16},
    {"NSTouchBarSkipToStartTemplate", "backward.end.fill", 19, 16},
    {"NSTouchBarSlideshowTemplate", "play.rectangle", 24, 18},
    {"NSTouchBarTagIconTemplate", "tag", 22, 22},
    {"NSTouchBarTextBoldTemplate", "bold", 14, 15},
    {"NSTouchBarTextBoxTemplate", "textformat", 25, 18},
    {"NSTouchBarTextCenterAlignTemplate", "text.aligncenter", 21, 17},
    {"NSTouchBarTextItalicTemplate", "italic", 13, 15},
    {"NSTouchBarTextJustifiedAlignTemplate", "line.3.horizontal", 21, 17},
    {"NSTouchBarTextLeftAlignTemplate", "text.alignleft", 21, 17},
    {"NSTouchBarTextListTemplate", "list.bullet", 21, 15},
    {"NSTouchBarTextRightAlignTemplate", "text.alignright", 21, 17},
    {"NSTouchBarTextStrikethroughTemplate", "strikethrough", 18, 16},
    {"NSTouchBarTextUnderlineTemplate", "underline", 14, 18},
    {"NSTouchBarUserAddTemplate", "person.badge.plus", 23, 21},
    {"NSTouchBarUserGroupTemplate", "person.2", 27, 19},
    {"NSTouchBarUserTemplate", "person", 18, 18},
    {"NSTouchBarVolumeDownTemplate", "speaker.wave.1", 20, 18},
    {"NSTouchBarVolumeUpTemplate", "speaker.wave.3", 27, 19},
};
/* farbige Kacheln 32 × 32: Zeichen weiß auf rundem Grund */
static const struct { const char *name, *symbol; unsigned int rgb; } kTiles[] = {
    {"NSAdvanced", "gearshape", 0x8e8e93},
    {"NSPreferencesGeneral", "switch.2", 0x8e8e93},
    {"NSBonjour", "network", 0x0a84ff},
    {"NSNetwork", "globe", 0x0a84ff},
    {"NSDotMac", "globe", 0x0a84ff},
    {"NSMobileMe", "icloud", 0x0a84ff},
    {"NSColorPanel", "paintpalette", 0xff375f},
    {"NSToolbarShowColors", "paintpalette", 0xff375f},
    {"NSFontPanel", "textformat", 0x5e5ce6},
    {"NSToolbarShowFonts", "textformat", 0x5e5ce6},
    {"NSToolbarPrint", "printer", 0x636366},
    {"NSComputer", "laptopcomputer", 0x48484a},
    {"NSMultipleDocuments", "doc.on.doc", 0x64748b},
    {"NSUserAccounts", "at", 0x0a84ff},
    {"NSUser", "person", 0x8e8e93},
    {"NSUserGuest", "person", 0x8e8e93},
    {"NSEveryone", "person.3", 0x8e8e93},
    {"NSUserGroup", "person.2", 0x8e8e93},
    {"NSInfo", "info", 0x0a84ff},
    {"NSTrashEmpty", "trash", 0x8e8e93},
    {"NSTrashFull", "trash", 0x636366},
    {"NSCaution", "exclamationmark.triangle", 0xffb000},
    {"NSFolderBurnable", "flame", 0xff9500},
    {"NSFolderSmart", "gearshape", 0xaf52de},
};
static const struct { const char *name; unsigned int rgb; } kDots[] = {
    {"NSStatusAvailable", 0x28c840}, {"NSStatusNone", 0xd9d9d9}, {"NSStatusPartiallyAvailable", 0xfeb32b}, {"NSStatusUnavailable", 0xff4a43},
};

static NSColor *rgb(unsigned int c) {
    return [NSColor colorWithDeviceRed: (c >> 16 & 255) / 255. green: (c >> 8 & 255) / 255. blue: (c & 255) / 255. alpha: 1];
}
static NSImage *canvas(CGFloat w, CGFloat h) { return [[[NSImage alloc] initWithSize: NSMakeSize(w, h)] autorelease]; }

static NSImage *chevron(BOOL up) {
    NSImage *i = canvas(9, 9);
    [i lockFocus];
    NSBezierPath *p = [NSBezierPath bezierPath];
    [p moveToPoint: NSMakePoint(1.5, up ? 3 : 6)];
    [p lineToPoint: NSMakePoint(4.5, up ? 6 : 3)];
    [p lineToPoint: NSMakePoint(7.5, up ? 3 : 6)];
    [p setLineWidth: 1];
    [p setLineCapStyle: NSRoundLineCapStyle];
    [[NSColor blackColor] setStroke];
    [p stroke];
    [i unlockFocus];
    [i setTemplate: YES];
    return i;
}

NSImage *ClkSystemImage(NSString *name) {
    const char *n = [name isKindOfClass: [NSString class]] && [name hasPrefix: @"NS"] ? [name UTF8String] : NULL;
    if (!n) return nil;
    if (!strncmp(n, "NSImageNameTouchBar", 19)) n = [[@"NS" stringByAppendingString: [name substringFromIndex: 11]] UTF8String];   /* unsere Konstanten heißen wie ihr Name */
    for (size_t k = 0; k < sizeof kTemplates / sizeof *kTemplates; k++) {
        if (strcmp(n, kTemplates[k].name)) continue;
        CGFloat w = kTemplates[k].w, h = kTemplates[k].h, side = h < 8 ? w - 4 : MIN(MAX(w, h) - 2, MIN(w, h) + 2);
        const char *g = kTemplates[k].symbol;
        if (!strncmp(g, "chevron", 7) || !strcmp(g, "plus") || !strcmp(g, "minus") || !strcmp(g, "xmark")) side = round(side * 1.35);   /* viel Rand im Zeichen */
        NSImage *i = canvas(w, h);
        if (g[0] == '@') {
            [i lockFocus];
            [[NSColor blackColor] setFill];
            [[NSBezierPath bezierPathWithOvalInRect: NSInsetRect(NSMakeRect(0, 0, w, h), 2, 2)] fill];
            [i unlockFocus];
        } else {
            NSImage *s = ClkSymbolImage([NSString stringWithUTF8String: kTemplates[k].symbol], round(side));
            if (!s) return nil;
            side = [s size].width;
            [i lockFocus];
            [s drawInRect: NSMakeRect((w - side) / 2, (h - side) / 2, side, side) fromRect: NSZeroRect operation: NSCompositeSourceOver fraction: 1];
            [i unlockFocus];
        }
        [i setTemplate: YES];
        return i;
    }
    for (size_t k = 0; k < sizeof kTiles / sizeof *kTiles; k++) {
        if (strcmp(n, kTiles[k].name)) continue;
        NSImage *s = ClkSymbolImage([NSString stringWithUTF8String: kTiles[k].symbol], 18), *white = canvas(18, 18), *i = canvas(32, 32);
        [white lockFocus];
        [s drawInRect: NSMakeRect(0, 0, 18, 18) fromRect: NSZeroRect operation: NSCompositeSourceOver fraction: 1];
        [[NSColor whiteColor] setFill];
        NSRectFillUsingOperation(NSMakeRect(0, 0, 18, 18), NSCompositeSourceIn);
        [white unlockFocus];
        BOOL round = !strncmp(n, "NSUser", 6) || !strcmp(n, "NSEveryone") || !strcmp(n, "NSInfo");
        [i lockFocus];
        NSRect r = NSMakeRect(2, 2, 28, 28);
        NSBezierPath *p = round ? [NSBezierPath bezierPathWithOvalInRect: r] : [NSBezierPath bezierPathWithRoundedRect: r xRadius: 7 yRadius: 7];
        NSColor *c = rgb(kTiles[k].rgb);
        [[[[NSGradient alloc] initWithStartingColor: c endingColor: [c blendedColorWithFraction: .25 ofColor: [NSColor whiteColor]] ?: c] autorelease] drawInBezierPath: p angle: 90];
        [white drawInRect: NSMakeRect(7, 7, 18, 18) fromRect: NSZeroRect operation: NSCompositeSourceOver fraction: 1];
        [i unlockFocus];
        return i;
    }
    for (size_t k = 0; k < sizeof kDots / sizeof *kDots; k++) {
        if (strcmp(n, kDots[k].name)) continue;
        NSImage *i = canvas(16, 16);
        [i lockFocus];
        [rgb(kDots[k].rgb) setFill];
        [[NSBezierPath bezierPathWithOvalInRect: NSMakeRect(3, 3, 10, 10)] fill];
        [i unlockFocus];
        return i;
    }
    if (!strcmp(n, "NSAscendingSortIndicator")) return chevron(YES);
    if (!strcmp(n, "NSDescendingSortIndicator")) return chevron(NO);
    if (!strcmp(n, "NSFolder")) {
        NSImage *i = [[[[NSWorkspace sharedWorkspace] iconForFile: @"/usr"] copy] autorelease];
        [i setSize: NSMakeSize(32, 32)];
        return i;
    }
    return nil;
}

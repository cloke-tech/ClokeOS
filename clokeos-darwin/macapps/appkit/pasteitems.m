/* Zwischenablage auf dem Stand von macOS 10.6 und später: NSPasteboardItem, writeObjects:, readObjectsForClasses:options:, NSDraggingItem und
 * NSDraggingSession. Den Inhalt halten die Ablagen des jeweiligen Backends (appkit/ws/WSPasteboard.m, Darlings X11Pasteboard.m); mehrere Einträge
 * kennt nur das eigene Programm, nach außen gehen die Daten des ersten Eintrags und die ganze Dateiliste. */
#import <AppKit/AppKit.h>
#import <AppKit/NSPasteboardItem.h>
#define NSDraggingImageComponentIconKey ClkIgnoreIconKey
#define NSDraggingImageComponentLabelKey ClkIgnoreLabelKey
#import <AppKit/NSDraggingItem.h>
#undef NSDraggingImageComponentIconKey
#undef NSDraggingImageComponentLabelKey
#import <objc/runtime.h>

#define T_TEXT @"public.utf8-plain-text"
#define T_FILE @"public.file-url"
#define T_URL @"public.url"

@interface NSObject (ClkPasteboardWriting)
- (NSArray *) writableTypesForPasteboard: (id) pb;
- (NSUInteger) writingOptionsForType: (id) type pasteboard: (id) pb;
- (id) pasteboardPropertyListForType: (id) type;
+ (NSArray *) readableTypesForPasteboard: (id) pb;
+ (NSUInteger) readingOptionsForType: (id) type pasteboard: (id) pb;
- (id) initWithPasteboardPropertyList: (id) plist ofType: (id) type;
- (void) pasteboard: (id) pb item: (id) item provideDataForType: (id) type;
- (void) pasteboardFinishedWithDataProvider: (id) pb;
@end

/* alte und neue Namen desselben Typs */
NSString *ClkPasteType(NSString *t) {
    static NSDictionary *d;
    if (d == nil) d = [@{@"NSStringPboardType": T_TEXT, @"public.text": T_TEXT, @"public.plain-text": T_TEXT, @"public.utf16-plain-text": T_TEXT, @"NSRTFPboardType": @"public.rtf",
                         @"NeXT Rich Text Format v1.0 pasteboard type": @"public.rtf", @"NSRTFDPboardType": @"com.apple.flat-rtfd", @"NSPDFPboardType": @"com.adobe.pdf",
                         @"NSTIFFPboardType": @"public.tiff", @"NeXT TIFF v4.0 pasteboard type": @"public.tiff", @"Apple PNG pasteboard type": @"public.png",
                         @"Apple HTML pasteboard type": @"public.html", @"NSPasteboardTypeHTML": @"public.html", @"NSURLPboardType": T_URL, @"NSColorPboardType": @"com.apple.cocoa.pasteboard.color",
                         @"NSTabularTextPboardType": @"public.utf8-tab-separated-values-text", @"NSFontPboardType": @"com.apple.cocoa.pasteboard.character-formatting",
                         @"NSRulerPboardType": @"com.apple.cocoa.pasteboard.paragraph-formatting"} retain];
    return t ? (d[t] ?: t) : nil;
}
static NSData *clkData(id v) {
    if (v == nil || [v isKindOfClass: [NSData class]]) return v;
    if ([v isKindOfClass: [NSString class]]) return [v dataUsingEncoding: NSUTF8StringEncoding];
    return [NSPropertyListSerialization dataFromPropertyList: v format: NSPropertyListBinaryFormat_v1_0 errorDescription: NULL];
}
static id clkPlist(NSData *d) { return d ? [NSPropertyListSerialization propertyListFromData: d mutabilityOption: NSPropertyListImmutable format: NULL errorDescription: NULL] : nil; }
static NSString *clkString(NSData *d) { return d ? [[[NSString alloc] initWithData: d encoding: NSUTF8StringEncoding] autorelease] : nil; }

@interface NSPasteboardItem () {
    NSMutableArray *_clkTypes;
    NSMutableDictionary *_clkValues, *_clkProviders;
}
@end
@implementation NSPasteboardItem
- (id) init {
    if ((self = [super init])) { _clkTypes = [NSMutableArray new]; _clkValues = [NSMutableDictionary new]; _clkProviders = [NSMutableDictionary new]; }
    return self;
}
- (void) dealloc { [_clkTypes release]; [_clkValues release]; [_clkProviders release]; [super dealloc]; }
- (NSArray *) types { return [[_clkTypes copy] autorelease]; }
- (NSString *) clkHave: (NSString *) t {
    for (NSString *h in _clkTypes) if ([h isEqual: t] || [ClkPasteType(h) isEqual: ClkPasteType(t)]) return h;
    return nil;
}
- (NSString *) availableTypeFromArray: (NSArray *) types {
    for (NSString *t in types) if ([self clkHave: t]) return t;
    return nil;
}
- (BOOL) clkSet: (NSData *) d for: (NSString *) type {
    if (type == nil || d == nil) return NO;
    NSString *h = [self clkHave: type];
    if (h == nil) [_clkTypes addObject: h = type];
    _clkValues[h] = d;
    return YES;
}
- (BOOL) setData: (NSData *) d forType: (NSString *) t { return [self clkSet: d for: t]; }
- (BOOL) setString: (NSString *) s forType: (NSString *) t { return [self clkSet: clkData(s) for: t]; }
- (BOOL) setPropertyList: (id) p forType: (NSString *) t { return [self clkSet: clkData(p) for: t]; }
- (BOOL) setDataProvider: (id) provider forTypes: (NSArray *) types {
    for (NSString *t in types) {
        if (![self clkHave: t]) [_clkTypes addObject: t];
        if (provider) _clkProviders[[self clkHave: t]] = provider;
    }
    return YES;
}
- (NSData *) dataForType: (NSString *) t {
    NSString *h = [self clkHave: t];
    if (h == nil) return nil;
    if (_clkValues[h] == nil && _clkProviders[h]) {
        id p = [[_clkProviders[h] retain] autorelease];
        [_clkProviders removeObjectForKey: h];
        [p pasteboard: nil item: self provideDataForType: h];
    }
    return _clkValues[h];
}
- (NSString *) stringForType: (NSString *) t { return clkString([self dataForType: t]); }
- (id) propertyListForType: (NSString *) t { return clkPlist([self dataForType: t]); }
- (NSArray *) writableTypesForPasteboard: (id) pb { return [self types]; }
- (NSUInteger) writingOptionsForType: (id) t pasteboard: (id) pb { return 0; }
- (id) pasteboardPropertyListForType: (id) t { return [self dataForType: t]; }
+ (NSArray *) readableTypesForPasteboard: (id) pb { return @[]; }
@end

/* hält die geschriebenen Objekte und liefert die Daten erst auf Anfrage */
@interface ClkPasteOwner : NSObject <NSPasteboardTypeOwner> {
@public
    NSArray *_objects;
    NSInteger _count;
}
@end
@implementation ClkPasteOwner
- (void) dealloc { [_objects release]; [super dealloc]; }
- (NSArray *) files {
    NSMutableArray *a = [NSMutableArray array];
    for (id o in _objects) {
        NSURL *u = [o isKindOfClass: [NSURL class]] ? o : nil;
        if (u == nil && [o isKindOfClass: [NSPasteboardItem class]] && [o clkHave: T_FILE]) u = [NSURL URLWithString: [o stringForType: T_FILE]];
        if ([u isFileURL]) [a addObject: [u path]];
    }
    return a;
}
- (void) pasteboard: (NSPasteboard *) pb provideDataForType: (NSString *) type {
    if ([type isEqual: @"NSFilenamesPboardType"]) { [pb setPropertyList: [self files] forType: type]; return; }
    for (id o in _objects)
        for (NSString *t in [o writableTypesForPasteboard: pb])
            if ([ClkPasteType(t) isEqual: ClkPasteType(type)]) {
                NSData *d = clkData([o pasteboardPropertyListForType: t]);
                if (d) { [pb setData: d forType: type]; return; }
            }
}
- (void) pasteboardChangedOwner: (NSPasteboard *) pb {}
@end

static char ownerKey;
@implementation NSPasteboard (ClkItems)
+ (NSPasteboard *) pasteboardWithUniqueName {
    static int n;
    return [self pasteboardWithName: [NSString stringWithFormat: @"ClokeOS unique %d.%d", getpid(), ++n]];
}
- (BOOL) writeObjects: (NSArray *) objects {
    NSMutableArray *types = [NSMutableArray array], *seen = [NSMutableArray array], *all = [NSMutableArray array];
    ClkPasteOwner *old = objc_getAssociatedObject(self, &ownerKey);
    if (old && old->_count == [self changeCount] && [[self types] count]) [all addObjectsFromArray: old->_objects];
    [all addObjectsFromArray: objects];
    for (id o in all) {
        if (![o respondsToSelector: @selector(writableTypesForPasteboard:)]) return NO;
        for (NSString *t in [o writableTypesForPasteboard: self])
            if (![seen containsObject: ClkPasteType(t)]) { [seen addObject: ClkPasteType(t)]; [types addObject: t]; }
    }
    if ([types count] == 0) return NO;
    ClkPasteOwner *owner = [[ClkPasteOwner new] autorelease];
    owner->_objects = [all copy];
    if ([seen containsObject: T_FILE] && ![types containsObject: @"NSFilenamesPboardType"]) [types addObject: @"NSFilenamesPboardType"];
    objc_setAssociatedObject(self, &ownerKey, owner, OBJC_ASSOCIATION_RETAIN);
    [self declareTypes: types owner: owner];
    owner->_count = [self changeCount];
    return YES;
}
- (NSArray *) pasteboardItems {
    ClkPasteOwner *own = objc_getAssociatedObject(self, &ownerKey);
    NSMutableArray *a = [NSMutableArray array];
    if (own && own->_count == [self changeCount]) {
        for (id o in own->_objects) {
            NSPasteboardItem *i = o;
            if (![o isKindOfClass: [NSPasteboardItem class]]) {
                i = [[NSPasteboardItem new] autorelease];
                for (NSString *t in [o writableTypesForPasteboard: self]) [i setData: clkData([o pasteboardPropertyListForType: t]) forType: t];
            }
            [a addObject: i];
        }
        return a;
    }
    NSArray *types = [self types], *files = [types containsObject: @"NSFilenamesPboardType"] ? [self propertyListForType: @"NSFilenamesPboardType"] : nil;
    if ([files isKindOfClass: [NSArray class]] && [files count]) {
        for (NSString *p in files) {
            NSPasteboardItem *i = [[NSPasteboardItem new] autorelease];
            [i setString: [[NSURL fileURLWithPath: p] absoluteString] forType: T_FILE];
            [a addObject: i];
        }
        return a;
    }
    if ([types count] == 0) return a;
    NSPasteboardItem *i = [[NSPasteboardItem new] autorelease];
    for (NSString *t in types) [i setData: [self dataForType: t] forType: t];
    return [[i types] count] ? @[i] : a;
}
static NSArray *clkReadable(Class c, NSPasteboard *pb) {
    if (c == [NSString class]) return @[T_TEXT];
    if (c == [NSURL class]) return @[T_FILE, T_URL];
    if (c == [NSAttributedString class]) return @[@"public.rtf", T_TEXT];
    if (c == [NSImage class]) return @[@"public.tiff", @"public.png", @"public.jpeg", @"com.compuserve.gif", @"com.adobe.pdf"];
    return [c respondsToSelector: @selector(readableTypesForPasteboard:)] ? [c readableTypesForPasteboard: pb] : @[];
}
- (BOOL) canReadObjectForClasses: (NSArray *) classes options: (NSDictionary *) o {
    for (Class c in classes) {
        if (c == [NSPasteboardItem class]) return [[self types] count] > 0;
        if ([self availableTypeFromArray: clkReadable(c, self)]) return c != [NSURL class] || ![o[@"NSPasteboardURLReadingFileURLsOnlyKey"] boolValue] || [self availableTypeFromArray: @[T_FILE]];
    }
    return NO;
}
- (NSArray *) readObjectsForClasses: (NSArray *) classes options: (NSDictionary *) o {
    NSMutableArray *r = [NSMutableArray array];
    BOOL filesOnly = [o[@"NSPasteboardURLReadingFileURLsOnlyKey"] boolValue];
    for (NSPasteboardItem *item in [self pasteboardItems]) {
        id got = nil;
        for (Class c in classes) {
            if (c == [NSPasteboardItem class]) got = item;
            else for (NSString *t in clkReadable(c, self)) {
                if (![item availableTypeFromArray: @[t]]) continue;
                NSData *d = [item dataForType: t];
                if (d == nil) continue;
                if (c == [NSString class]) got = clkString(d);
                else if (c == [NSURL class]) got = (!filesOnly || [t isEqual: T_FILE]) ? [NSURL URLWithString: clkString(d) ?: @""] : nil;
                else if (c == [NSAttributedString class])
                    got = [t isEqual: T_TEXT] ? [[[NSAttributedString alloc] initWithString: clkString(d) ?: @""] autorelease] : [[[NSAttributedString alloc] initWithRTF: d documentAttributes: NULL] autorelease];
                else if (c == [NSImage class]) got = [[[NSImage alloc] initWithData: d] autorelease];
                else if ([c instancesRespondToSelector: @selector(initWithPasteboardPropertyList:ofType:)]) {
                    NSUInteger how = [c respondsToSelector: @selector(readingOptionsForType:pasteboard:)] ? [c readingOptionsForType: t pasteboard: self] : 0;
                    if (how & 4) got = [NSKeyedUnarchiver unarchiveObjectWithData: d];   /* NSPasteboardReadingAsKeyedArchive */
                    else got = [[[c alloc] initWithPasteboardPropertyList: how & 1 ? (id) clkString(d) : how & 2 ? clkPlist(d) : d ofType: t] autorelease];
                }
                if (got) break;
            }
            if (got) break;
        }
        if (got) [r addObject: got];
    }
    return r;
}
- (BOOL) canReadItemWithDataConformingToTypes: (NSArray *) types { return [self availableTypeFromArray: types] != nil; }
@end

@implementation NSString (ClkPaste)
- (NSArray *) writableTypesForPasteboard: (id) pb { return @[T_TEXT]; }
- (id) pasteboardPropertyListForType: (id) t { return self; }
+ (NSArray *) readableTypesForPasteboard: (id) pb { return @[T_TEXT]; }
@end
@implementation NSAttributedString (ClkPaste)
- (NSArray *) writableTypesForPasteboard: (id) pb { return @[@"public.rtf", T_TEXT]; }
- (id) pasteboardPropertyListForType: (id) t { return [t isEqual: T_TEXT] ? (id) [self string] : [self RTFFromRange: NSMakeRange(0, [self length]) documentAttributes: @{}]; }
+ (NSArray *) readableTypesForPasteboard: (id) pb { return clkReadable([NSAttributedString class], pb); }
@end
@implementation NSURL (ClkPaste)
- (NSArray *) writableTypesForPasteboard: (id) pb { return [self isFileURL] ? @[T_FILE, T_TEXT] : @[T_URL, T_TEXT]; }
- (id) pasteboardPropertyListForType: (id) t { return [t isEqual: T_TEXT] && [self isFileURL] ? [self path] : [self absoluteString]; }
+ (NSArray *) readableTypesForPasteboard: (id) pb { return @[T_FILE, T_URL]; }
+ (NSURL *) URLFromPasteboard: (NSPasteboard *) pb { return [[pb readObjectsForClasses: @[[NSURL class]] options: nil] firstObject]; }
- (void) writeToPasteboard: (NSPasteboard *) pb { [pb setString: [self absoluteString] forType: [self isFileURL] ? T_FILE : T_URL]; }
@end
@implementation NSImage (ClkPaste)
- (NSArray *) writableTypesForPasteboard: (id) pb { return @[@"public.tiff"]; }
- (id) pasteboardPropertyListForType: (id) t { return [self TIFFRepresentation]; }
+ (NSArray *) readableTypesForPasteboard: (id) pb { return clkReadable([NSImage class], pb); }
@end
@implementation NSColor (ClkPaste)
- (NSArray *) writableTypesForPasteboard: (id) pb { return @[@"com.apple.cocoa.pasteboard.color"]; }
- (id) pasteboardPropertyListForType: (id) t { return [NSKeyedArchiver archivedDataWithRootObject: self]; }
+ (NSArray *) readableTypesForPasteboard: (id) pb { return @[@"com.apple.cocoa.pasteboard.color"]; }
- (id) initWithPasteboardPropertyList: (id) d ofType: (id) t { [self release]; return [[NSKeyedUnarchiver unarchiveObjectWithData: d] retain]; }
@end

#pragma mark Ziehen

NSString *const NSDraggingImageComponentIconKey = @"icon";
NSString *const NSDraggingImageComponentLabelKey = @"label";

@interface NSDraggingImageComponent ()
@property(copy) NSString *key;
@property(retain) id contents;
@property NSRect frame;
@end
@implementation NSDraggingImageComponent
+ (id) draggingImageComponentWithKey: (NSString *) k { NSDraggingImageComponent *c = [[self new] autorelease]; c.key = k; return c; }
- (id) initWithKey: (NSString *) k { if ((self = [super init])) self.key = k; return self; }
- (void) dealloc { [_key release]; [_contents release]; [super dealloc]; }
@end

@interface NSDraggingItem ()
@property(retain) id item;
@property NSRect draggingFrame;
@property(copy) NSArray *(^imageComponentsProvider)(void);
@end
@implementation NSDraggingItem
- (id) initWithPasteboardWriter: (id) w { if ((self = [super init])) self.item = w; return self; }
- (void) dealloc { [_item release]; [_imageComponentsProvider release]; [super dealloc]; }
- (void) setDraggingFrame: (NSRect) f contents: (id) contents {
    self.draggingFrame = f;
    if (contents == nil) { self.imageComponentsProvider = nil; return; }
    NSDraggingImageComponent *c = [NSDraggingImageComponent draggingImageComponentWithKey: @"icon"];
    c.contents = contents;
    c.frame = NSMakeRect(0, 0, f.size.width, f.size.height);
    self.imageComponentsProvider = ^NSArray *{ return @[c]; };
}
- (NSArray *) imageComponents { return self.imageComponentsProvider ? self.imageComponentsProvider() : nil; }
@end

@interface NSDraggingSession : NSObject
@property(retain) NSArray *clkItems;
@property(retain) NSPasteboard *draggingPasteboard;
@property(assign) id clkSource;
@property NSPoint draggingLocation;
@property NSInteger draggingSequenceNumber, draggingFormation, draggingLeaderIndex;
@property BOOL animatesToStartingPositionsOnCancelOrFail;
@end
@implementation NSDraggingSession
- (void) dealloc { [_clkItems release]; [_draggingPasteboard release]; [super dealloc]; }
- (void) enumerateDraggingItemsWithOptions: (NSUInteger) o forView: (NSView *) v classes: (NSArray *) cl searchOptions: (NSDictionary *) so usingBlock: (void (^)(NSDraggingItem *, NSInteger, BOOL *)) b {
    BOOL stop = NO;
    NSInteger i = 0;
    for (NSDraggingItem *d in self.clkItems) { b(d, i++, &stop); if (stop) break; }
}
@end

NSDraggingSession *ClkDragSession;   /* läuft gerade; der Ziehverwalter des Backends meldet sich darüber bei der Quelle */

@implementation NSView (ClkDrag)
- (void) clkRunDrag: (NSArray *) a {
    NSDraggingSession *s = a[0];
    ClkDragSession = s;
    [[self window] dragImage: a[2] at: [a[3] pointValue] offset: NSZeroSize event: a[1] pasteboard: s.draggingPasteboard source: s.clkSource slideBack: s.animatesToStartingPositionsOnCancelOrFail];
    ClkDragSession = nil;
}
- (NSDraggingSession *) beginDraggingSessionWithItems: (NSArray *) items event: (NSEvent *) event source: (id) source {
    static NSInteger number;
    NSDraggingSession *s = [[NSDraggingSession new] autorelease];
    s.clkItems = items;
    s.clkSource = source;
    s.draggingSequenceNumber = ++number;
    s.animatesToStartingPositionsOnCancelOrFail = YES;
    s.draggingPasteboard = [NSPasteboard pasteboardWithName: @"Apple CFPasteboard drag"];
    s.draggingLocation = [[self window] convertBaseToScreen: [event locationInWindow]];
    [s.draggingPasteboard clearContents];
    NSMutableArray *w = [NSMutableArray array];
    NSRect all = NSZeroRect;
    for (NSDraggingItem *i in items) {
        if (i.item) [w addObject: i.item];
        all = NSUnionRect(all, i.draggingFrame);
    }
    [s.draggingPasteboard writeObjects: w];
    NSImage *image = nil;
    if (all.size.width >= 1 && all.size.height >= 1 && all.size.width < 4000 && all.size.height < 4000) {
        image = [[[NSImage alloc] initWithSize: all.size] autorelease];
        [image lockFocus];
        BOOL flip = [self isFlipped];
        for (NSDraggingItem *i in items)
            for (NSDraggingImageComponent *c in [i imageComponents]) {
                NSRect f = NSOffsetRect(c.frame, i.draggingFrame.origin.x - all.origin.x, i.draggingFrame.origin.y - all.origin.y);
                if (flip) f.origin.y = all.size.height - NSMaxY(f);
                id img = c.contents;
                if (img && ![img isKindOfClass: [NSImage class]]) img = [[[NSImage alloc] initWithCGImage: (CGImageRef) img size: f.size] autorelease];
                [(NSImage *) img drawInRect: f fromRect: NSZeroRect operation: NSCompositeSourceOver fraction: .8];
            }
        [image unlockFocus];
    }
    NSPoint at = [self convertPoint: [self isFlipped] ? NSMakePoint(NSMinX(all), NSMaxY(all)) : all.origin toView: nil];
    /* wie auf macOS kehrt der Aufruf sofort zurück, gezogen wird danach */
    [self performSelector: @selector(clkRunDrag:) withObject: @[s, event, image ?: [[NSImage new] autorelease], [NSValue valueWithPoint: at]] afterDelay: 0
                  inModes: @[NSDefaultRunLoopMode, NSEventTrackingRunLoopMode, NSModalPanelRunLoopMode]];
    return s;
}
@end

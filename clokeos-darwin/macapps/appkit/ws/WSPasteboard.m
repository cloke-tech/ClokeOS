/* Zwischenablage und Ziehen für das WindowServer-Backend. Die allgemeine Ablage geht über die Auswahl von Wayland (WindowServer/rpc.h) zu allen
 * anderen Programmen, die übrigen Ablagen gelten im Programm. Gezogen wird innerhalb des Programms in einer eigenen Mausschleife;
 * Dateien und Text aus anderen Programmen kommen über WS_EVENT_DRAG_* herein (ClkForeignDrag). */
#import <AppKit/AppKit.h>
#import <AppKit/NSDraggingManager.h>
#import "WSDisplay.h"
#import "WSWindow.h"
#import <WindowServer/message.h>
#import <WindowServer/rpc.h>
#include <pthread.h>
#include <unistd.h>

extern NSString *ClkPasteType(NSString *t);
#define T_TEXT @"public.utf8-plain-text"
#define T_FILE @"public.file-url"
#define T_FILES @"NSFilenamesPboardType"

static NSString *mimeFor(NSString *t) {
    static NSDictionary *d;
    if (d == nil) d = [@{T_TEXT: @"text/plain;charset=utf-8", @"public.html": @"text/html", @"public.rtf": @"text/rtf", @"public.png": @"image/png", @"public.jpeg": @"image/jpeg",
                         @"public.tiff": @"image/tiff", @"com.adobe.pdf": @"application/pdf", T_FILE: @"text/uri-list", T_FILES: @"text/uri-list", @"public.url": @"text/x-moz-url-data"} retain];
    return d[t] ?: t;
}
static NSString *typeFor(NSString *m) {
    static NSDictionary *d;
    if (d == nil) d = [@{@"text/plain;charset=utf-8": T_TEXT, @"text/plain": T_TEXT, @"UTF8_STRING": T_TEXT, @"text/html": @"public.html", @"text/rtf": @"public.rtf", @"image/png": @"public.png",
                         @"image/jpeg": @"public.jpeg", @"image/tiff": @"public.tiff", @"application/pdf": @"com.adobe.pdf", @"text/uri-list": T_FILE} retain];
    return d[m] ?: m;
}
static NSArray *takeMimes(char **list, int n) {
    NSMutableArray *a = [NSMutableArray array];
    for (int i = 0; i < n; i++) {
        if (list[i]) [a addObject: [NSString stringWithUTF8String: list[i]] ?: @""];
        free(list[i]);
    }
    if (n > 0) free(list);
    return a;
}

@interface WSPasteboard : NSPasteboard {
@public
    NSString *_wsName;
    NSMutableArray *_types;          /* Namen wie angemeldet */
    NSMutableDictionary *_values;    /* ClkPasteType(Name) → NSData */
    id _owner;
    NSInteger _change;
    BOOL _general, _pending, _foreign;    /* _foreign: Ablage eines Ziehens aus einem anderen Programm */
    unsigned _generation;
}
- (NSData *) dataForMime: (NSString *) mime;
@end
static WSPasteboard *general;
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;

static void sendSelection(const char *mime, int fd) {   /* Ereignisfaden von libWindowServer */
    @autoreleasepool {
        NSData *d = [general dataForMime: [NSString stringWithUTF8String: mime]];
        const char *p = [d bytes];
        size_t n = [d length];
        while (n > 0) {
            ssize_t w = write(fd, p, n);
            if (w <= 0) break;
            p += w;
            n -= w;
        }
    }
    close(fd);
}

@implementation WSPasteboard
- (id) initWithWSName: (NSString *) n {
    if ((self = [super init])) {
        _wsName = [n copy];
        _types = [NSMutableArray new];
        _values = [NSMutableDictionary new];
        _change = 1;
        _general = [n isEqual: NSGeneralPboard] || [n isEqual: @"Apple CFPasteboard general"];
        if (_general) { general = self; _generation = _windowServerSelectionGeneration(); }
    }
    return self;
}
- (NSPasteboardName) name { return _wsName; }
/* YES: die Auswahl gehört einem anderen Programm */
- (BOOL) outside {
    if (_foreign) return YES;
    if (!_general || _pending) return NO;
    BOOL ours = _windowServerSelectionIsOurs();
    unsigned g = _windowServerSelectionGeneration();
    if (g != _generation) {
        _generation = g;
        if (!ours) { _change++; [self forget]; }
    }
    return !ours;
}
- (void) forget {
    pthread_mutex_lock(&lock);
    [_types removeAllObjects];
    [_values removeAllObjects];
    pthread_mutex_unlock(&lock);
    [_owner release];
    _owner = nil;
}
- (NSInteger) changeCount { [self outside]; return _change; }
- (void) announce {
    if (!_pending) return;
    NSMutableArray *m = [NSMutableArray array];
    for (NSString *t in _types) {
        NSString *x = mimeFor(ClkPasteType(t));
        if (![m containsObject: x]) [m addObject: x];
        if ([ClkPasteType(t) isEqual: T_TEXT]) { if (![m containsObject: @"text/plain"]) [m addObject: @"text/plain"]; if (![m containsObject: @"UTF8_STRING"]) [m addObject: @"UTF8_STRING"]; }
    }
    if ([m count]) {
        const char *list[[m count]];
        for (NSUInteger i = 0; i < [m count]; i++) list[i] = [m[i] UTF8String];
        _windowServerSetSelection(list, (int) [m count], sendSelection);
        _generation = _windowServerSelectionGeneration();
    }
    _pending = NO;
}
- (void) announceSoon {
    if (!_general) return;
    _pending = YES;
    [NSObject cancelPreviousPerformRequestsWithTarget: self selector: @selector(announce) object: nil];
    [self performSelector: @selector(announce) withObject: nil afterDelay: 0 inModes: @[NSDefaultRunLoopMode, NSEventTrackingRunLoopMode, NSModalPanelRunLoopMode]];
}
- (NSInteger) clearContents {
    id old = [[_owner retain] autorelease];
    [self forget];
    if ([old respondsToSelector: @selector(pasteboardChangedOwner:)]) [old pasteboardChangedOwner: self];
    return ++_change;
}
- (NSInteger) declareTypes: (NSArray *) types owner: (id) owner {
    [self clearContents];
    return [self addTypes: types owner: owner];
}
- (NSInteger) addTypes: (NSArray *) types owner: (id) owner {
    pthread_mutex_lock(&lock);
    for (NSString *t in types) if (![_types containsObject: t]) [_types addObject: t];
    pthread_mutex_unlock(&lock);
    if (owner != _owner) { [_owner release]; _owner = [owner retain]; }
    [self announceSoon];
    return _change;
}
- (void) releaseGlobally {}
- (NSArray *) foreignMimes {
    char **list = NULL;
    uint32_t actions;
    int n = _foreign ? _windowServerCopyDragMimeTypes(&list, &actions) : _windowServerCopySelectionMimeTypes(&list);
    return n > 0 ? takeMimes(list, n) : @[];
}
- (NSArray *) types {
    NSArray *own;
    if ([self outside]) {
        NSMutableArray *a = [NSMutableArray array];
        for (NSString *m in [self foreignMimes]) if (![a containsObject: typeFor(m)]) [a addObject: typeFor(m)];
        own = a;
    } else own = _types;
    /* alte Namen mitnennen, danach fragen viele Programme */
    NSMutableArray *r = [[own mutableCopy] autorelease];
    static NSDictionary *legacy;
    if (legacy == nil) legacy = [@{T_TEXT: @"NSStringPboardType", @"public.rtf": @"NSRTFPboardType", @"public.tiff": @"NSTIFFPboardType", @"com.adobe.pdf": @"NSPDFPboardType",
                                   @"public.html": @"Apple HTML pasteboard type", @"public.png": @"Apple PNG pasteboard type", T_FILE: T_FILES} retain];
    for (NSString *t in own) {
        NSString *c = ClkPasteType(t), *l = legacy[c];
        if (![r containsObject: c]) [r addObject: c];
        if (l && ![r containsObject: l]) [r addObject: l];
    }
    return r;
}
- (NSString *) availableTypeFromArray: (NSArray *) types {
    NSMutableSet *have = [NSMutableSet set];
    for (NSString *t in [self types]) [have addObject: ClkPasteType(t)];
    for (NSString *t in types) if ([have containsObject: ClkPasteType(t)]) return t;
    return nil;
}
- (BOOL) setData: (NSData *) d forType: (NSString *) type {
    if (type == nil || [self outside] && _foreign) return NO;
    BOOL known = NO;
    pthread_mutex_lock(&lock);
    for (NSString *t in _types) known |= [ClkPasteType(t) isEqual: ClkPasteType(type)];
    if (!known) [_types addObject: type];
    if (d) _values[ClkPasteType(type)] = [[d copy] autorelease];
    pthread_mutex_unlock(&lock);
    if (!known) [self announceSoon];
    return YES;
}
- (NSData *) ownData: (NSString *) canon {
    pthread_mutex_lock(&lock);
    NSData *d = [[_values[canon] retain] autorelease];
    NSArray *names = [[_types copy] autorelease];
    pthread_mutex_unlock(&lock);
    if (d) return d;
    for (NSString *t in names)
        if ([ClkPasteType(t) isEqual: canon] && [_owner respondsToSelector: @selector(pasteboard:provideDataForType:)]) {
            [_owner pasteboard: self provideDataForType: t];
            pthread_mutex_lock(&lock);
            d = [[_values[canon] retain] autorelease];
            pthread_mutex_unlock(&lock);
            return d;
        }
    return nil;
}
static NSArray *pathsFromURIs(NSData *d) {
    NSMutableArray *a = [NSMutableArray array];
    for (NSString *l in [[[[NSString alloc] initWithData: d encoding: NSUTF8StringEncoding] autorelease] componentsSeparatedByCharactersInSet: [NSCharacterSet newlineCharacterSet]]) {
        NSURL *u = [l length] && ![l hasPrefix: @"#"] ? [NSURL URLWithString: l] : nil;
        if ([u isFileURL]) [a addObject: [u path]];
    }
    return a;
}
static NSData *plistData(id p) { return [NSPropertyListSerialization dataFromPropertyList: p format: NSPropertyListXMLFormat_v1_0 errorDescription: NULL]; }
- (NSData *) readForeign: (NSString *) mime {
    size_t n = 0;
    void *p = _foreign ? _windowServerReadDrag([mime UTF8String], &n) : _windowServerReadSelection([mime UTF8String], &n);
    return p ? [NSData dataWithBytesNoCopy: p length: n freeWhenDone: YES] : nil;
}
- (NSData *) dataForType: (NSString *) type {
    NSString *c = ClkPasteType(type);
    if ([self outside]) {
        NSArray *m = [self foreignMimes];
        if ([c isEqual: T_FILES] || [c isEqual: T_FILE]) {
            if (![m containsObject: @"text/uri-list"]) return nil;
            NSArray *paths = pathsFromURIs([self readForeign: @"text/uri-list"]);
            if ([paths count] == 0) return nil;
            return [c isEqual: T_FILES] ? plistData(paths) : [[[NSURL fileURLWithPath: paths[0]] absoluteString] dataUsingEncoding: NSUTF8StringEncoding];
        }
        for (NSString *x in m) if ([typeFor(x) isEqual: c]) return [self readForeign: x];
        return nil;
    }
    NSData *d = [self ownData: c];
    if (d == nil && [c isEqual: T_FILES] && (d = [self ownData: T_FILE])) return plistData(pathsFromURIs(d));
    if (d == nil && [c isEqual: T_FILE] && (d = [self ownData: T_FILES])) {
        NSArray *a = [NSPropertyListSerialization propertyListFromData: d mutabilityOption: 0 format: NULL errorDescription: NULL];
        return [a count] ? [[[NSURL fileURLWithPath: a[0]] absoluteString] dataUsingEncoding: NSUTF8StringEncoding] : nil;
    }
    return d;
}
/* vom Ereignisfaden: fehlende Daten holt der Hauptfaden beim Eigentümer */
- (NSData *) dataForMime: (NSString *) mime {
    NSString *c = typeFor(mime);
    __block NSData *d = nil;
    pthread_mutex_lock(&lock);
    d = [_values[c] retain];
    BOOL files = [_types containsObject: T_FILES];
    pthread_mutex_unlock(&lock);
    if ([c isEqual: T_FILE] && files) { [d release]; d = nil; }
    if (d == nil) dispatch_sync(dispatch_get_main_queue(), ^{
        if ([c isEqual: T_FILE] && files) {
            NSMutableString *s = [NSMutableString string];
            for (NSString *p in [self propertyListForType: T_FILES]) [s appendFormat: @"%@\r\n", [[NSURL fileURLWithPath: p] absoluteString]];
            d = [[s dataUsingEncoding: NSUTF8StringEncoding] retain];
        } else d = [[self ownData: c] retain];
    });
    return [d autorelease];
}
- (NSString *) stringForType: (NSString *) type {
    NSData *d = [self dataForType: type];
    if (d == nil) return nil;
    return [[[NSString alloc] initWithData: d encoding: NSUTF8StringEncoding] autorelease] ?: [[[NSString alloc] initWithData: d encoding: NSUnicodeStringEncoding] autorelease];
}
- (BOOL) setString: (NSString *) s forType: (NSString *) type { return [self setData: [s dataUsingEncoding: NSUTF8StringEncoding] forType: type]; }
- (id) propertyListForType: (NSString *) type {
    NSData *d = [self dataForType: type];
    return d ? [NSPropertyListSerialization propertyListFromData: d mutabilityOption: 0 format: NULL errorDescription: NULL] : nil;
}
@end

NSPasteboard *WSPasteboardNamed(NSString *name) {
    static NSMutableDictionary *all;
    if (all == nil) all = [NSMutableDictionary new];
    if (name == nil) return nil;
    if ([name isEqual: @"Apple CFPasteboard general"]) name = NSGeneralPboard;
    if ([name isEqual: @"Apple CFPasteboard drag"]) name = NSDragPboard;
    @synchronized(all) {
        WSPasteboard *p = all[name];
        if (p == nil) all[name] = p = [[[WSPasteboard alloc] initWithWSName: name] autorelease];
        return p;
    }
}

#pragma mark Ziehen

@interface NSObject (ClkDragging)
- (NSUInteger) draggingSession: (id) s sourceOperationMaskForDraggingContext: (NSInteger) c;
- (void) draggingSession: (id) s willBeginAtPoint: (NSPoint) p;
- (void) draggingSession: (id) s movedToPoint: (NSPoint) p;
- (void) draggingSession: (id) s endedAtPoint: (NSPoint) p operation: (NSUInteger) o;
- (NSUInteger) draggingSourceOperationMaskForLocal: (BOOL) l;
- (void) draggedImage: (id) i beganAt: (NSPoint) p;
- (void) draggedImage: (id) i movedTo: (NSPoint) p;
- (void) draggedImage: (id) i endedAt: (NSPoint) p operation: (NSUInteger) o;
- (void) setDraggingLocation: (NSPoint) p;
- (NSUInteger) draggingEntered: (id) i;
- (NSUInteger) draggingUpdated: (id) i;
- (void) draggingExited: (id) i;
- (void) draggingEnded: (id) i;
- (BOOL) prepareForDragOperation: (id) i;
- (BOOL) performDragOperation: (id) i;
- (void) concludeDragOperation: (id) i;
- (void) updateDraggingItemsForDrag: (id) i;
- (id) initWithPasteboardWriter: (id) w;
- (void) setDraggingFrame: (NSRect) r;
@end

extern id ClkDragSession;

@interface WSDragInfo : NSObject {
@public
    NSWindow *_window;
    NSPoint _location;
    NSUInteger _mask;
    id _source;
    NSImage *_image;
    NSPasteboard *_pasteboard;
    NSInteger _number;
    NSView *_target;
    NSUInteger _operation;
}
@property NSInteger draggingFormation, numberOfValidItemsForDrop, springLoadingHighlight;
@property BOOL animatesToDestination;
@end
@implementation WSDragInfo
- (NSWindow *) draggingDestinationWindow { return _window; }
- (NSUInteger) draggingSourceOperationMask { return _mask; }
- (NSPoint) draggingLocation { return _location; }
- (NSPoint) draggedImageLocation { return _location; }
- (NSImage *) draggedImage { return _image; }
- (NSPasteboard *) draggingPasteboard { return _pasteboard; }
- (id) draggingSource { return _source; }
- (NSInteger) draggingSequenceNumber { return _number; }
- (void) slideDraggedImageTo: (NSPoint) p {}
- (NSArray *) namesOfPromisedFilesDroppedAtDestination: (NSURL *) u { return nil; }
- (void) resetSpringLoading {}
- (void) enumerateDraggingItemsWithOptions: (NSUInteger) o forView: (NSView *) v classes: (NSArray *) classes searchOptions: (NSDictionary *) so
                                usingBlock: (void (^)(id, NSInteger, BOOL *)) b {
    BOOL stop = NO;
    NSInteger i = 0;
    for (id obj in [_pasteboard readObjectsForClasses: classes options: so]) {
        id d = [[[NSClassFromString(@"NSDraggingItem") alloc] initWithPasteboardWriter: obj] autorelease];
        [d setDraggingFrame: NSMakeRect(0, 0, 16, 16)];
        b(d, i++, &stop);
        if (stop) break;
    }
}
- (void) dealloc { [_target release]; [_image release]; [_pasteboard release]; [super dealloc]; }

/* Ansicht unter dem Zeiger, die einen der Typen annimmt */
- (NSView *) find {
    NSArray *types = [_pasteboard types];
    NSMutableSet *have = [NSMutableSet set];
    for (NSString *t in types) [have addObject: ClkPasteType(t)];
    NSView *top = [_window contentView];
    while ([top superview]) top = [top superview];
    NSView *v = [top hitTest: _location];
    for (; v; v = [v superview])
        for (NSString *t in [v registeredDraggedTypes])
            if ([have containsObject: ClkPasteType(t)]) return v;
    for (NSString *t in [_window respondsToSelector: @selector(_draggedTypes)] ? [_window performSelector: @selector(_draggedTypes)] : nil)
        if ([have containsObject: ClkPasteType(t)]) return (id) _window;
    return nil;
}
- (NSUInteger) move {
    NSView *t = _window ? [self find] : nil;
    if (t != _target) {
        if ([_target respondsToSelector: @selector(draggingExited:)]) [_target draggingExited: (id) self];
        [_target release];
        _target = [t retain];
        _operation = [t respondsToSelector: @selector(draggingEntered:)] ? [t draggingEntered: (id) self] : 0;
    } else if ([t respondsToSelector: @selector(draggingUpdated:)]) _operation = [t draggingUpdated: (id) self];
    return t ? _operation &= _mask : (_operation = 0);
}
- (NSUInteger) drop {
    NSUInteger done = 0;
    if (_target && _operation) {
        done = _operation;
        if ([_target respondsToSelector: @selector(prepareForDragOperation:)] && ![_target prepareForDragOperation: (id) self]) done = 0;
        if (done && !([_target respondsToSelector: @selector(performDragOperation:)] && [_target performDragOperation: (id) self])) done = 0;
        if (done && [_target respondsToSelector: @selector(concludeDragOperation:)]) [_target concludeDragOperation: (id) self];
    } else if ([_target respondsToSelector: @selector(draggingExited:)]) [_target draggingExited: (id) self];
    if ([_target respondsToSelector: @selector(draggingEnded:)]) [_target draggingEnded: (id) self];
    return done;
}
@end

@interface WSDragImageView : NSView {
@public
    NSImage *_image;
}
@end
@implementation WSDragImageView
- (void) drawRect: (NSRect) r {
    [[NSColor clearColor] set];
    NSRectFillUsingOperation([self bounds], NSCompositeCopy);
    [_image drawInRect: [self bounds] fromRect: NSZeroRect operation: NSCompositeSourceOver fraction: .75];
}
@end

@interface WSDraggingManager : NSDraggingManager {
    id _local;
}
@end
@implementation WSDraggingManager
- (void) registerWindow: (NSWindow *) window dragTypes: (NSArray *) types {}
- (void) unregisterWindow: (NSWindow *) window {}
- (id) localDraggingSource { return _local; }
static NSUInteger opFor(NSUInteger mask, NSUInteger mods) {
    if (mods & NSAlternateKeyMask) return mask & NSDragOperationCopy;
    return mask;
}
- (void) dragImage: (NSImage *) image at: (NSPoint) location offset: (NSSize) offset event: (NSEvent *) event pasteboard: (NSPasteboard *) pb source: (id) source slideBack: (BOOL) slide {
    static NSInteger number = 1000;
    NSWindow *from = [event window];
    if (from == nil) return;
    id session = ClkDragSession;
    NSUInteger mask = NSDragOperationEvery;
    if (session && [source respondsToSelector: @selector(draggingSession:sourceOperationMaskForDraggingContext:)])
        mask = [source draggingSession: session sourceOperationMaskForDraggingContext: 1];   /* innerhalb des Programms */
    else if ([source respondsToSelector: @selector(draggingSourceOperationMaskForLocal:)]) mask = [source draggingSourceOperationMaskForLocal: YES];
    WSDragInfo *info = [[WSDragInfo new] autorelease];
    info->_mask = mask;
    info->_source = _local = source;
    info->_image = [image retain];
    info->_pasteboard = [pb retain];
    info->_number = ++number;
    NSPoint mouse = [from convertBaseToScreen: [event locationInWindow]], origin = [from convertBaseToScreen: location];
    NSSize off = NSMakeSize(origin.x - mouse.x, origin.y - mouse.y), size = [image size];
    NSPanel *ghost = nil;
    if (size.width >= 1 && size.height >= 1) {
        ghost = [[NSPanel alloc] initWithContentRect: NSMakeRect(origin.x, origin.y, size.width, size.height) styleMask: NSBorderlessWindowMask backing: NSBackingStoreBuffered defer: NO];
        [ghost setReleasedWhenClosed: NO];
        [ghost setOpaque: NO];
        [ghost setBackgroundColor: [NSColor clearColor]];
        [ghost setIgnoresMouseEvents: YES];
        [ghost setLevel: NSPopUpMenuWindowLevel + 1];
        WSDragImageView *v = [[[WSDragImageView alloc] initWithFrame: NSMakeRect(0, 0, size.width, size.height)] autorelease];
        v->_image = image;
        [ghost setContentView: v];
        [ghost orderFront: nil];
    }
    if (session) { if ([source respondsToSelector: @selector(draggingSession:willBeginAtPoint:)]) [source draggingSession: session willBeginAtPoint: mouse]; }
    else if ([source respondsToSelector: @selector(draggedImage:beganAt:)]) [source draggedImage: image beganAt: origin];
    BOOL cancelled = NO;
    for (;;) {
        @autoreleasepool {
            NSEvent *e = [NSApp nextEventMatchingMask: NSLeftMouseUpMask | NSLeftMouseDraggedMask | NSRightMouseUpMask | NSRightMouseDraggedMask | NSKeyDownMask | NSFlagsChangedMask | NSPeriodicMask
                                            untilDate: [NSDate dateWithTimeIntervalSinceNow: .1] inMode: NSEventTrackingRunLoopMode dequeue: YES];
            if ([e type] == NSKeyDown) {
                if ([e keyCode] == 53) { cancelled = YES; break; }
                continue;
            }
            if (e && [e window]) mouse = [[e window] convertBaseToScreen: [e locationInWindow]];
            info->_mask = opFor(mask, e ? [e modifierFlags] : [NSEvent modifierFlags]);
            /* oberstes eigenes Fenster unter dem Zeiger; die Reihenfolge des Compositors kennt nur er, das Ausgangsfenster gilt zuerst als unten */
            NSWindow *hit = nil;
            for (NSWindow *w in [NSApp orderedWindows]) {
                if (w == ghost || ![w isVisible] || !NSPointInRect(mouse, [w frame])) continue;
                if (hit == nil || [w level] > [hit level]) hit = w;
            }
            info->_window = hit;
            info->_location = hit ? [hit convertScreenToBase: mouse] : NSZeroPoint;
            [ghost setFrameOrigin: NSMakePoint(mouse.x + off.width, mouse.y + off.height)];
            if (session) [session setDraggingLocation: mouse];
            [info move];
            if (session) { if ([source respondsToSelector: @selector(draggingSession:movedToPoint:)]) [source draggingSession: session movedToPoint: mouse]; }
            else if ([source respondsToSelector: @selector(draggedImage:movedTo:)]) [source draggedImage: image movedTo: NSMakePoint(mouse.x + off.width, mouse.y + off.height)];
            if ([e type] == NSLeftMouseUp || [e type] == NSRightMouseUp) break;
        }
    }
    [ghost orderOut: nil];
    [ghost release];
    if (cancelled) info->_operation = 0;
    NSUInteger done = [info drop];
    _local = nil;
    if (session) { if ([source respondsToSelector: @selector(draggingSession:endedAtPoint:operation:)]) [source draggingSession: session endedAtPoint: mouse operation: done]; }
    else if ([source respondsToSelector: @selector(draggedImage:endedAt:operation:)]) [source draggedImage: image endedAt: NSMakePoint(mouse.x + off.width, mouse.y + off.height) operation: done];
}
@end

NSDraggingManager *WSDragging(void) {
    static WSDraggingManager *m;
    if (m == nil) m = [WSDraggingManager new];
    return m;
}

/* Ziehen aus einem anderen Programm über unser Fenster; loc in Fensterkoordinaten */
void WSForeignDrag(int code, NSWindow *window, NSPoint loc) {
    static WSDragInfo *info;
    static NSInteger number = 500000;
    if (code == WS_EVENT_DRAG_ENTER || (info == nil && code == WS_EVENT_DRAG_MOTION)) {
        [info release];
        info = [WSDragInfo new];
        WSPasteboard *p = [[WSPasteboard alloc] initWithWSName: NSDragPboard];
        p->_foreign = YES;
        info->_pasteboard = p;
        info->_number = ++number;
    }
    if (info == nil) return;
    char **list = NULL;
    uint32_t actions = 1;
    takeMimes(list, 0);
    int n = _windowServerCopyDragMimeTypes(&list, &actions);
    NSArray *mimes = n > 0 ? takeMimes(list, n) : @[];
    info->_mask = NSDragOperationCopy | NSDragOperationGeneric | (actions & 2 ? NSDragOperationMove : 0);
    info->_window = code == WS_EVENT_DRAG_LEAVE ? nil : window;
    info->_location = loc;
    if (code != WS_EVENT_DRAG_DROP) {
        NSUInteger op = [info move];
        NSString *m = [mimes containsObject: @"text/uri-list"] ? @"text/uri-list" : [mimes firstObject];
        if (code != WS_EVENT_DRAG_LEAVE) _windowServerDragAccept(op ? [m UTF8String] : NULL, op ? 1 : 0, op ? 1 : 0);
        else { [info release]; info = nil; }
        return;
    }
    [info drop];
    _windowServerDragFinish();
    [info release];
    info = nil;
}

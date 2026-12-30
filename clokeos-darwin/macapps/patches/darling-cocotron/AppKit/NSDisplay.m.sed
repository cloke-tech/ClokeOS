# ClokeOS: Ereignisschlange wie bei Apple: nextEventMatchingMask: holt das erste passende Ereignis und lässt die übrigen liegen (Cocotron warf sie
# weg: Tasten während eines Mauszugs, mit postEvent: geschickte Nachrichten); übrig gebliebene Taktschläge und Zeigerbewegungen verfallen.
# postEvent: geht aus jedem Thread und weckt die wartende Schleife, auch aus einem Timer heraus. discardEventsMatchingMask: prüfte statt der
# Einträge das übergebene Ereignis.
s/^@implementation NSDisplay$/#import <pthread.h>\
static pthread_mutex_t clkQueueLock = PTHREAD_MUTEX_INITIALIZER;\
static CFRunLoopSourceRef clkQueueSource;\
static void clkQueueFired(void *info) {}\
static NSEvent *clkQueueTake(NSMutableArray *q, NSEventMask mask, BOOL take) {\
    NSEvent *hit = nil;\
    pthread_mutex_lock(\&clkQueueLock);\
    for (NSUInteger i = 0; i < [q count] \&\& !hit;) {\
        NSEvent *e = [q objectAtIndex: i];\
        NSEventMask m = NSEventMaskFromType([e type]);\
        if (m \& mask) {\
            hit = [[e retain] autorelease];\
            if (take)\
                [q removeObjectAtIndex: i];\
        } else if (m \& (NSPeriodicMask | NSMouseMovedMask))\
            [q removeObjectAtIndex: i];\
        else\
            i++;\
    }\
    pthread_mutex_unlock(\&clkQueueLock);\
    return hit;\
}\
\
&/
/^- \(NSEvent \*\) nextEventMatchingMask: \(NSEventMask\) mask$/,/^\}$/c\
- (NSEvent *) nextEventMatchingMask: (NSEventMask) mask\
                          untilDate: (NSDate *) untilDate\
                             inMode: (NSString *) mode\
                            dequeue: (BOOL) dequeue\
{\
    if (!clkQueueSource) {\
        CFRunLoopSourceContext c = {0};\
        c.perform = clkQueueFired;\
        clkQueueSource = CFRunLoopSourceCreate(NULL, 0, \&c);\
    }\
    CFRunLoopAddSource(CFRunLoopGetCurrent(), clkQueueSource, (CFStringRef) mode);\
    if (clkQueueTake(_eventQueue, mask, NO))\
        untilDate = [NSDate date];\
    [[NSRunLoop currentRunLoop] runMode: mode beforeDate: untilDate];\
    NSEvent *e = clkQueueTake(_eventQueue, mask, dequeue);\
    return e ? e : [[[NSEvent alloc] initWithType: NSAppKitSystem location: NSZeroPoint modifierFlags: 0 window: nil] autorelease];\
}
/^- \(void\) discardEventsMatchingMask: \(NSEventMask\) mask$/,/^\}$/c\
- (void) discardEventsMatchingMask: (NSEventMask) mask\
                       beforeEvent: (NSEvent *) event\
{\
    pthread_mutex_lock(\&clkQueueLock);\
    NSUInteger end = event ? [_eventQueue indexOfObjectIdenticalTo: event] : NSNotFound;\
    if (end == NSNotFound)\
        end = [_eventQueue count];\
    while (end-- > 0)\
        if (NSEventMaskFromType([(NSEvent *) [_eventQueue objectAtIndex: end] type]) \& mask)\
            [_eventQueue removeObjectAtIndex: end];\
    pthread_mutex_unlock(\&clkQueueLock);\
}
/^- \(void\) postEvent: \(NSEvent \*\) event atStart: \(BOOL\) atStart \{$/,/^\}$/c\
- (void) postEvent: (NSEvent *) event atStart: (BOOL) atStart {\
    if (!event)\
        return;\
    pthread_mutex_lock(\&clkQueueLock);\
    if (atStart)\
        [_eventQueue insertObject: event atIndex: 0];\
    else\
        [_eventQueue addObject: event];\
    pthread_mutex_unlock(\&clkQueueLock);\
    if (clkQueueSource) {\
        CFRunLoopSourceSignal(clkQueueSource);\
        CFRunLoopWakeUp(CFRunLoopGetMain());\
    }\
}

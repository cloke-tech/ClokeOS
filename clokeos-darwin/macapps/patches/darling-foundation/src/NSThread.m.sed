# ClokeOS: performSelector:onThread:…modes: legte je Modus eine eigene Quelle an, merkte sich aber nur die letzte. Nach dem Aufruf blieben die
# anderen signalisiert stehen und feuerten beim nächsten Wechsel des Modus (modaler Dialog) mit freigegebenem Auftrag: der Aufruf lief doppelt
# oder stürzte ab (Logic Pro nach dem Bounce: -[__NSGlobalBlock__ lock]). Jetzt eine Quelle für alle Modi, die den Auftrag hält, vor dem Aufruf
# ungültig wird und über ihre Ordnungszahl die Reihenfolge der Aufträge wahrt.
/^static void __NSThreadInfoPerformer\(void \*info\)$/,/^\}$/c\
static const void *clk_perform_retain(const void *info) { return [(id)info retain]; }\
static void clk_perform_release(const void *info) { [(id)info release]; }\
static void __NSThreadInfoPerformer(void *info)\
{\
    _NSThreadPerformInfo *performInfo = [(_NSThreadPerformInfo *)info retain];\
    @autoreleasepool {\
        NSThread *t = [NSThread currentThread];\
        CFRunLoopSourceRef source = performInfo->source;\
        performInfo->source = NULL;\
        if (source) CFRunLoopSourceInvalidate(source);\
        [performInfo->target performSelector:performInfo->selector withObject:performInfo->argument];\
        if (performInfo->waiter)\
        {\
            [performInfo->waiter lock];\
            *performInfo->signalled = YES;\
            [performInfo->waiter signal];\
            [performInfo->waiter unlock];\
        }\
        @synchronized(t) {\
            [t->_performers removeObjectIdenticalTo:performInfo];\
        }\
    }\
    [performInfo release];\
}
/^- \(void\)_nq:\(_NSThreadPerformInfo \*\)info$/,/^\}$/c\
- (void)_nq:(_NSThreadPerformInfo *)info\
{\
    static CFIndex clk_order;\
    @synchronized(self) {\
        [_performers addObject:info];\
    }\
    CFRunLoopRef rl = _CFRunLoopGet0(_thread);\
    CFRunLoopSourceContext ctx = {\
        .version = 0,\
        .info = info,\
        .retain = \&clk_perform_retain,\
        .release = \&clk_perform_release,\
        .perform = \&__NSThreadInfoPerformer,\
    };\
    CFRunLoopSourceRef source = CFRunLoopSourceCreate(kCFAllocatorDefault, __sync_add_and_fetch(\&clk_order, 1), \&ctx);\
    info->source = source;\
    for (NSString *mode in info->modes)\
    {\
        CFRunLoopAddSource(rl, source, (CFStringRef)mode);\
    }\
    CFRunLoopSourceSignal(source);\
    CFRunLoopWakeUp(rl);\
    CFRelease(source);\
}
s/^        if \(!signalled\)$/        while (!*(volatile BOOL *)\&signalled)/

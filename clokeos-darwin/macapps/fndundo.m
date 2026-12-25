/* NSUndoManager. Darlings Fassung kannte weder NSUndoManagerDidCloseUndoGroupNotification noch Blöcke, verwerfbare Schritte oder undoCount, und
 * NSDocument merkte dadurch nie, dass ein Dokument geändert wurde. Mitteilungen und Reihenfolge am Mac verglichen (Test und). */
#import <Foundation/Foundation.h>
#import <objc/runtime.h>

NSString *const NSUndoManagerCheckpointNotification = @"NSUndoManagerCheckpointNotification";
NSString *const NSUndoManagerDidOpenUndoGroupNotification = @"NSUndoManagerDidOpenUndoGroupNotification";
NSString *const NSUndoManagerWillCloseUndoGroupNotification = @"NSUndoManagerWillCloseUndoGroupNotification";
NSString *const NSUndoManagerDidCloseUndoGroupNotification = @"NSUndoManagerDidCloseUndoGroupNotification";
NSString *const NSUndoManagerWillUndoChangeNotification = @"NSUndoManagerWillUndoChangeNotification";
NSString *const NSUndoManagerDidUndoChangeNotification = @"NSUndoManagerDidUndoChangeNotification";
NSString *const NSUndoManagerWillRedoChangeNotification = @"NSUndoManagerWillRedoChangeNotification";
NSString *const NSUndoManagerDidRedoChangeNotification = @"NSUndoManagerDidRedoChangeNotification";
NSString *const NSUndoManagerGroupIsDiscardableKey = @"NSUndoManagerGroupIsDiscardableKey";
NSString *const NSDetailedErrorsKey = @"NSDetailedErrors"; // seit macOS 26 von Foundation ausgeführt (CoreData hat es weiterhin)

/* Ein Schritt: Nachricht, Block oder eine Gruppe von Schritten */
@interface _ClkUndoStep : NSObject {
@public
    id target;                    /* nicht gehalten */
    NSInvocation *invocation;
    void (^block)(id);
    NSMutableArray *steps;        /* Gruppe */
    _ClkUndoStep *parent;
    NSString *name;
    BOOL discardable;
}
@end
@implementation _ClkUndoStep
- (void) dealloc {
    [invocation release];
    [block release];
    [steps release];
    [name release];
    [super dealloc];
}
- (void) perform {
    if (steps) for (NSInteger i = (NSInteger) [steps count] - 1; i >= 0; i--) [[steps objectAtIndex: i] perform];
    else if (block) block(target);
    else [invocation invokeWithTarget: target];
}
- (void) dropTarget: (id) t {
    for (NSInteger i = (NSInteger) [steps count] - 1; i >= 0; i--) {
        _ClkUndoStep *s = [steps objectAtIndex: i];
        [s dropTarget: t];
        if (s->steps ? [s->steps count] == 0 : s->target == t) [steps removeObjectAtIndex: i];
    }
}
@end

/* prepareWithInvocationTarget: gibt wie bei Apple einen Stellvertreter zurück, damit auch Methoden aufgezeichnet werden, die NSObject schon kennt */
@interface _ClkUndoProxy : NSProxy {
@public
    NSUndoManager *manager;
    id target;
}
@end
@interface NSUndoManager (ClkPriv)
- (void) _clkRecord: (_ClkUndoStep *) s;
@end
@implementation _ClkUndoProxy
- (void) dealloc { [manager release]; [super dealloc]; }
- (NSMethodSignature *) methodSignatureForSelector: (SEL) s { return [target methodSignatureForSelector: s]; }
- (BOOL) respondsToSelector: (SEL) s { return [target respondsToSelector: s]; }
- (void) forwardInvocation: (NSInvocation *) inv {
    if (![manager isUndoRegistrationEnabled]) return;
    _ClkUndoStep *s = [_ClkUndoStep new];
    s->target = target;
    [inv setTarget: nil];
    [inv retainArguments];
    s->invocation = [inv retain];
    [manager _clkRecord: s];
    [s release];
}
@end

enum { Normal, Undoing, Redoing };
#define top ((_ClkUndoStep *) _currentGroup)
static const char kEvent;

@implementation NSUndoManager
- (void) _post: (NSString *) n { [[NSNotificationCenter defaultCenter] postNotificationName: n object: self]; }

- (instancetype) init {
    if ((self = [super init])) {
        _undoStack = [NSMutableArray new];
        _redoStack = [NSMutableArray new];
        _modes = [[NSArray alloc] initWithObjects: NSDefaultRunLoopMode, nil];
        _groupsByEvent = YES;
    }
    return self;
}
- (void) dealloc {
    [[NSRunLoop currentRunLoop] cancelPerformSelectorsWithTarget: self];
    [_undoStack release];
    [_redoStack release];
    [_modes release];
    [_actionName release];
    [super dealloc];
}

- (NSArray *) runLoopModes { return _modes; }
- (void) setRunLoopModes: (NSArray *) m {
    m = [m copy];
    [_modes release];
    _modes = m;
    if (objc_getAssociatedObject(self, &kEvent)) {
        [[NSRunLoop currentRunLoop] cancelPerformSelector: @selector(_endTopLevelGroupings) target: self argument: nil];
        [[NSRunLoop currentRunLoop] performSelector: @selector(_endTopLevelGroupings) target: self argument: nil order: NSUndoCloseGroupingRunLoopOrdering modes: _modes];
    }
}
- (NSUInteger) levelsOfUndo { return _levelsOfUndo; }
- (void) setLevelsOfUndo: (NSUInteger) n {
    _levelsOfUndo = n;
    if (n == 0) return;
    while ([_undoStack count] > n) [_undoStack removeObjectAtIndex: 0];
    while ([_redoStack count] > n) [_redoStack removeObjectAtIndex: 0];
}
- (BOOL) groupsByEvent { return _groupsByEvent; }
- (void) setGroupsByEvent: (BOOL) f { _groupsByEvent = f; }

- (BOOL) isUndoRegistrationEnabled { return _disableCount == 0; }
- (void) disableUndoRegistration { _disableCount++; }
- (void) enableUndoRegistration {
    if (_disableCount == 0) [NSException raise: NSInternalInconsistencyException format: @"enableUndoRegistration may only be invoked with matching call to disableUndoRegistration"];
    _disableCount--;
}

- (NSInteger) groupingLevel {
    NSInteger n = 0;
    for (_ClkUndoStep *g = top; g; g = g->parent) n++;
    return n;
}
- (void) _open {
    _ClkUndoStep *g = [_ClkUndoStep new];
    g->steps = [NSMutableArray new];
    g->parent = top;
    _currentGroup = g;
}
/* schließt die offene Gruppe und legt sie in ihre Obergruppe oder auf den passenden Stapel */
- (void) _shut {
    _ClkUndoStep *g = top;
    _currentGroup = g->parent;
    g->parent = nil;
    if (top) {
        if ([g->steps count]) [top->steps addObject: g];
        if (g->name && !top->name) top->name = [g->name copy];
    } else if ([g->steps count]) {
        NSMutableArray *st = _state == Undoing ? _redoStack : _undoStack;
        [st addObject: g];
        if (_levelsOfUndo && [st count] > (NSUInteger) _levelsOfUndo) [st removeObjectAtIndex: 0];
    }
    [g release];
}
- (void) _eventGroup {
    if (!_groupsByEvent || top || _state != Normal) return;
    [self _open];
    objc_setAssociatedObject(self, &kEvent, @YES, OBJC_ASSOCIATION_RETAIN);
    [[NSRunLoop currentRunLoop] performSelector: @selector(_endTopLevelGroupings) target: self argument: nil order: NSUndoCloseGroupingRunLoopOrdering modes: _modes];
    [self _post: NSUndoManagerDidOpenUndoGroupNotification];
}
- (void) _endTopLevelGroupings {
    objc_setAssociatedObject(self, &kEvent, nil, OBJC_ASSOCIATION_RETAIN);
    [[NSRunLoop currentRunLoop] cancelPerformSelector: @selector(_endTopLevelGroupings) target: self argument: nil];
    if (_state == Normal) while (top) [self endUndoGrouping];
}
- (void) beginUndoGrouping {
    [self _eventGroup];
    if (top) [self _post: NSUndoManagerCheckpointNotification];
    [self _open];
    if (_state == Normal) [self _post: NSUndoManagerDidOpenUndoGroupNotification];
}
- (void) endUndoGrouping {
    if (!top) [NSException raise: NSInternalInconsistencyException format: @"endUndoGrouping called with no matching begin"];
    [self _post: NSUndoManagerCheckpointNotification];
    if (_state != Normal) { [self _shut]; return; }
    NSDictionary *info = top->discardable ? @{ NSUndoManagerGroupIsDiscardableKey : @YES } : nil;
    [[NSNotificationCenter defaultCenter] postNotificationName: NSUndoManagerWillCloseUndoGroupNotification object: self];
    if (!top) return;
    BOOL d = top->discardable;
    [self _shut];
    if (d && top) top->discardable = YES;
    [[NSNotificationCenter defaultCenter] postNotificationName: NSUndoManagerDidCloseUndoGroupNotification object: self userInfo: info];
}

- (BOOL) canUndo { return [_undoStack count] > 0 || (top && [top->steps count]) || (top && top->parent); }
- (BOOL) canRedo {
    [self _post: NSUndoManagerCheckpointNotification];
    return [_redoStack count] > 0;
}
- (NSUInteger) undoCount { return [_undoStack count]; }
- (NSUInteger) redoCount { return [_redoStack count]; }
- (BOOL) isUndoing { return _state == Undoing; }
- (BOOL) isRedoing { return _state == Redoing; }

- (void) _run: (int) state from: (NSMutableArray *) st {
    _ClkUndoStep *g = [[st lastObject] retain];
    [st removeLastObject];
    void *outer = _currentGroup;
    _currentGroup = nil;
    _state = state;
    [self _open];
    if (g->name) top->name = [g->name copy];
    @try {
        [g perform];
    } @finally {
        while (top && top->parent) [self _shut];
        [self _post: NSUndoManagerCheckpointNotification];
        if (top) [self _shut];
        _state = Normal;
        _currentGroup = outer;
        [g release];
    }
}
- (void) undo {
    if ([self groupingLevel] == 1) [self _endTopLevelGroupings];
    [self _post: NSUndoManagerCheckpointNotification];
    if (top) [NSException raise: NSInternalInconsistencyException format: @"undo was called with too many nested undo groups"];
    [self undoNestedGroup];
}
- (void) undoNestedGroup {
    [self _post: NSUndoManagerCheckpointNotification];
    if (_state != Normal) [NSException raise: NSInternalInconsistencyException format: @"undo called while undoing or redoing"];
    NSMutableArray *st = top ? top->steps : _undoStack;
    if ([st count] == 0) return;
    [self _post: NSUndoManagerWillUndoChangeNotification];
    [self _run: Undoing from: st];
    [self _post: NSUndoManagerDidUndoChangeNotification];
}
- (void) redo {
    if (_state != Normal) [NSException raise: NSInternalInconsistencyException format: @"redo called while undoing or redoing"];
    [self _post: NSUndoManagerCheckpointNotification];
    if ([_redoStack count] == 0) return;
    [self _post: NSUndoManagerWillRedoChangeNotification];
    [self _run: Redoing from: _redoStack];
    [self _post: NSUndoManagerCheckpointNotification];
    [self _post: NSUndoManagerDidRedoChangeNotification];
}
- (void) clearRedoStackIfStateIsNormal { if (_state == Normal) [_redoStack removeAllObjects]; }

- (void) _clkRecord: (_ClkUndoStep *) s {
    if (_disableCount) return;
    [self _eventGroup];
    if (!top) [NSException raise: NSInternalInconsistencyException format: @"must begin a group before registering undo"];
    [self clearRedoStackIfStateIsNormal];
    [top->steps addObject: s];
}
- (void) registerUndoWithTarget: (id) t selector: (SEL) sel object: (id) o {
    if (_disableCount) return;
    if (t == nil) [NSException raise: NSInvalidArgumentException format: @"registerUndoWithTarget: target must not be nil"];
    NSInvocation *inv = [NSInvocation invocationWithMethodSignature: [NSMethodSignature signatureWithObjCTypes: "v@:@"]];
    [inv setSelector: sel];
    [inv setArgument: &o atIndex: 2];
    [inv retainArguments];
    _ClkUndoStep *s = [_ClkUndoStep new];
    s->target = t;
    s->invocation = [inv retain];
    [self _clkRecord: s];
    [s release];
}
- (void) registerUndoWithTarget: (id) t handler: (void (^)(id)) h {
    if (_disableCount) return;
    _ClkUndoStep *s = [_ClkUndoStep new];
    s->target = t;
    s->block = [h copy];
    [self _clkRecord: s];
    [s release];
}
- (id) prepareWithInvocationTarget: (id) t {
    _ClkUndoProxy *p = [_ClkUndoProxy alloc];
    p->manager = [self retain];
    p->target = t;
    return [p autorelease];
}

- (void) removeAllActions {
    [_undoStack removeAllObjects];
    [_redoStack removeAllObjects];
    while (top) {
        _ClkUndoStep *g = top;
        _currentGroup = g->parent;
        [g release];
    }
    if (_state == Normal) [self _endTopLevelGroupings];
}
- (void) removeAllActionsWithTarget: (id) t {
    NSMutableArray *a[2] = { _undoStack, _redoStack };
    for (int k = 0; k < 2; k++)
        for (NSInteger i = (NSInteger) [a[k] count] - 1; i >= 0; i--) {
            _ClkUndoStep *g = [a[k] objectAtIndex: i];
            [g dropTarget: t];
            if ([g->steps count] == 0) [a[k] removeObjectAtIndex: i];
        }
    for (_ClkUndoStep *g = top; g; g = g->parent) [g dropTarget: t];
}

- (void) setActionIsDiscardable: (BOOL) d { if (top) top->discardable = d; }
- (BOOL) undoActionIsDiscardable { _ClkUndoStep *g = [_undoStack lastObject]; return g && g->discardable; }
- (BOOL) redoActionIsDiscardable { _ClkUndoStep *g = [_redoStack lastObject]; return g && g->discardable; }

- (void) setActionName: (NSString *) n {
    _ClkUndoStep *g = top;
    while (g && g->parent) g = g->parent;
    if (g == nil && _state == Normal) g = [_undoStack lastObject];
    if (g == nil) return;
    n = [n copy];
    [g->name release];
    g->name = n;
}
- (NSString *) undoActionName {
    if (![self canUndo]) return @"";
    _ClkUndoStep *g = top;
    while (g && g->parent) g = g->parent;
    if (g == nil) g = [_undoStack lastObject];
    return g->name ? g->name : @"";
}
- (NSString *) redoActionName {
    _ClkUndoStep *g = [_redoStack lastObject];
    return g && g->name ? g->name : @"";
}
static NSString *titled(NSString *verb, NSString *name) {
    NSString *v = NSLocalizedStringFromTableInBundle(verb, nil, [NSBundle bundleForClass: [NSUndoManager class]], @"");
    return [name length] ? [NSString stringWithFormat: @"%@ %@", v, name] : v;
}
- (NSString *) undoMenuItemTitle { return [self undoMenuTitleForUndoActionName: [self undoActionName]]; }
- (NSString *) redoMenuItemTitle { return [self redoMenuTitleForUndoActionName: [self redoActionName]]; }
- (NSString *) undoMenuTitleForUndoActionName: (NSString *) n { return titled(@"Undo", n); }
- (NSString *) redoMenuTitleForUndoActionName: (NSString *) n { return titled(@"Redo", n); }
@end

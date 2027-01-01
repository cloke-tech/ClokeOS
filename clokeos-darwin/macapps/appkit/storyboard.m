/* Storyboards und Container-Controller. In Darlings AppKit sind NSStoryboard, NSSplitViewController und NSSplitViewItem Platzhalter,
 * NSViewController kennt weder viewDidLoad noch Unter-Controller. Erster Nutzer: Logic Pros Fenster "Neues Projekt".
 *
 * Aufbau eines .storyboardc (Info.plist: NSStoryboardDesignatedEntryPointIdentifier, NSViewControllerIdentifiersToNibNames):
 *   - je Szene eine Nib; ihr Besitzer bekommt über den Anschluss "sceneController" den Controller. Das Storyboard selbst steht als
 *     NSNibExternalObjectPlaceholder "NSStoryboardPlaceholder" darin
 *   - die Ansicht eines Controllers liegt in einer eigenen Nib (NSNibName). Was sie aus der Szene braucht ("UpstreamPlaceholder-1"),
 *     steht im Archiv des Controllers unter NSExternalObjectsTableForViewLoading
 *   - NSStoryboardSegueTemplates: Übergänge; NSStoryboardEmbedSegueTemplate wird mit dem Laden der Ansicht ausgelöst und setzt die
 *     Ansicht der Zielszene in seine containerView
 * Die Haken in NSViewController (_clk…) setzt patches/darling-cocotron/AppKit/NSViewController.m.sed. */
#import <AppKit/AppKit.h>
#import <AppKit/NSStoryboard.h>
#import <AppKit/NSSplitViewController.h>
#import <AppKit/NSSplitViewItem.h>
#import <Foundation/NSLayoutConstraint.h>
#import <objc/message.h>
#import <objc/runtime.h>

static id aget(id o, const void *k) { return objc_getAssociatedObject(o, k); }
static void aset(id o, const void *k, id v) { objc_setAssociatedObject(o, k, v, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }

@interface NSNibConnector (Clk)
- (id) source;
- (id) destination;
- (void) setSource: (id) v;
- (void) setDestination: (id) v;
@end
@interface NSObject (ClkStory)
- (NSArray *) connections;
- (void) setStoryboard: (id) s;
- (void) viewWillAppear;
- (void) viewDidAppear;
- (void) viewWillDisappear;
- (void) viewDidDisappear;
- (void) viewDidLoad;
- (NSArray *) childViewControllers;
- (void) addChildViewController: (id) c;
- (void) removeFromParentViewController;
- (void) prepareForSegue: (id) segue sender: (id) sender;
- (id) contentViewController;
- (void) setContentViewController: (id) vc;
- (void) setTranslatesAutoresizingMaskIntoConstraints: (BOOL) f;
- (NSArray *) arrangedSubviews;
@end

// --- Platzhalter in Nibs ---------------------------------------------------------------------------

static char k_phid;
@interface NSNibExternalObjectPlaceholder : NSObject
@end
@interface NSNibExternalObjectPlaceholder (Clk)
@end
@implementation NSNibExternalObjectPlaceholder (Clk)
- (instancetype) initWithCoder: (NSCoder *) c {
    if ((self = [self init])) aset(self, &k_phid, [c decodeObjectForKey: @"NSExternalObjectPlaceholderIdentifier"]);
    return self;
}
@end

/* vor dem Verbinden die Platzhalter durch die Objekte der Namenstabelle ersetzen */
static IMP o_build;
static void d_build(id self, SEL c, NSDictionary *names) {
    Class ph = [NSNibExternalObjectPlaceholder class];
    for (id con in [self connections]) {
        if (![con respondsToSelector: @selector(source)] || ![con respondsToSelector: @selector(setDestination:)]) continue;
        if ([con isKindOfClass: NSClassFromString(@"NSIBUserDefinedRuntimeAttributesConnector")]) continue;
        id s = [con source], d = [con destination];
        if (s && object_getClass(s) == ph) [con setSource: [names objectForKey: aget(s, &k_phid) ?: @""]];
        if (d && object_getClass(d) == ph) [con setDestination: [names objectForKey: aget(d, &k_phid) ?: @""]];
    }
    ((void (*)(id, SEL, id)) o_build)(self, c, names);
}

// --- Übergänge ---------------------------------------------------------------------------------------

@interface NSStoryboardSegue : NSObject {
    NSString *_identifier;
    id _source, _destination;
    void (^_handler)(void);
}
- (instancetype) initWithIdentifier: (NSString *) i source: (id) s destination: (id) d;
- (void) perform;
@end
@implementation NSStoryboardSegue
- (instancetype) initWithIdentifier: (NSString *) i source: (id) s destination: (id) d {
    if ((self = [super init])) { _identifier = [i copy]; _source = [s retain]; _destination = [d retain]; }
    return self;
}
+ (instancetype) segueWithIdentifier: (NSString *) i source: (id) s destination: (id) d performHandler: (void (^)(void)) h {
    NSStoryboardSegue *g = [[[self alloc] initWithIdentifier: i source: s destination: d] autorelease];
    g->_handler = [h copy];
    return g;
}
- (void) dealloc { [_identifier release]; [_source release]; [_destination release]; [_handler release]; [super dealloc]; }
- (NSString *) identifier { return _identifier; }
- (id) sourceController { return _source; }
- (id) destinationController { return _destination; }
- (void) perform { if (_handler) _handler(); }
@end

@interface NSStoryboardSegueTemplate : NSObject {
@public
    NSString *_identifier, *_dest, *_trigger;
    id _controller, _storyboard;   // nicht gehalten: beide leben länger
    NSView *_container;
}
@end
@implementation NSStoryboardSegueTemplate
- (instancetype) initWithCoder: (NSCoder *) c {
    if ((self = [super init])) {
        _identifier = [([c decodeObjectForKey: @"NSIdentifier"] ?: [c decodeObjectForKey: @"NSSegueIdentifier"]) copy];
        _dest = [[c decodeObjectForKey: @"NSDestinationControllerIdentifier"] copy];
        _trigger = [[c decodeObjectForKey: @"NSTrigger"] copy];
    }
    return self;
}
- (void) dealloc { [_identifier release]; [_dest release]; [_trigger release]; [_container release]; [super dealloc]; }
- (void) setController: (id) c { _controller = c; }
- (void) setStoryboard: (id) s { _storyboard = s; }
- (void) setContainerView: (NSView *) v { [v retain]; [_container release]; _container = v; }
- (void) show: (id) dest {   // ohne eigene Darstellung: als Fenster
    if ([dest isKindOfClass: [NSWindowController class]]) { [dest showWindow: nil]; return; }
    NSWindow *w = [[NSWindow alloc] initWithContentRect: [[dest view] frame] styleMask: NSTitledWindowMask | NSClosableWindowMask
                                                backing: NSBackingStoreBuffered defer: YES];
    [w setContentViewController: dest];
    [w center];
    [w makeKeyAndOrderFront: nil];
}
- (void) perform: (id) sender {
    id dest = [_storyboard instantiateControllerWithIdentifier: _dest];
    if (!dest) return;
    NSStoryboardSegue *g = [[[NSStoryboardSegue alloc] initWithIdentifier: _identifier source: _controller destination: dest] autorelease];
    [_controller prepareForSegue: g sender: sender];
    [self show: dest];
}
@end

@interface NSLayoutConstraint (ClkFactory)   // ohne diese Deklaration gingen Faktor und Abstand als int in die falschen Register
+ (instancetype) constraintWithItem: (id) v1 attribute: (NSInteger) a1 relatedBy: (NSInteger) rel toItem: (id) v2
                          attribute: (NSInteger) a2 multiplier: (double) m constant: (double) c;
@end

static void pin(NSView *v, NSView *in) {
    [v setFrame: [in bounds]];
    [v setTranslatesAutoresizingMaskIntoConstraints: NO];
    [in addSubview: v];
    static const int at[4] = {5, 6, 3, 4};   // leading, trailing, top, bottom
    for (int i = 0; i < 4; i++)
        [in addConstraint: [NSLayoutConstraint constraintWithItem: v attribute: at[i] relatedBy: 0 toItem: in attribute: at[i] multiplier: 1 constant: 0]];
}

@interface NSStoryboardEmbedSegueTemplate : NSStoryboardSegueTemplate
@end
@implementation NSStoryboardEmbedSegueTemplate
- (void) show: (id) dest {
    [_controller addChildViewController: dest];
    if (_container) pin([dest view], _container);
}
@end
@interface NSStoryboardShowSegueTemplate : NSStoryboardSegueTemplate
@end
@implementation NSStoryboardShowSegueTemplate
@end
@interface NSStoryboardModalSegueTemplate : NSStoryboardSegueTemplate
@end
@implementation NSStoryboardModalSegueTemplate
@end

// --- NSStoryboard ------------------------------------------------------------------------------------

@interface ClkSceneOwner : NSObject {
@public
    id _scene;
}
@end
@implementation ClkSceneOwner
- (void) setSceneController: (id) c { [c retain]; [_scene release]; _scene = c; }
- (void) dealloc { [_scene release]; [super dealloc]; }
@end

@implementation NSStoryboard {
    NSString *_path;
    NSDictionary *_info;
}
+ (instancetype) storyboardWithName: (NSString *) name bundle: (NSBundle *) bundle {
    NSString *p = [bundle ?: [NSBundle mainBundle] pathForResource: name ofType: @"storyboardc"];
    if (!p) { NSLog(@"NSStoryboard: %@ nicht gefunden", name); return nil; }
    NSStoryboard *s = [[self new] autorelease];
    s->_path = [p copy];
    s->_info = [[NSDictionary alloc] initWithContentsOfFile: [p stringByAppendingPathComponent: @"Info.plist"]];
    return s;
}
+ (instancetype) mainStoryboard {
    NSString *n = [[[NSBundle mainBundle] infoDictionary] objectForKey: @"NSMainStoryboardFile"];
    return n ? [self storyboardWithName: n bundle: nil] : nil;
}
- (void) dealloc { [_path release]; [_info release]; [super dealloc]; }
- (NSString *) _clkNibPath: (NSString *) name { return [_path stringByAppendingPathComponent: [name stringByAppendingPathExtension: @"nib"]]; }
- (id) instantiateControllerWithIdentifier: (NSString *) ident {
    NSString *nib = ident ? [[_info objectForKey: @"NSViewControllerIdentifiersToNibNames"] objectForKey: ident] : nil;
    if (!nib) { NSLog(@"NSStoryboard: keine Szene %@ in %@", ident, _path); return nil; }
    ClkSceneOwner *o = [[ClkSceneOwner new] autorelease];
    NSDictionary *names = [NSDictionary dictionaryWithObjectsAndKeys: o, NSNibOwner, self, @"NSStoryboardPlaceholder", nil];
    if (![NSBundle loadNibFile: [self _clkNibPath: nib] externalNameTable: names withZone: NULL]) return nil;
    id c = [[o->_scene retain] autorelease];
    if ([c isKindOfClass: [NSWindowController class]] && [c window]) [c windowDidLoad];
    return c;
}
- (id) instantiateControllerWithIdentifier: (NSString *) ident creator: (id) block { return [self instantiateControllerWithIdentifier: ident]; }
- (id) instantiateInitialController {
    return [self instantiateControllerWithIdentifier: [_info objectForKey: @"NSStoryboardDesignatedEntryPointIdentifier"]];
}
- (id) instantiateInitialControllerWithCreator: (id) block { return [self instantiateInitialController]; }
@end
@interface NSStoryboardControllerPlaceholder : NSObject
@end
@implementation NSStoryboardControllerPlaceholder
@end

// --- NSViewController --------------------------------------------------------------------------------

static char k_sb, k_segues, k_ext, k_children, k_parent, k_vc, k_size;

/* der Controller einer Ansicht (für layout.m und die Antwortkette); nicht gehalten */
id ClkControllerOfView(NSView *v) { return aget(v, &k_vc); }

@implementation NSViewController (ClkStoryboard)
- (void) _clkDecode: (NSCoder *) c {
    if (![c allowsKeyedCoding]) return;
    aset(self, &k_segues, [c decodeObjectForKey: @"NSStoryboardSegueTemplates"]);
    aset(self, &k_ext, [c decodeObjectForKey: @"NSExternalObjectsTableForViewLoading"]);
}
/* YES: die Ansicht kam aus dem Storyboard oder aus einer Nib mit dem Namen der Klasse */
- (BOOL) _clkLoadView {
    NSStoryboard *s = aget(self, &k_sb);
    NSString *name = [self nibName], *path = nil;
    if (s && name) {
        path = [s _clkNibPath: name];
        if (![[NSFileManager defaultManager] fileExistsAtPath: path]) path = nil;
    }
    if (!name) {
        /* Ohne Namen: eine Nib, die wie die Klasse heißt (Oberklassen zählen nicht), sonst eine leere Ansicht 500x500, die mitwächst (Test nvc).
         * Logic Pros Ultrabeat baut seine Oberfläche in so eine leere Ansicht. */
        Class k = [self class];
        if (k != [NSViewController class]) {
            NSString *n = [[NSStringFromClass(k) componentsSeparatedByString: @"."] lastObject];
            path = [[self nibBundle] pathForResource: n ofType: @"nib"] ?: [[NSBundle bundleForClass: k] pathForResource: n ofType: @"nib"];
        }
        if (!path) {
            NSView *v = [[NSView alloc] initWithFrame: NSMakeRect(0, 0, 500, 500)];
            [v setAutoresizingMask: NSViewWidthSizable | NSViewHeightSizable];
            [self setView: v];
            [v release];
            return YES;
        }
    }
    if (!path) return NO;
    NSMutableDictionary *names = [NSMutableDictionary dictionaryWithObject: self forKey: NSNibOwner];
    if (aget(self, &k_ext)) [names addEntriesFromDictionary: aget(self, &k_ext)];
    if (s) [names setObject: s forKey: @"NSStoryboardPlaceholder"];
    return [NSBundle loadNibFile: path externalNameTable: names withZone: NULL];
}
/* nach loadView: eingebettete Szenen, dann viewDidLoad (Reihenfolge wie bei Apple: prepareForSegue: zuerst) */
- (void) _clkViewLoaded {
    for (NSStoryboardSegueTemplate *t in aget(self, &k_segues))
        if ([t->_trigger isEqualToString: @"IBSegueTriggerViewDidLoad"]) [(id) t perform: self];
    [self viewDidLoad];
}
- (void) _clkViewChangedFrom: (NSView *) old to: (NSView *) v {
    if (old && aget(old, &k_vc) == self) {
        objc_setAssociatedObject(old, &k_vc, nil, OBJC_ASSOCIATION_ASSIGN);
        if ([old nextResponder] == self) [old setNextResponder: [old superview]];
    }
    if (v) objc_setAssociatedObject(v, &k_vc, self, OBJC_ASSOCIATION_ASSIGN);
}
- (BOOL) isViewLoaded { return _view != nil; }
- (NSView *) viewIfLoaded { return _view; }
- (void) viewDidLoad {}
- (void) viewWillAppear {}
- (void) viewDidAppear {}
- (void) viewWillDisappear {}
- (void) viewDidDisappear {}
- (NSStoryboard *) storyboard { return aget(self, &k_sb); }
- (void) setStoryboard: (NSStoryboard *) s { aset(self, &k_sb, s); }
- (void) loadViewIfNeeded { [self view]; }
- (NSArray *) childViewControllers { return [[aget(self, &k_children) copy] autorelease] ?: [NSArray array]; }
- (void) setChildViewControllers: (NSArray *) a {
    for (id c in [self childViewControllers]) [c removeFromParentViewController];
    for (id c in a) [self addChildViewController: c];
}
- (NSViewController *) parentViewController { return aget(self, &k_parent); }
- (void) insertChildViewController: (NSViewController *) c atIndex: (NSInteger) i {
    [c retain];
    if (aget(c, &k_parent)) [c removeFromParentViewController];
    NSMutableArray *a = aget(self, &k_children);
    if (!a) { a = [NSMutableArray array]; aset(self, &k_children, a); }
    [a insertObject: c atIndex: MIN((NSUInteger) MAX(i, 0), [a count])];
    objc_setAssociatedObject(c, &k_parent, self, OBJC_ASSOCIATION_ASSIGN);
    [c release];
}
- (void) addChildViewController: (NSViewController *) c { [self insertChildViewController: c atIndex: [aget(self, &k_children) count]]; }
- (void) removeChildViewControllerAtIndex: (NSInteger) i {
    NSMutableArray *a = aget(self, &k_children);
    if (i < 0 || i >= (NSInteger) [a count]) return;
    objc_setAssociatedObject([a objectAtIndex: i], &k_parent, nil, OBJC_ASSOCIATION_ASSIGN);
    [a removeObjectAtIndex: i];
}
- (void) removeFromParentViewController {
    NSViewController *p = aget(self, &k_parent);
    NSUInteger i = [aget(p, &k_children) indexOfObjectIdenticalTo: self];
    if (p && i != NSNotFound) [p removeChildViewControllerAtIndex: i];
}
- (NSSize) preferredContentSize { return [aget(self, &k_size) sizeValue]; }
- (void) setPreferredContentSize: (NSSize) s { aset(self, &k_size, [NSValue valueWithSize: s]); }
- (void) prepareForSegue: (id) segue sender: (id) sender {}
- (BOOL) shouldPerformSegueWithIdentifier: (NSString *) i sender: (id) sender { return YES; }
- (void) performSegueWithIdentifier: (NSString *) i sender: (id) sender {
    for (NSStoryboardSegueTemplate *t in aget(self, &k_segues))
        if ([t->_identifier isEqualToString: i]) { [(id) t perform: sender]; return; }
}
@end

/* viewWillAppear … viewDidDisappear (am Mac gemessen, compat-Test vca): jeder Controller, dessen Ansicht in einem sichtbaren Fenster liegt und nicht
 * verdeckt ist, bekommt sie, nicht nur der des Fensters. Einhängen in ein sichtbares Fenster: Will sofort (vor viewWillMoveToWindow:), Did im nächsten
 * Durchlauf der Ereignisschleife. Zeigen/Verstecken und Fenster vor/weg: beide sofort. */
static char k_appear;
static BOOL appears(NSViewController *vc) { return aget(vc, &k_appear) != nil; }
static void setAppears(NSViewController *vc, BOOL f) { objc_setAssociatedObject(vc, &k_appear, f ? (id) kCFBooleanTrue : nil, OBJC_ASSOCIATION_ASSIGN); }
@implementation NSViewController (ClkAppear)
- (void) _clkDidAppear { if (appears(self)) [self viewDidAppear]; }
@end
static void didAppearSoon(NSViewController *vc) {
    [vc performSelector: @selector(_clkDidAppear) withObject: nil afterDelay: 0
                inModes: [NSArray arrayWithObjects: NSRunLoopCommonModes, NSModalPanelRunLoopMode, NSEventTrackingRunLoopMode, nil]];
}
static void appearNow(NSViewController *vc, SEL s) {
    if (s == @selector(viewWillDisappear)) [NSObject cancelPreviousPerformRequestsWithTarget: vc selector: @selector(_clkDidAppear) object: nil];
    ((void (*)(id, SEL)) objc_msgSend)(vc, s);
}
/* alle Controller unter v, die noch nicht den Zustand in haben; versteckte Äste zählen nicht */
static void collect(NSView *v, BOOL in, BOOL top, NSMutableArray *a) {
    if (!top && [v isHidden]) return;
    NSViewController *vc = aget(v, &k_vc);
    if (vc && appears(vc) != in) [a addObject: vc];
    for (NSView *s in [v subviews]) collect(s, in, NO, a);
}
static void turnAll(NSArray *a, BOOL in, BOOL after) {
    if (!after) for (id vc in a) setAppears(vc, in);
    SEL s = after ? (in ? @selector(viewDidAppear) : @selector(viewDidDisappear)) : (in ? @selector(viewWillAppear) : @selector(viewWillDisappear));
    for (id vc in a) appearNow(vc, s);
}
static NSView *newSuper;   // Oberansicht, in die gerade eingehängt wird (_setWindow: kommt dort vor _setSuperview:)
static BOOL covered(NSView *v) {
    for (; v; v = [v superview]) if ([v isHidden]) return YES;
    return NO;
}
static IMP o_setwin, o_hide, o_insert;
static NSView *moving;     // wird innerhalb desselben Fensters umgehängt: verlässt es für niemanden
static void hideTell(NSView *v, BOOL f) {
    if ([v isHidden]) return;
    if (f) [v viewDidHide]; else [v viewDidUnhide];
    for (NSView *s in [v subviews]) hideTell(s, f);
}
static void turnNow(NSView *v, BOOL in) {
    NSMutableArray *a = [NSMutableArray array];
    collect(v, in, NO, a);
    turnAll(a, in, NO); turnAll(a, in, YES);
}
static void v_insert(NSView *self, SEL c, NSView *v, NSInteger i) {
    NSView *was = newSuper, *wasMoving = moving, *old = [v superview];
    if (old != self) {
        BOOL stay = old && [self window] && [v window] == [self window], c0 = old && covered(old), c1 = covered(self);
        if (c1 && !c0) { if (stay && [[self window] isVisible]) turnNow(v, NO); hideTell(v, YES); }
        newSuper = self; moving = stay ? v : nil;
        ((void (*)(id, SEL, id, NSInteger)) o_insert)(self, c, v, i);
        newSuper = was; moving = wasMoving;
        if (stay && c0 && !c1) { if ([[self window] isVisible]) turnNow(v, YES); hideTell(v, NO); }
        return;
    }
    ((void (*)(id, SEL, id, NSInteger)) o_insert)(self, c, v, i);
}
static void reenter(NSView *v, NSWindow *w) {
    [v viewWillMoveToWindow: w];
    for (NSView *s in [[[v subviews] copy] autorelease]) reenter(s, w);
    [v viewDidMoveToWindow];
}
/* Beim Einzug in ein Fenster meldet AppKit nach allen viewDidMoveToWindow von oben nach unten viewDidChangeBackingProperties (compat-Test
   lcs), auch bei Faktor 1; beim Umhängen im selben Fenster nicht. MAGUI zeichnet seine Skalen erst daraufhin. */
static void backing(NSView *v) {
    [v viewDidChangeBackingProperties];
    for (NSView *s in [[[v subviews] copy] autorelease]) backing(s);
}
/* Danach fragt AppKit jede Ebene, deren Faktor noch nicht der des Fensters ist, über ihren Delegate (layer:shouldInheritContentsScale:
   fromWindow:). Unser Faktor ist überall 1; gefragt wird deshalb jede Ebene einmal, wenn sie zum ersten Mal in ein Fenster kommt, wie auf
   einem Retina-Mac. Eigene Ebenen von Ansichten sind ausgenommen, die stellt AppKit selbst um. */
static void askLayers(CALayer *l, NSWindow *w) {
    static char k_asked;
    id d = [l delegate];
    if (d && ![d isKindOfClass: [NSView class]] && !objc_getAssociatedObject(l, &k_asked)) {
        objc_setAssociatedObject(l, &k_asked, (id) kCFBooleanTrue, OBJC_ASSOCIATION_ASSIGN);
        if ([d respondsToSelector: @selector(layer:shouldInheritContentsScale:fromWindow:)])
            [d layer: l shouldInheritContentsScale: [w backingScaleFactor] fromWindow: w];
    }
    for (CALayer *s in [[[l sublayers] copy] autorelease]) askLayers(s, w);
}
static void askViews(NSView *v, NSWindow *w) {
    if ([v layer]) askLayers([v layer], w);
    for (NSView *s in [[[v subviews] copy] autorelease]) askViews(s, w);
}
static void setwin(NSView *self, SEL c, NSWindow *w);
static void v_setwin(NSView *self, SEL c, NSWindow *w) {
    static int deep;
    BOOL enter = !deep && w && self != moving && [self window] != w;
    deep++; setwin(self, c, w); deep--;
    if (enter && [self window] == w) { backing(self); askViews(self, w); }
}
static void setwin(NSView *self, SEL c, NSWindow *w) {
    if (self == moving) { if (w) { moving = nil; reenter(self, w); } return; }
    NSViewController *vc = aget(self, &k_vc);
    if (!vc || [self window] == w) { ((void (*)(id, SEL, id)) o_setwin)(self, c, w); return; }
    [vc retain];
    BOOL out = appears(vc), in = w && [w isVisible] && !covered(self) && !([self superview] == nil && covered(newSuper));
    if (out) { setAppears(vc, NO); appearNow(vc, @selector(viewWillDisappear)); }
    if (in) { setAppears(vc, YES); appearNow(vc, @selector(viewWillAppear)); }
    ((void (*)(id, SEL, id)) o_setwin)(self, c, w);
    if (out) appearNow(vc, @selector(viewDidDisappear));
    if (in) didAppearSoon(vc);
    [vc release];
}
static void v_hide(NSView *self, SEL c, BOOL f) {
    BOOL turn = !!f != !![self isHidden] && !covered([self superview]);
    if (turn && [[self window] isVisible]) {
        NSMutableArray *a = [NSMutableArray array];
        collect(self, !f, YES, a);
        turnAll(a, !f, NO); turnAll(a, !f, YES);
    }
    ((void (*)(id, SEL, BOOL)) o_hide)(self, c, f);
    if (turn) for (NSView *s in [[[self subviews] copy] autorelease]) hideTell(s, f);
}

// --- NSWindow, NSWindowController ----------------------------------------------------------------------

static char k_cvc, k_wsb;
@implementation NSWindow (ClkStoryboard)
+ (instancetype) windowWithContentViewController: (NSViewController *) vc {
    NSWindow *w = [[[self alloc] initWithContentRect: [[vc view] frame]
                                           styleMask: NSTitledWindowMask | NSClosableWindowMask | NSMiniaturizableWindowMask | NSResizableWindowMask
                                             backing: NSBackingStoreBuffered defer: YES] autorelease];
    [w setContentViewController: vc];
    return w;
}
/* der Teil des Inhalts, den keine Titelleiste verdeckt (NSWindowStyleMaskFullSizeContentView = 1 << 15) */
- (NSRect) contentLayoutRect {
    NSRect r = [[self contentView] frame];
    if ([self styleMask] & (1 << 15)) r.size.height = MAX(0, r.size.height - 28);
    return r;
}
- (NSViewController *) contentViewController { return aget(self, &k_cvc); }
- (void) setContentViewController: (NSViewController *) vc {
    if (aget(self, &k_cvc) == vc) return;
    aset(self, &k_cvc, vc);
    if (!vc) return;
    NSView *v = [vc view];
    NSSize s = [v frame].size;
    [v setTranslatesAutoresizingMaskIntoConstraints: YES];
    [v setAutoresizingMask: NSViewWidthSizable | NSViewHeightSizable];
    if (s.width > 0 && s.height > 0) [self setContentSize: s];
    [self setContentView: v];
}
@end
static IMP o_order;
static void w_order(NSWindow *self, SEL c, NSInteger place, NSInteger rel) {
    BOOL in = place != NSWindowOut;
    NSMutableArray *a = nil;
    if (in != !![self isVisible]) {
        NSView *top = [self contentView];
        while ([top superview]) top = [top superview];
        a = [NSMutableArray array];
        if (top) collect(top, in, NO, a);
        turnAll(a, in, NO);
    }
    ((void (*)(id, SEL, NSInteger, NSInteger)) o_order)(self, c, place, rel);
    turnAll(a, in, YES);
}
@implementation NSWindowController (ClkStoryboard)
- (instancetype) initWithCoder: (NSCoder *) c {
    self = [self initWithWindow: nil];
    if (self && [c allowsKeyedCoding]) aset(self, &k_segues, [c decodeObjectForKey: @"NSStoryboardSegueTemplates"]);
    return self;
}
- (NSStoryboard *) storyboard { return aget(self, &k_wsb); }
- (void) setStoryboard: (NSStoryboard *) s { aset(self, &k_wsb, s); }
- (NSViewController *) contentViewController { return [[self window] contentViewController]; }
- (void) setContentViewController: (NSViewController *) vc { [[self window] setContentViewController: vc]; }
- (void) prepareForSegue: (id) segue sender: (id) sender {}
- (BOOL) shouldPerformSegueWithIdentifier: (NSString *) i sender: (id) sender { return YES; }
- (void) performSegueWithIdentifier: (NSString *) i sender: (id) sender {
    for (NSStoryboardSegueTemplate *t in aget(self, &k_segues))
        if ([t->_identifier isEqualToString: i]) { [(id) t perform: sender]; return; }
}
@end

// --- NSSplitViewItem, NSSplitViewController --------------------------------------------------------------

@interface NSSplitViewController (Clk)
- (void) _clkItemChanged: (NSSplitViewItem *) i;
@end

@implementation NSSplitViewItem {
@public
    NSViewController *_vc;
    NSSplitViewController *_owner;   // nicht gehalten
    BOOL _collapsed, _canCollapse;
    float _holding;
    CGFloat _min, _max, _preferred, _saved;
    NSInteger _behavior;
}
- (instancetype) init {
    if ((self = [super init])) { _holding = 250; _min = _max = _preferred = -1; }
    return self;
}
+ (instancetype) splitViewItemWithViewController: (NSViewController *) vc {
    NSSplitViewItem *i = [[self new] autorelease];
    i->_vc = [vc retain];
    return i;
}
+ (instancetype) sidebarWithViewController: (NSViewController *) vc {
    NSSplitViewItem *i = [self splitViewItemWithViewController: vc];
    i->_behavior = 1; i->_canCollapse = YES; i->_holding = 260;
    return i;
}
+ (instancetype) contentListWithViewController: (NSViewController *) vc {
    NSSplitViewItem *i = [self splitViewItemWithViewController: vc];
    i->_behavior = 2; i->_holding = 255;
    return i;
}
+ (instancetype) inspectorWithViewController: (NSViewController *) vc {
    NSSplitViewItem *i = [self sidebarWithViewController: vc];
    i->_behavior = 3;
    return i;
}
- (instancetype) initWithCoder: (NSCoder *) c {
    if ((self = [self init]) && [c allowsKeyedCoding]) {
        _behavior = [c decodeIntegerForKey: @"NSSplitViewItemBehavior"];
        _vc = [[c decodeObjectForKey: @"NSSplitViewItemViewController"] retain];
    }
    return self;
}
- (void) encodeWithCoder: (NSCoder *) c {
    [c encodeInteger: _behavior forKey: @"NSSplitViewItemBehavior"];
    [c encodeConditionalObject: _vc forKey: @"NSSplitViewItemViewController"];
}
- (void) dealloc { [_vc release]; [super dealloc]; }
- (NSViewController *) viewController { return _vc; }
- (void) setViewController: (NSViewController *) vc { [vc retain]; [_vc release]; _vc = vc; }
- (NSInteger) behavior { return _behavior; }
- (BOOL) isCollapsed { return _collapsed; }
- (void) setCollapsed: (BOOL) f {
    if (_collapsed == f) return;
    _collapsed = f;
    [_owner _clkItemChanged: self];
}
- (BOOL) canCollapse { return _canCollapse; }
- (void) setCanCollapse: (BOOL) f { _canCollapse = f; }
- (float) holdingPriority { return _holding; }
- (void) setHoldingPriority: (float) p { _holding = p; }
- (CGFloat) minimumThickness { return _min; }
- (void) setMinimumThickness: (CGFloat) t { _min = t; }
- (CGFloat) maximumThickness { return _max; }
- (void) setMaximumThickness: (CGFloat) t { _max = t; }
- (CGFloat) automaticMaximumThickness { return _max; }
- (void) setAutomaticMaximumThickness: (CGFloat) t { _max = t; }
- (CGFloat) preferredThicknessFraction { return _preferred; }
- (void) setPreferredThicknessFraction: (CGFloat) t { _preferred = t; }
- (id) animator { return self; }
@end

@implementation NSSplitViewController {
    NSSplitView *_split;
    NSMutableArray *_items;
    BOOL _filled;
}
- (void) dealloc {
    [_split setDelegate: nil];
    for (NSSplitViewItem *i in _items) i->_owner = nil;
    [_items release]; [_split release];
    [super dealloc];
}
- (NSSplitView *) splitView {
    if (!_split) {
        _split = [[NSSplitView alloc] initWithFrame: NSMakeRect(0, 0, 500, 300)];
        [_split setVertical: YES];
        [_split setDividerStyle: 2];   // dünn
        [_split setDelegate: (id) self];
    }
    return _split;
}
- (void) setSplitView: (NSSplitView *) v {
    [v retain]; [_split release]; _split = v;
    [_split setDelegate: (id) self];
}
- (NSArray *) splitViewItems { return [[_items copy] autorelease] ?: [NSArray array]; }
- (void) _clkPlace: (NSSplitViewItem *) i at: (NSUInteger) n {
    NSView *v = [i->_vc view];
    [v setTranslatesAutoresizingMaskIntoConstraints: YES];
    [v setAutoresizingMask: NSViewWidthSizable | NSViewHeightSizable];
    NSArray *subs = [_split subviews];
    if (n < [subs count]) [_split addSubview: v positioned: NSWindowBelow relativeTo: [subs objectAtIndex: n]];
    else [_split addSubview: v];
    [v setHidden: i->_collapsed];
}
- (void) insertSplitViewItem: (NSSplitViewItem *) i atIndex: (NSInteger) n {
    if (!_items) _items = [NSMutableArray new];
    n = MIN(MAX(n, 0), (NSInteger) [_items count]);
    [_items insertObject: i atIndex: n];
    i->_owner = self;
    if (i->_vc) [self addChildViewController: i->_vc];
    if (_filled) { [self _clkPlace: i at: n]; [self _clkDistribute: YES]; }
}
- (void) addSplitViewItem: (NSSplitViewItem *) i { [self insertSplitViewItem: i atIndex: [_items count]]; }
- (void) removeSplitViewItem: (NSSplitViewItem *) i {
    if (![_items containsObject: i]) return;
    if (_filled) [[i->_vc view] removeFromSuperview];
    [i->_vc removeFromParentViewController];
    i->_owner = nil;
    [_items removeObject: i];
    if (_filled) [self _clkDistribute: NO];
}
- (void) setSplitViewItems: (NSArray *) a {
    for (NSSplitViewItem *i in [self splitViewItems]) [self removeSplitViewItem: i];
    for (NSSplitViewItem *i in a) [self addSplitViewItem: i];
}
- (NSSplitViewItem *) splitViewItemForViewController: (NSViewController *) vc {
    for (NSSplitViewItem *i in _items) if (i->_vc == vc) return i;
    return nil;
}
- (void) loadView {
    NSSplitView *s = [self splitView];
    [self setView: s];
    _filled = YES;
    for (NSUInteger n = 0; n < [_items count]; n++) [self _clkPlace: [_items objectAtIndex: n] at: n];
    [self _clkDistribute: YES];
}
- (CGFloat) _clkClamp: (CGFloat) w item: (NSSplitViewItem *) i {
    if (i->_max > 0) w = MIN(w, i->_max);
    if (i->_min > 0) w = MAX(w, i->_min);
    return MAX(w, 0);
}
/* Alle Teile behalten ihre Dicke, der mit der kleinsten holdingPriority nimmt den Rest (bei Gleichstand der letzte) */
- (void) _clkDistribute: (BOOL) fresh {
    BOOL vert = [_split isVertical];
    NSRect b = [_split bounds];
    CGFloat total = vert ? b.size.width : b.size.height, div = [_split dividerThickness];
    NSMutableArray *vis = [NSMutableArray array];
    for (NSSplitViewItem *i in _items) if (!i->_collapsed) [vis addObject: i];
    if (![vis count] || total <= 0) return;
    NSSplitViewItem *flex = nil;
    for (NSSplitViewItem *i in vis) if (!flex || i->_holding <= flex->_holding) flex = i;
    CGFloat rest = total - div * ([vis count] - 1), w[64];
    NSUInteger n = 0;
    for (NSSplitViewItem *i in vis) {
        if (n >= 64) return;
        NSSize s = [[i->_vc view] frame].size;
        w[n] = i == flex ? 0 : [self _clkClamp: vert ? s.width : s.height item: i];
        if (w[n] > total) w[n] = total / 2;
        rest -= w[n++];
    }
    CGFloat pos = 0;
    n = 0;
    for (NSSplitViewItem *i in vis) {
        CGFloat t = i == flex ? MAX(rest, 0) : w[n];
        [[i->_vc view] setFrame: vert ? NSMakeRect(pos, 0, t, b.size.height) : NSMakeRect(0, pos, b.size.width, t)];
        pos += t + div;
        n++;
    }
    [_split setNeedsDisplay: YES];
}
- (void) _clkItemChanged: (NSSplitViewItem *) i {
    if (!_filled) return;
    [[i->_vc view] setHidden: i->_collapsed];
    [self _clkDistribute: NO];
}
- (void) toggleSidebar: (id) sender {
    for (NSSplitViewItem *i in _items) if (i->_behavior == 1) { [i setCollapsed: !i->_collapsed]; return; }
}
- (void) splitView: (NSSplitView *) v resizeSubviewsWithOldSize: (NSSize) old { [self _clkDistribute: NO]; }
- (NSSplitViewItem *) _clkItemOfView: (NSView *) v {
    for (NSSplitViewItem *i in _items) if ([i->_vc isViewLoaded] && [i->_vc view] == v) return i;
    return nil;
}
- (BOOL) splitView: (NSSplitView *) v canCollapseSubview: (NSView *) s {
    NSSplitViewItem *i = [self _clkItemOfView: s];
    return i && i->_canCollapse;
}
- (BOOL) splitView: (NSSplitView *) v shouldCollapseSubview: (NSView *) s forDoubleClickOnDividerAtIndex: (NSInteger) n { return NO; }
- (BOOL) splitView: (NSSplitView *) v shouldHideDividerAtIndex: (NSInteger) n { return NO; }
- (NSRect) splitView: (NSSplitView *) v effectiveRect: (NSRect) r forDrawnRect: (NSRect) d ofDividerAtIndex: (NSInteger) n { return r; }
- (NSRect) splitView: (NSSplitView *) v additionalEffectiveRectOfDividerAtIndex: (NSInteger) n { return NSZeroRect; }
@end

// --- Einhängen -----------------------------------------------------------------------------------------

/* Ansicht -> Controller -> Oberansicht, wie bei Apple seit 10.10 */
static IMP o_setsuper;
static void v_setsuper(NSView *self, SEL c, NSView *sup) {
    ((void (*)(id, SEL, id)) o_setsuper)(self, c, sup);
    NSViewController *vc = aget(self, &k_vc);
    if (!vc) return;
    [vc setNextResponder: sup];
    [self setNextResponder: vc];
}
__attribute__((constructor)) static void clk_story_init(void) {
    Method m = class_getInstanceMethod(NSClassFromString(@"NSIBObjectData"), sel_registerName("buildConnectionsWithNameTable:"));
    if (m) o_build = method_setImplementation(m, (IMP) d_build);
    m = class_getInstanceMethod([NSWindow class], @selector(orderWindow:relativeTo:));
    if (m) o_order = method_setImplementation(m, (IMP) w_order);
    m = class_getInstanceMethod([NSView class], sel_registerName("_setSuperview:"));
    if (m) o_setsuper = method_setImplementation(m, (IMP) v_setsuper);
    if ((m = class_getInstanceMethod([NSView class], sel_registerName("_setWindow:")))) o_setwin = method_setImplementation(m, (IMP) v_setwin);
    if ((m = class_getInstanceMethod([NSView class], @selector(setHidden:)))) o_hide = method_setImplementation(m, (IMP) v_hide);
    if ((m = class_getInstanceMethod([NSView class], sel_registerName("_insertSubview:atIndex:")))) o_insert = method_setImplementation(m, (IMP) v_insert);
}

/* NSCollectionView mit Datenquelle, NSCollectionViewItem, NSCollectionViewLayout und NSCollectionViewFlowLayout. Darlings Fassungen sind
 * Platzhalter. Erster Nutzer: das Vorlagenraster in Logic Pros Fenster "Neues Projekt".
 *
 * Die Rasteransicht legt sich selbst aus (-layout): Breite wie der Ausschnitt der Rollansicht, Höhe nach dem Layoutobjekt. Einträge entstehen erst,
 * wenn sie in den sichtbaren Bereich kommen, und bleiben dann bis zum nächsten reloadData. Einfügen, Löschen und Verschieben laden neu,
 * Animationen gibt es nicht. Die alte Fassung mit content/itemPrototype läuft über dasselbe Layout. */
#import <AppKit/AppKit.h>
#import <AppKit/NSCollectionView.h>
#import <AppKit/NSCollectionViewItem.h>
#import <AppKit/NSCollectionViewLayout.h>
#import <AppKit/NSCollectionViewFlowLayout.h>
#import <AppKit/NSCollectionViewLayoutAttributes.h>
#import <AppKit/NSCollectionViewLayoutInvalidationContext.h>
#import <objc/runtime.h>

NSString *const NSCollectionElementKindSectionHeader = @"UICollectionElementKindSectionHeader";
NSString *const NSCollectionElementKindSectionFooter = @"UICollectionElementKindSectionFooter";
NSCollectionViewSupplementaryElementKind const NSCollectionElementKindInterItemGapIndicator = @"NSCollectionElementKindInterItemGapIndicator";

@interface NSIndexPath (ClkCollection)
+ (instancetype) indexPathForItem: (NSInteger) i inSection: (NSInteger) s;
- (NSInteger) item;
- (NSInteger) section;
@end
@implementation NSIndexPath (ClkCollection)
+ (instancetype) indexPathForItem: (NSInteger) i inSection: (NSInteger) s {
    NSUInteger x[2] = {s, i};
    return [self indexPathWithIndexes: x length: 2];
}
- (NSInteger) item { return [self length] > 1 ? [self indexAtPosition: 1] : NSNotFound; }
- (NSInteger) section { return [self length] > 0 ? [self indexAtPosition: 0] : NSNotFound; }
@end

@interface NSObject (ClkCollectionProtocols)
- (NSInteger) numberOfSectionsInCollectionView: (id) v;
- (NSInteger) collectionView: (id) v numberOfItemsInSection: (NSInteger) s;
- (id) collectionView: (id) v itemForRepresentedObjectAtIndexPath: (id) p;
- (NSView *) collectionView: (id) v viewForSupplementaryElementOfKind: (id) k atIndexPath: (id) p;
- (void) collectionView: (id) v willDisplayItem: (id) i forRepresentedObjectAtIndexPath: (id) p;
- (void) collectionView: (id) v willDisplaySupplementaryView: (id) w forElementKind: (id) k atIndexPath: (id) p;
- (NSSet *) collectionView: (id) v shouldSelectItemsAtIndexPaths: (NSSet *) s;
- (NSSet *) collectionView: (id) v shouldDeselectItemsAtIndexPaths: (NSSet *) s;
- (void) collectionView: (id) v didSelectItemsAtIndexPaths: (NSSet *) s;
- (void) collectionView: (id) v didDeselectItemsAtIndexPaths: (NSSet *) s;
- (NSSize) collectionView: (id) v layout: (id) l sizeForItemAtIndexPath: (id) p;
- (NSEdgeInsets) collectionView: (id) v layout: (id) l insetForSectionAtIndex: (NSInteger) s;
- (CGFloat) collectionView: (id) v layout: (id) l minimumLineSpacingForSectionAtIndex: (NSInteger) s;
- (CGFloat) collectionView: (id) v layout: (id) l minimumInteritemSpacingForSectionAtIndex: (NSInteger) s;
- (NSSize) collectionView: (id) v layout: (id) l referenceSizeForHeaderInSection: (NSInteger) s;
- (NSSize) collectionView: (id) v layout: (id) l referenceSizeForFooterInSection: (NSInteger) s;
- (void) setNeedsLayout: (BOOL) f;
- (void) prepareForReuse;
- (void) applyLayoutAttributes: (id) a;
- (void) setTranslatesAutoresizingMaskIntoConstraints: (BOOL) f;
- (void) viewDidLoad;
@end

// --- Attribute ------------------------------------------------------------------------------------------

@implementation NSCollectionViewLayoutAttributes {
    NSRect _frame;
    CGFloat _alpha;
    NSInteger _z, _category;   // 0 Eintrag, 1 Zusatzansicht, 2 Schmuck
    BOOL _hidden;
    NSIndexPath *_path;
    NSString *_kind;
}
+ (instancetype) _clkCategory: (NSInteger) c kind: (NSString *) k path: (NSIndexPath *) p {
    NSCollectionViewLayoutAttributes *a = [[self new] autorelease];
    a->_category = c; a->_kind = [k copy]; a->_path = [p retain]; a->_alpha = 1;
    return a;
}
+ (instancetype) layoutAttributesForItemWithIndexPath: (NSIndexPath *) p { return [self _clkCategory: 0 kind: nil path: p]; }
+ (instancetype) layoutAttributesForSupplementaryViewOfKind: (NSString *) k withIndexPath: (NSIndexPath *) p { return [self _clkCategory: 1 kind: k path: p]; }
+ (instancetype) layoutAttributesForDecorationViewOfKind: (NSString *) k withIndexPath: (NSIndexPath *) p { return [self _clkCategory: 2 kind: k path: p]; }
- (id) copyWithZone: (NSZone *) zone {
    NSCollectionViewLayoutAttributes *a = [[[self class] allocWithZone: zone] init];
    a->_frame = _frame; a->_alpha = _alpha; a->_z = _z; a->_category = _category; a->_hidden = _hidden;
    a->_path = [_path retain]; a->_kind = [_kind copy];
    return a;
}
- (void) dealloc { [_path release]; [_kind release]; [super dealloc]; }
- (NSRect) frame { return _frame; }
- (void) setFrame: (NSRect) f { _frame = f; }
- (NSSize) size { return _frame.size; }
- (void) setSize: (NSSize) s { _frame.size = s; }
- (CGFloat) alpha { return _alpha; }
- (void) setAlpha: (CGFloat) f { _alpha = f; }
- (NSInteger) zIndex { return _z; }
- (void) setZIndex: (NSInteger) z { _z = z; }
- (BOOL) isHidden { return _hidden; }
- (void) setHidden: (BOOL) f { _hidden = f; }
- (NSIndexPath *) indexPath { return _path; }
- (void) setIndexPath: (NSIndexPath *) p { [p retain]; [_path release]; _path = p; }
- (NSInteger) representedElementCategory { return _category; }
- (NSString *) representedElementKind { return _kind; }
@end

@implementation NSCollectionViewLayoutInvalidationContext
@end
@interface NSCollectionViewFlowLayoutInvalidationContext : NSCollectionViewLayoutInvalidationContext {
    BOOL _delegate, _attributes;
}
@end
@implementation NSCollectionViewFlowLayoutInvalidationContext
- (BOOL) invalidateFlowLayoutDelegateMetrics { return _delegate; }
- (void) setInvalidateFlowLayoutDelegateMetrics: (BOOL) f { _delegate = f; }
- (BOOL) invalidateFlowLayoutAttributes { return _attributes; }
- (void) setInvalidateFlowLayoutAttributes: (BOOL) f { _attributes = f; }
@end

// --- Layout -----------------------------------------------------------------------------------------------

@interface NSCollectionView (ClkIntern)
- (void) _clkInvalidate;
- (id) delegate;
- (NSSize) _clkViewport;
- (NSInteger) numberOfSections;
- (NSInteger) numberOfItemsInSection: (NSInteger) s;
@end
@interface NSObject (ClkLayoutIntern)
- (void) _clkSetCollectionView: (NSCollectionView *) v;
- (id) _clkLayout;
@end

@implementation NSCollectionViewLayout {
    NSCollectionView *_cv;   // nicht gehalten
}
- (instancetype) initWithCoder: (NSCoder *) c { return [self init]; }
- (void) encodeWithCoder: (NSCoder *) c {}
- (NSCollectionView *) collectionView { return _cv; }
- (void) _clkSetCollectionView: (NSCollectionView *) v { _cv = v; }
+ (Class) layoutAttributesClass { return [NSCollectionViewLayoutAttributes class]; }
+ (Class) invalidationContextClass { return [NSCollectionViewLayoutInvalidationContext class]; }
- (void) prepareLayout {}
- (NSSize) collectionViewContentSize { return NSZeroSize; }
- (NSArray *) layoutAttributesForElementsInRect: (NSRect) r { return [NSArray array]; }
- (id) layoutAttributesForItemAtIndexPath: (NSIndexPath *) p { return nil; }
- (id) layoutAttributesForSupplementaryViewOfKind: (NSString *) k atIndexPath: (NSIndexPath *) p { return nil; }
- (id) layoutAttributesForDecorationViewOfKind: (NSString *) k atIndexPath: (NSIndexPath *) p { return nil; }
- (BOOL) shouldInvalidateLayoutForBoundsChange: (NSRect) b { return NO; }
- (id) invalidationContextForBoundsChange: (NSRect) b { return [[[[self class] invalidationContextClass] new] autorelease]; }
- (NSPoint) targetContentOffsetForProposedContentOffset: (NSPoint) p { return p; }
- (NSPoint) targetContentOffsetForProposedContentOffset: (NSPoint) p withScrollingVelocity: (NSPoint) v { return p; }
- (void) prepareForCollectionViewUpdates: (NSArray *) u {}
- (void) finalizeCollectionViewUpdates {}
- (void) registerClass: (Class) k forDecorationViewOfKind: (NSString *) kind {}
- (void) registerNib: (NSNib *) n forDecorationViewOfKind: (NSString *) kind {}
- (void) invalidateLayout { [_cv _clkInvalidate]; }
- (void) invalidateLayoutWithContext: (id) c { [self invalidateLayout]; }
@end

@implementation NSCollectionViewFlowLayout {
    NSSize _itemSize, _estimated, _header, _footer;
    CGFloat _line, _inter;
    NSEdgeInsets _inset;
    NSInteger _direction;   // 0 senkrecht, 1 waagerecht
    BOOL _pinHeaders, _pinFooters;
    NSMutableArray *_attrs;        // alle Attribute in Reihenfolge
    NSMutableDictionary *_byPath;  // Einträge
    NSMutableDictionary *_extra;   // Art -> Pfad -> Attribute
    NSSize _content;
}
- (instancetype) init {
    if ((self = [super init])) { _itemSize = NSMakeSize(50, 50); _line = _inter = 10; }
    return self;
}
- (instancetype) initWithCoder: (NSCoder *) c {
    if ((self = [super initWithCoder: c]) && [c allowsKeyedCoding]) {
        if ([c containsValueForKey: @"NSItemSize"]) _itemSize = [c decodeSizeForKey: @"NSItemSize"];
        if ([c containsValueForKey: @"NSMinimumLineSpacing"]) _line = [c decodeDoubleForKey: @"NSMinimumLineSpacing"];
        if ([c containsValueForKey: @"NSMinimumInteritemSpacing"]) _inter = [c decodeDoubleForKey: @"NSMinimumInteritemSpacing"];
        if ([c containsValueForKey: @"NSHeaderReferenceSize"]) _header = [c decodeSizeForKey: @"NSHeaderReferenceSize"];
        if ([c containsValueForKey: @"NSFooterReferenceSize"]) _footer = [c decodeSizeForKey: @"NSFooterReferenceSize"];
    }
    return self;
}
- (void) dealloc { [_attrs release]; [_byPath release]; [_extra release]; [super dealloc]; }
#define PROP(T, name, Set, var) - (T) name { return var; } - (void) Set: (T) v { var = v; [self invalidateLayout]; }
PROP(NSSize, itemSize, setItemSize, _itemSize)
PROP(NSSize, estimatedItemSize, setEstimatedItemSize, _estimated)
PROP(NSSize, headerReferenceSize, setHeaderReferenceSize, _header)
PROP(NSSize, footerReferenceSize, setFooterReferenceSize, _footer)
PROP(CGFloat, minimumLineSpacing, setMinimumLineSpacing, _line)
PROP(CGFloat, minimumInteritemSpacing, setMinimumInteritemSpacing, _inter)
PROP(NSEdgeInsets, sectionInset, setSectionInset, _inset)
PROP(NSInteger, scrollDirection, setScrollDirection, _direction)
PROP(BOOL, sectionHeadersPinToVisibleBounds, setSectionHeadersPinToVisibleBounds, _pinHeaders)
PROP(BOOL, sectionFootersPinToVisibleBounds, setSectionFootersPinToVisibleBounds, _pinFooters)

/* haupt = Rollrichtung, quer = Zeilenrichtung; r macht daraus ein Rechteck */
static NSRect rect(BOOL h, CGFloat main, CGFloat cross, CGFloat mlen, CGFloat clen) {
    return h ? NSMakeRect(main, cross, mlen, clen) : NSMakeRect(cross, main, clen, mlen);
}
- (void) _clkExtra: (NSString *) kind section: (NSInteger) s frame: (NSRect) f {
    NSIndexPath *p = [NSIndexPath indexPathForItem: 0 inSection: s];
    NSCollectionViewLayoutAttributes *a = [[[self class] layoutAttributesClass] layoutAttributesForSupplementaryViewOfKind: kind withIndexPath: p];
    [a setFrame: f];
    [a setZIndex: 1];
    [_attrs addObject: a];
    if (![_extra objectForKey: kind]) [_extra setObject: [NSMutableDictionary dictionary] forKey: kind];
    [[_extra objectForKey: kind] setObject: a forKey: p];
}
- (void) prepareLayout {
    NSCollectionView *cv = [self collectionView];
    id d = [cv delegate];
    BOOL h = _direction == 1;
    NSSize vis = [cv _clkViewport];
    CGFloat cross = h ? vis.height : vis.width, pos = 0;
    [_attrs release]; [_byPath release]; [_extra release];
    _attrs = [NSMutableArray new]; _byPath = [NSMutableDictionary new]; _extra = [NSMutableDictionary new];
    BOOL dSize = [d respondsToSelector: @selector(collectionView:layout:sizeForItemAtIndexPath:)];
    NSInteger ns = [cv numberOfSections];
    for (NSInteger s = 0; s < ns; s++) {
        NSEdgeInsets in = [d respondsToSelector: @selector(collectionView:layout:insetForSectionAtIndex:)]
                              ? [d collectionView: cv layout: self insetForSectionAtIndex: s] : _inset;
        CGFloat line = [d respondsToSelector: @selector(collectionView:layout:minimumLineSpacingForSectionAtIndex:)]
                           ? [d collectionView: cv layout: self minimumLineSpacingForSectionAtIndex: s] : _line;
        CGFloat inter = [d respondsToSelector: @selector(collectionView:layout:minimumInteritemSpacingForSectionAtIndex:)]
                            ? [d collectionView: cv layout: self minimumInteritemSpacingForSectionAtIndex: s] : _inter;
        NSSize hd = [d respondsToSelector: @selector(collectionView:layout:referenceSizeForHeaderInSection:)]
                        ? [d collectionView: cv layout: self referenceSizeForHeaderInSection: s] : _header;
        NSSize ft = [d respondsToSelector: @selector(collectionView:layout:referenceSizeForFooterInSection:)]
                        ? [d collectionView: cv layout: self referenceSizeForFooterInSection: s] : _footer;
        CGFloat hm = h ? hd.width : hd.height, fm = h ? ft.width : ft.height;
        if (hm > 0) { [self _clkExtra: NSCollectionElementKindSectionHeader section: s frame: rect(h, pos, 0, hm, cross)]; pos += hm; }
        CGFloat c0 = h ? in.top : in.left, c1 = h ? in.bottom : in.right, avail = cross - c0 - c1;
        pos += h ? in.left : in.top;
        NSInteger n = [cv numberOfItemsInSection: s], i = 0;
        BOOL first = YES;
        CGFloat lastGap = -1, lastLen = 0;
        while (i < n) {
            NSSize sz[256];
            NSInteger k = 0;
            CGFloat used = 0, thick = 0;
            while (i + k < n && k < 256) {
                NSSize z = dSize ? [d collectionView: cv layout: self sizeForItemAtIndexPath: [NSIndexPath indexPathForItem: i + k inSection: s]] : _itemSize;
                CGFloat l = h ? z.height : z.width;
                if (k && used + inter + l > avail + 0.01) break;
                used += (k ? inter : 0) + l;
                thick = MAX(thick, h ? z.width : z.height);
                sz[k++] = z;
            }
            if (!first) pos += line;
            first = NO;
            /* volle Zeilen im Blocksatz; die letzte übernimmt bei gleicher Breite den Abstand der vorigen */
            BOOL last = i + k >= n;
            CGFloat gap = inter, start = c0, len = h ? sz[0].height : sz[0].width;
            if (!last && k > 1) gap = inter + (avail - used) / (k - 1);
            else if (!last && k == 1) start = c0 + MAX(0, (avail - len) / 2);
            else if (last && lastGap >= 0 && len == lastLen) gap = lastGap;
            if (!last && k > 1) { lastGap = gap; lastLen = len; }
            CGFloat x = start;
            for (NSInteger j = 0; j < k; j++) {
                CGFloat l = h ? sz[j].height : sz[j].width, t = h ? sz[j].width : sz[j].height;
                NSIndexPath *p = [NSIndexPath indexPathForItem: i + j inSection: s];
                NSCollectionViewLayoutAttributes *a = [[[self class] layoutAttributesClass] layoutAttributesForItemWithIndexPath: p];
                [a setFrame: rect(h, floor(pos + (thick - t) / 2), floor(x), t, l)];
                [_attrs addObject: a];
                [_byPath setObject: a forKey: p];
                x += l + gap;
            }
            pos += thick;
            i += k;
        }
        pos += h ? in.right : in.bottom;
        if (fm > 0) { [self _clkExtra: NSCollectionElementKindSectionFooter section: s frame: rect(h, pos, 0, fm, cross)]; pos += fm; }
    }
    _content = h ? NSMakeSize(pos, cross) : NSMakeSize(cross, pos);
}
- (NSSize) collectionViewContentSize { return _content; }
- (NSArray *) layoutAttributesForElementsInRect: (NSRect) r {
    NSMutableArray *o = [NSMutableArray array];
    for (NSCollectionViewLayoutAttributes *a in _attrs) if (NSIntersectsRect([a frame], r)) [o addObject: a];
    return o;
}
- (id) layoutAttributesForItemAtIndexPath: (NSIndexPath *) p { return [_byPath objectForKey: p]; }
- (id) layoutAttributesForSupplementaryViewOfKind: (NSString *) k atIndexPath: (NSIndexPath *) p { return [[_extra objectForKey: k] objectForKey: p]; }
@end

/* Raster mit fester Spaltenzahl: über das Zeilenlayout angenähert */
@interface NSCollectionViewGridLayout : NSCollectionViewFlowLayout {
    NSSize _minItem, _maxItem;
    NSUInteger _rows, _cols;
    NSArray *_colors;
}
@end
@implementation NSCollectionViewGridLayout
- (void) dealloc { [_colors release]; [super dealloc]; }
- (NSEdgeInsets) margins { return [self sectionInset]; }
- (void) setMargins: (NSEdgeInsets) m { [self setSectionInset: m]; }
- (NSSize) minimumItemSize { return _minItem; }
- (void) setMinimumItemSize: (NSSize) s { _minItem = s; if (s.width > 0 && s.height > 0) [self setItemSize: s]; }
- (NSSize) maximumItemSize { return _maxItem; }
- (void) setMaximumItemSize: (NSSize) s { _maxItem = s; }
- (NSUInteger) maximumNumberOfRows { return _rows; }
- (void) setMaximumNumberOfRows: (NSUInteger) n { _rows = n; }
- (NSUInteger) maximumNumberOfColumns { return _cols; }
- (void) setMaximumNumberOfColumns: (NSUInteger) n { _cols = n; }
- (NSArray *) backgroundColors { return _colors; }
- (void) setBackgroundColors: (NSArray *) c { c = [c copy]; [_colors release]; _colors = c; }
@end

// --- Eintrag -------------------------------------------------------------------------------------------------

static char k_ident, k_loaded;

@implementation NSCollectionViewItem {
    NSImageView *_image;
    NSTextField *_text;
    NSInteger _highlight;
}
- (id) copyWithZone: (NSZone *) zone {
    NSCollectionViewItem *i = [[[self class] alloc] initWithNibName: [self nibName] bundle: [self nibBundle]];
    return i;
}
- (void) _clkSetCollectionView: (NSCollectionView *) v { _collectionView = v; }
- (NSCollectionView *) collectionView { return _collectionView; }
- (BOOL) isSelected { return _isSelected; }
- (void) setSelected: (BOOL) f { _isSelected = f; }
- (NSInteger) highlightState { return _highlight; }
- (void) setHighlightState: (NSInteger) s { _highlight = s; }
- (NSImageView *) imageView { return _image; }
- (void) setImageView: (NSImageView *) v { _image = v; }   // Ansichten hält die Hauptansicht
- (NSTextField *) textField { return _text; }
- (void) setTextField: (NSTextField *) v { _text = v; }
- (NSArray *) draggingImageComponents { return [NSArray array]; }
- (void) prepareForReuse {}
- (void) applyLayoutAttributes: (id) a {}
- (id) preferredLayoutAttributesFittingAttributes: (id) a { return a; }
- (void) _clkViewLoaded {   // aus der Nib steht die Ansicht schon da, loadView läuft dann nie
    if (objc_getAssociatedObject(self, &k_loaded)) return;
    objc_setAssociatedObject(self, &k_loaded, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [super _clkViewLoaded];
}
@end

// --- Ansicht ---------------------------------------------------------------------------------------------------

@interface NSViewController (ClkStoryboard)
- (void) _clkViewLoaded;
@end

@implementation NSCollectionView {
    id _dataSource, _delegate;   // nicht gehalten
    NSCollectionViewLayout *_layout;
    NSMutableDictionary *_reg;       // "i:Kennung" oder "s:Art:Kennung" -> NSNib oder Klasse
    NSMutableDictionary *_shown;     // Pfad -> Eintrag
    NSMutableDictionary *_shownX;    // "Art" -> Pfad -> Ansicht
    NSMutableSet *_sel;
    NSView *_background;
    NSMutableArray *_counts;         // Einträge je Abschnitt, nil = neu fragen
    BOOL _dirty, _busy, _allowsEmpty;
    NSSize _lastPort;
    NSIndexPath *_anchor;
}
- (void) _clkSetup {
    _reg = [NSMutableDictionary new]; _shown = [NSMutableDictionary new]; _shownX = [NSMutableDictionary new];
    _sel = [NSMutableSet new];
    _dirty = YES; _allowsEmpty = YES;
}
- (instancetype) initWithFrame: (NSRect) f {
    if ((self = [super initWithFrame: f])) [self _clkSetup];
    return self;
}
- (instancetype) initWithCoder: (NSCoder *) c {
    if ((self = [super initWithCoder: c])) {
        [self _clkSetup];
        if ([c allowsKeyedCoding]) {
            _isSelectable = [c decodeBoolForKey: @"NSSelectable"];
            _allowsMultipleSelection = [c decodeBoolForKey: @"NSAllowsMultipleSelection"];
            _allowsEmpty = ![c decodeBoolForKey: @"NSAvoidsEmptySelection"];
            _backgroundColors = [[c decodeObjectForKey: @"NSBackgroundColors"] copy];
            _minItemSize = [c decodeSizeForKey: @"NSMinGridSize"];
            _maxItemSize = [c decodeSizeForKey: @"NSMaxGridSize"];
            _maxNumberOfRows = [c decodeIntegerForKey: @"NSMaxNumberOfGridRows"];
            _maxNumberOfColumns = [c decodeIntegerForKey: @"NSMaxNumberOfGridColumns"];
            [self setCollectionViewLayout: [[c decodeObjectForKey: @"NSCollectionViewCore"] _clkLayout]];
        }
    }
    return self;
}
- (void) dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver: self];
    [_layout _clkSetCollectionView: nil];
    for (NSCollectionViewItem *i in [_shown allValues]) [i _clkSetCollectionView: nil];
    [_layout release]; [_reg release]; [_shown release]; [_shownX release]; [_sel release]; [_background release]; [_counts release]; [_anchor release];
    [_content release]; [_itemPrototype release]; [_backgroundColors release]; [_selectionIndexes release];
    [super dealloc];
}
- (BOOL) isFlipped { return YES; }
- (BOOL) acceptsFirstResponder { return _isSelectable; }
- (BOOL) isFirstResponder { return [[self window] firstResponder] == self; }

- (id) dataSource { return _dataSource; }
- (void) setDataSource: (id) d { _dataSource = d; [self reloadData]; }
- (id) delegate { return _delegate; }
- (void) setDelegate: (id) d { _delegate = d; [self _clkInvalidate]; }
- (NSCollectionViewLayout *) collectionViewLayout { return _layout; }
- (void) setCollectionViewLayout: (NSCollectionViewLayout *) l {
    [l retain];
    [_layout _clkSetCollectionView: nil];
    [_layout release];
    _layout = l;
    [_layout _clkSetCollectionView: self];
    [self _clkInvalidate];
}
- (NSArray *) content { return _content; }
- (void) setContent: (NSArray *) v { [v retain]; [_content release]; _content = v; [self reloadData]; }
- (NSCollectionViewItem *) itemPrototype { return _itemPrototype; }
- (void) setItemPrototype: (NSCollectionViewItem *) v { [v retain]; [_itemPrototype release]; _itemPrototype = v; [self reloadData]; }
- (NSCollectionViewItem *) newItemForRepresentedObject: (id) o {
    NSCollectionViewItem *i = [_itemPrototype copy];
    [i setRepresentedObject: o];
    return i;
}
- (BOOL) isSelectable { return _isSelectable; }
- (void) setSelectable: (BOOL) f { _isSelectable = f; }
- (BOOL) allowsEmptySelection { return _allowsEmpty; }
- (void) setAllowsEmptySelection: (BOOL) f { _allowsEmpty = f; }
- (BOOL) allowsMultipleSelection { return _allowsMultipleSelection; }
- (void) setAllowsMultipleSelection: (BOOL) f { _allowsMultipleSelection = f; }
- (NSSize) minItemSize { return _minItemSize; }
- (void) setMinItemSize: (NSSize) s { _minItemSize = s; [self _clkInvalidate]; }
- (NSSize) maxItemSize { return _maxItemSize; }
- (void) setMaxItemSize: (NSSize) s { _maxItemSize = s; }
- (NSUInteger) maxNumberOfRows { return _maxNumberOfRows; }
- (void) setMaxNumberOfRows: (NSUInteger) n { _maxNumberOfRows = n; }
- (NSUInteger) maxNumberOfColumns { return _maxNumberOfColumns; }
- (void) setMaxNumberOfColumns: (NSUInteger) n { _maxNumberOfColumns = n; }
- (NSArray *) backgroundColors { return _backgroundColors; }
- (void) setBackgroundColors: (NSArray *) c { c = [c copy]; [_backgroundColors release]; _backgroundColors = c; [self setNeedsDisplay: YES]; }
- (NSView *) backgroundView { return _background; }
- (void) setBackgroundView: (NSView *) v {
    [v retain];
    [_background removeFromSuperview];
    [_background release];
    _background = v;
    if (v) [self addSubview: v positioned: NSWindowBelow relativeTo: nil];
}
- (void) drawRect: (NSRect) r {
    if (![_backgroundColors count]) return;
    [(NSColor *) [_backgroundColors objectAtIndex: 0] setFill];
    NSRectFillUsingOperation(r, NSCompositeSourceOver);
}
- (void) setDraggingSourceOperationMask: (NSUInteger) m forLocal: (BOOL) l {}

// Vorlagen
- (void) _clkRegister: (id) what key: (NSString *) k { if (what) [_reg setObject: what forKey: k]; else [_reg removeObjectForKey: k]; }
- (void) registerClass: (Class) c forItemWithIdentifier: (NSString *) i { [self _clkRegister: (id) c key: [@"i:" stringByAppendingString: i]]; }
- (void) registerNib: (NSNib *) n forItemWithIdentifier: (NSString *) i { [self _clkRegister: n key: [@"i:" stringByAppendingString: i]]; }
- (void) registerClass: (Class) c forSupplementaryViewOfKind: (NSString *) k withIdentifier: (NSString *) i { [self _clkRegister: (id) c key: [NSString stringWithFormat: @"s:%@:%@", k, i]]; }
- (void) registerNib: (NSNib *) n forSupplementaryViewOfKind: (NSString *) k withIdentifier: (NSString *) i { [self _clkRegister: n key: [NSString stringWithFormat: @"s:%@:%@", k, i]]; }
- (id) _clkMake: (id) t class: (Class) want {
    if (class_isMetaClass(object_getClass(t))) return [[[(Class) t alloc] init] autorelease];
    NSArray *top = nil;
    if (![(NSNib *) t instantiateNibWithOwner: self topLevelObjects: &top]) return nil;
    for (id o in top) if ([o isKindOfClass: want]) return o;
    return nil;
}
- (NSCollectionViewItem *) makeItemWithIdentifier: (NSString *) ident forIndexPath: (NSIndexPath *) p {
    id t = [_reg objectForKey: [@"i:" stringByAppendingString: ident]];
    NSCollectionViewItem *i = nil;
    if (t) i = [self _clkMake: t class: [NSCollectionViewItem class]];
    else {   // wie bei Apple: Nib oder Klasse mit diesem Namen
        Class c = NSClassFromString(ident);
        if (![c isSubclassOfClass: [NSCollectionViewItem class]]) c = nil;
        NSBundle *b = c ? [NSBundle bundleForClass: c] : [NSBundle mainBundle];
        if ([b pathForResource: ident ofType: @"nib"]) {
            NSNib *n = [[[NSNib alloc] initWithNibNamed: ident bundle: b] autorelease];
            i = [self _clkMake: n class: [NSCollectionViewItem class]];
        }
        if (!i && c) i = [[c new] autorelease];
    }
    if (!i) [NSException raise: NSInternalInconsistencyException format: @"NSCollectionView: kein Eintrag für Kennung %@", ident];
    [i _clkSetCollectionView: self];
    objc_setAssociatedObject(i, &k_ident, ident, OBJC_ASSOCIATION_COPY_NONATOMIC);
    if ([i view]) [i _clkViewLoaded];
    return i;
}
- (NSView *) makeSupplementaryViewOfKind: (NSString *) k withIdentifier: (NSString *) i forIndexPath: (NSIndexPath *) p {
    id t = [_reg objectForKey: [NSString stringWithFormat: @"s:%@:%@", k, i]];
    NSView *v = t ? [self _clkMake: t class: [NSView class]] : nil;
    if (!v) [NSException raise: NSInternalInconsistencyException format: @"NSCollectionView: keine Zusatzansicht %@ %@", k, i];
    return v;
}

// Zahlen
- (void) _clkCount {
    if (_counts) return;
    _counts = [NSMutableArray new];
    if (_dataSource) {
        NSInteger n = [_dataSource respondsToSelector: @selector(numberOfSectionsInCollectionView:)] ? [_dataSource numberOfSectionsInCollectionView: self] : 1;
        for (NSInteger s = 0; s < n; s++) [_counts addObject: [NSNumber numberWithInteger: [_dataSource collectionView: self numberOfItemsInSection: s]]];
    } else if (_itemPrototype) [_counts addObject: [NSNumber numberWithInteger: [_content count]]];
}
- (NSInteger) numberOfSections { [self _clkCount]; return [_counts count]; }
- (NSInteger) numberOfItemsInSection: (NSInteger) s { [self _clkCount]; return s >= 0 && s < (NSInteger) [_counts count] ? [[_counts objectAtIndex: s] integerValue] : 0; }

// Auslegen
- (NSSize) _clkViewport {
    NSView *c = [self superview];
    return [c isKindOfClass: [NSClipView class]] ? [c bounds].size : [self bounds].size;
}
- (void) _clkInvalidate { _dirty = YES; [self setNeedsLayout: YES]; [self setNeedsDisplay: YES]; }
- (void) reloadData {
    for (NSCollectionViewItem *i in [_shown allValues]) { [[i view] removeFromSuperview]; [i _clkSetCollectionView: nil]; }
    for (NSDictionary *d in [_shownX allValues]) for (NSView *v in [d allValues]) [v removeFromSuperview];
    [_shown removeAllObjects];
    [_shownX removeAllObjects];
    [_sel removeAllObjects];
    [_counts release];
    _counts = nil;
    [self _clkInvalidate];
}
- (void) _clkPrepare {
    if (!_layout) {
        if (!_itemPrototype) return;
        NSCollectionViewFlowLayout *f = [[NSCollectionViewFlowLayout new] autorelease];
        NSSize z = _minItemSize.width > 0 && _minItemSize.height > 0 ? _minItemSize : [[_itemPrototype view] frame].size;
        [f setItemSize: z];
        [f setMinimumLineSpacing: 0];
        [f setMinimumInteritemSpacing: 0];
        [self setCollectionViewLayout: f];
    }
    NSSize port = [self _clkViewport];
    if (!_dirty && NSEqualSizes(port, _lastPort)) return;
    _dirty = NO;
    _lastPort = port;
    [_layout prepareLayout];
    NSSize c = [_layout collectionViewContentSize];
    if ([[self superview] isKindOfClass: [NSClipView class]]) {
        NSSize want = NSMakeSize(MAX(c.width, port.width), MAX(c.height, port.height));
        if (!NSEqualSizes(want, [self frame].size)) [self setFrameSize: want];
        _dirty = NO;
    }
    for (NSIndexPath *p in _shown) [self _clkApply: [_layout layoutAttributesForItemAtIndexPath: p] to: [[_shown objectForKey: p] view]];
    for (NSString *k in _shownX)
        for (NSIndexPath *p in [_shownX objectForKey: k])
            [self _clkApply: [_layout layoutAttributesForSupplementaryViewOfKind: k atIndexPath: p] to: [[_shownX objectForKey: k] objectForKey: p]];
}
- (void) _clkApply: (NSCollectionViewLayoutAttributes *) a to: (NSView *) v {
    if (!a) { [v setHidden: YES]; return; }
    if (!NSEqualRects([v frame], [a frame])) [v setFrame: [a frame]];
    [v setHidden: [a isHidden]];
}
- (NSCollectionViewItem *) _clkItemAt: (NSIndexPath *) p {
    if (_dataSource) return [_dataSource collectionView: self itemForRepresentedObjectAtIndexPath: p];
    NSCollectionViewItem *i = [[self newItemForRepresentedObject: [_content objectAtIndex: [p item]]] autorelease];
    [i _clkSetCollectionView: self];
    return i;
}
- (void) _clkFill {
    NSRect r = [self visibleRect];
    if (NSIsEmptyRect(r)) return;
    for (NSCollectionViewLayoutAttributes *a in [_layout layoutAttributesForElementsInRect: r]) {
        NSIndexPath *p = [a indexPath];
        if ([a representedElementCategory] == 0) {
            if ([_shown objectForKey: p]) continue;
            NSCollectionViewItem *i = [self _clkItemAt: p];
            if (!i) continue;
            [i _clkSetCollectionView: self];
            [_shown setObject: i forKey: p];
            NSView *v = [i view];
            [v setTranslatesAutoresizingMaskIntoConstraints: YES];
            [v setAutoresizingMask: 0];
            [self _clkApply: a to: v];
            [i applyLayoutAttributes: a];
            [i setSelected: [_sel containsObject: p]];
            if ([_delegate respondsToSelector: @selector(collectionView:willDisplayItem:forRepresentedObjectAtIndexPath:)])
                [_delegate collectionView: self willDisplayItem: i forRepresentedObjectAtIndexPath: p];
            [self addSubview: v];
        } else if ([a representedElementCategory] == 1) {
            NSString *k = [a representedElementKind];
            if ([[_shownX objectForKey: k] objectForKey: p] ||
                ![_dataSource respondsToSelector: @selector(collectionView:viewForSupplementaryElementOfKind:atIndexPath:)]) continue;
            NSView *v = [_dataSource collectionView: self viewForSupplementaryElementOfKind: k atIndexPath: p];
            if (!v) continue;
            if (![_shownX objectForKey: k]) [_shownX setObject: [NSMutableDictionary dictionary] forKey: k];
            [[_shownX objectForKey: k] setObject: v forKey: p];
            [v setTranslatesAutoresizingMaskIntoConstraints: YES];
            [v setAutoresizingMask: 0];
            [self _clkApply: a to: v];
            if ([_delegate respondsToSelector: @selector(collectionView:willDisplaySupplementaryView:forElementKind:atIndexPath:)])
                [_delegate collectionView: self willDisplaySupplementaryView: v forElementKind: k atIndexPath: p];
            [self addSubview: v];
        }
    }
}
- (void) layout {
    [super layout];
    if (_busy) return;
    _busy = YES;
    @try {
        [self _clkPrepare];
        [_background setFrame: [self visibleRect]];
        [self _clkFill];
    } @finally { _busy = NO; }
}
- (void) viewDidMoveToSuperview {
    [super viewDidMoveToSuperview];
    NSNotificationCenter *n = [NSNotificationCenter defaultCenter];
    [n removeObserver: self name: NSViewBoundsDidChangeNotification object: nil];
    [n removeObserver: self name: NSViewFrameDidChangeNotification object: nil];
    NSView *c = [self superview];
    if (![c isKindOfClass: [NSClipView class]]) return;
    [c setPostsBoundsChangedNotifications: YES];
    [c setPostsFrameChangedNotifications: YES];
    [n addObserver: self selector: @selector(_clkScrolled:) name: NSViewBoundsDidChangeNotification object: c];
    [n addObserver: self selector: @selector(_clkScrolled:) name: NSViewFrameDidChangeNotification object: c];
}
- (void) _clkScrolled: (NSNotification *) n {
    if ([_layout shouldInvalidateLayoutForBoundsChange: [self visibleRect]]) [_layout invalidateLayout];
    [self setNeedsLayout: YES];
}

// Zugriff
- (NSCollectionViewItem *) itemAtIndexPath: (NSIndexPath *) p { return [_shown objectForKey: p]; }
- (NSCollectionViewItem *) itemAtIndex: (NSUInteger) i { return [self itemAtIndexPath: [NSIndexPath indexPathForItem: i inSection: 0]]; }
- (NSIndexPath *) indexPathForItem: (NSCollectionViewItem *) i { return [[_shown allKeysForObject: i] lastObject]; }
- (NSIndexPath *) indexPathForItemAtPoint: (NSPoint) pt {
    for (NSCollectionViewLayoutAttributes *a in [_layout layoutAttributesForElementsInRect: NSMakeRect(pt.x, pt.y, 1, 1)])
        if ([a representedElementCategory] == 0 && NSPointInRect(pt, [a frame])) return [a indexPath];
    return nil;
}
- (NSArray *) visibleItems { return [_shown allValues]; }
- (NSSet *) indexPathsForVisibleItems { return [NSSet setWithArray: [_shown allKeys]]; }
- (NSView *) supplementaryViewForElementKind: (NSString *) k atIndexPath: (NSIndexPath *) p { return [[_shownX objectForKey: k] objectForKey: p]; }
- (NSArray *) visibleSupplementaryViewsOfKind: (NSString *) k { return [[_shownX objectForKey: k] allValues] ?: [NSArray array]; }
- (NSSet *) indexPathsForVisibleSupplementaryElementsOfKind: (NSString *) k { return [NSSet setWithArray: [[_shownX objectForKey: k] allKeys] ?: [NSArray array]]; }
- (NSCollectionViewLayoutAttributes *) layoutAttributesForItemAtIndexPath: (NSIndexPath *) p { [self _clkPrepare]; return [_layout layoutAttributesForItemAtIndexPath: p]; }
- (NSCollectionViewLayoutAttributes *) layoutAttributesForSupplementaryElementOfKind: (NSString *) k atIndexPath: (NSIndexPath *) p { [self _clkPrepare]; return [_layout layoutAttributesForSupplementaryViewOfKind: k atIndexPath: p]; }
- (NSRect) frameForItemAtIndex: (NSUInteger) i { return [[self layoutAttributesForItemAtIndexPath: [NSIndexPath indexPathForItem: i inSection: 0]] frame]; }

// Auswahl
- (NSSet *) selectionIndexPaths { return [[_sel copy] autorelease]; }
- (void) setSelectionIndexPaths: (NSSet *) s {
    s = s ?: [NSSet set];
    if ([_sel isEqualToSet: s]) return;
    [_sel setSet: s];
    for (NSIndexPath *p in [_shown allKeys]) {
        NSCollectionViewItem *i = [_shown objectForKey: p];
        BOOL f = [_sel containsObject: p];
        if ([i isSelected] != f) [i setSelected: f];
    }
}
- (NSIndexSet *) selectionIndexes {
    NSMutableIndexSet *x = [NSMutableIndexSet indexSet];
    for (NSIndexPath *p in _sel) if ([p section] == 0) [x addIndex: [p item]];
    return x;
}
- (void) setSelectionIndexes: (NSIndexSet *) x {
    NSMutableSet *s = [NSMutableSet set];
    for (NSUInteger i = [x firstIndex]; i != NSNotFound; i = [x indexGreaterThanIndex: i]) [s addObject: [NSIndexPath indexPathForItem: i inSection: 0]];
    [self setSelectionIndexPaths: s];
}
- (void) selectItemsAtIndexPaths: (NSSet *) s scrollPosition: (NSUInteger) pos {
    [self setSelectionIndexPaths: _allowsMultipleSelection ? [_sel setByAddingObjectsFromSet: s] : s];
    if (pos) [self scrollToItemsAtIndexPaths: s scrollPosition: pos];
}
- (void) deselectItemsAtIndexPaths: (NSSet *) s {
    NSMutableSet *n = [[_sel mutableCopy] autorelease];
    [n minusSet: s];
    [self setSelectionIndexPaths: n];
}
- (void) deselectAll: (id) sender { [self _clkUserSelect: [NSSet set]]; }
- (void) selectAll: (id) sender {
    if (!_allowsMultipleSelection) return;
    NSMutableSet *s = [NSMutableSet set];
    for (NSInteger a = 0; a < [self numberOfSections]; a++)
        for (NSInteger i = 0; i < [self numberOfItemsInSection: a]; i++) [s addObject: [NSIndexPath indexPathForItem: i inSection: a]];
    [self _clkUserSelect: s];
}
/* Auswahl durch den Benutzer: mit Rückfrage und Meldung an den Delegaten */
- (void) _clkUserSelect: (NSSet *) want {
    NSMutableSet *add = [[want mutableCopy] autorelease], *del = [[_sel mutableCopy] autorelease];
    [add minusSet: _sel];
    [del minusSet: want];
    if ([add count] && [_delegate respondsToSelector: @selector(collectionView:shouldSelectItemsAtIndexPaths:)])
        add = [[([_delegate collectionView: self shouldSelectItemsAtIndexPaths: add] ?: [NSSet set]) mutableCopy] autorelease];
    if ([del count] && [_delegate respondsToSelector: @selector(collectionView:shouldDeselectItemsAtIndexPaths:)])
        del = [[([_delegate collectionView: self shouldDeselectItemsAtIndexPaths: del] ?: [NSSet set]) mutableCopy] autorelease];
    NSMutableSet *n = [[_sel mutableCopy] autorelease];
    [n minusSet: del];
    [n unionSet: add];
    if (![n count] && !_allowsEmpty && [_sel count]) return;
    [self setSelectionIndexPaths: n];
    if ([del count] && [_delegate respondsToSelector: @selector(collectionView:didDeselectItemsAtIndexPaths:)]) [_delegate collectionView: self didDeselectItemsAtIndexPaths: del];
    if ([add count] && [_delegate respondsToSelector: @selector(collectionView:didSelectItemsAtIndexPaths:)]) [_delegate collectionView: self didSelectItemsAtIndexPaths: add];
}
- (void) mouseDown: (NSEvent *) e {
    if (!_isSelectable) { [super mouseDown: e]; return; }
    [[self window] makeFirstResponder: self];
    NSIndexPath *p = [self indexPathForItemAtPoint: [self convertPoint: [e locationInWindow] fromView: nil]];
    NSMutableSet *s = [NSMutableSet set];
    if (_allowsMultipleSelection && ([e modifierFlags] & (NSCommandKeyMask | NSShiftKeyMask))) [s setSet: _sel];
    if (p) { if ([s containsObject: p]) [s removeObject: p]; else [s addObject: p]; }
    [self _clkUserSelect: s];
}
- (void) _clkMove: (NSInteger) dx line: (NSInteger) dy {
    NSIndexPath *p = [[[_sel allObjects] sortedArrayUsingSelector: @selector(compare:)] lastObject], *best = nil;
    NSRect f = [[self layoutAttributesForItemAtIndexPath: p] frame];
    if (dy) {   // nächster Eintrag in der Richtung, dessen Mitte am nächsten liegt
        CGFloat d = 1e30;
        for (NSCollectionViewLayoutAttributes *a in [_layout layoutAttributesForElementsInRect: [self bounds]]) {
            if ([a representedElementCategory]) continue;
            NSRect g = [a frame];
            if (dy > 0 ? NSMinY(g) < NSMaxY(f) : NSMaxY(g) > NSMinY(f)) continue;
            CGFloat q = fabs(NSMidX(g) - NSMidX(f)) + 4 * fabs(NSMidY(g) - NSMidY(f));
            if (q < d) { d = q; best = [a indexPath]; }
        }
    } else {
        NSInteger s = p ? [p section] : 0, i = p ? [p item] + dx : 0;
        if (i < 0 && s > 0) { s--; i = [self numberOfItemsInSection: s] - 1; }
        if (i >= [self numberOfItemsInSection: s] && s + 1 < [self numberOfSections]) { s++; i = 0; }
        if (i >= 0 && i < [self numberOfItemsInSection: s]) best = [NSIndexPath indexPathForItem: i inSection: s];
    }
    if (!best) return;
    [self _clkUserSelect: [NSSet setWithObject: best]];
    [self scrollToItemsAtIndexPaths: [NSSet setWithObject: best] scrollPosition: 0];
}
- (void) keyDown: (NSEvent *) e {
    unichar c = [[e charactersIgnoringModifiers] length] ? [[e charactersIgnoringModifiers] characterAtIndex: 0] : 0;
    if (_isSelectable && c == NSLeftArrowFunctionKey) [self _clkMove: -1 line: 0];
    else if (_isSelectable && c == NSRightArrowFunctionKey) [self _clkMove: 1 line: 0];
    else if (_isSelectable && c == NSUpArrowFunctionKey) [self _clkMove: 0 line: -1];
    else if (_isSelectable && c == NSDownArrowFunctionKey) [self _clkMove: 0 line: 1];
    else [super keyDown: e];
}
- (void) scrollToItemsAtIndexPaths: (NSSet *) s scrollPosition: (NSUInteger) pos {
    [self _clkPrepare];
    NSRect r = NSZeroRect;
    for (NSIndexPath *p in s) {
        NSCollectionViewLayoutAttributes *a = [_layout layoutAttributesForItemAtIndexPath: p];
        if (a) r = NSIsEmptyRect(r) ? [a frame] : NSUnionRect(r, [a frame]);
    }
    if (!NSIsEmptyRect(r)) [self scrollRectToVisible: r];
}

// Änderungen: neu laden, Auswahl behalten, soweit es die Einträge noch gibt
- (void) _clkReloadKeepingSelection {
    NSSet *old = [self selectionIndexPaths];
    [self reloadData];
    NSMutableSet *s = [NSMutableSet set];
    for (NSIndexPath *p in old) if ([p item] < [self numberOfItemsInSection: [p section]]) [s addObject: p];
    [self setSelectionIndexPaths: s];
}
- (void) insertItemsAtIndexPaths: (NSSet *) s { [self _clkReloadKeepingSelection]; }
- (void) deleteItemsAtIndexPaths: (NSSet *) s { [self _clkReloadKeepingSelection]; }
- (void) reloadItemsAtIndexPaths: (NSSet *) s { [self _clkReloadKeepingSelection]; }
- (void) moveItemAtIndexPath: (NSIndexPath *) a toIndexPath: (NSIndexPath *) b { [self _clkReloadKeepingSelection]; }
- (void) insertSections: (NSIndexSet *) s { [self _clkReloadKeepingSelection]; }
- (void) deleteSections: (NSIndexSet *) s { [self _clkReloadKeepingSelection]; }
- (void) reloadSections: (NSIndexSet *) s { [self _clkReloadKeepingSelection]; }
- (void) moveSection: (NSInteger) a toSection: (NSInteger) b { [self _clkReloadKeepingSelection]; }
- (void) performBatchUpdates: (void (^)(void)) u completionHandler: (void (^)(BOOL)) h { if (u) u(); if (h) h(YES); }
@end

/* So steht das Layout in Nibs: NSCollectionViewCore -> UICollectionLayout */
@interface _NSCollectionViewCore : NSObject {
    id _layout;
}
@end
@implementation _NSCollectionViewCore
- (instancetype) initWithCoder: (NSCoder *) c {
    if ((self = [super init])) _layout = [[c decodeObjectForKey: @"UICollectionLayout"] retain];
    return self;
}
- (void) dealloc { [_layout release]; [super dealloc]; }
- (id) _clkLayout { return _layout; }
@end

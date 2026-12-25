// NSManagedObject und NSManagedObjectID: Werte, Faults, dynamische Zugriffsmethoden, Gegenbeziehungen, KVO
#import "CD.h"
#include <objc/message.h>
#include <stdatomic.h>

id CDUnloaded;
@interface CDSentinel : NSObject @end
@implementation CDSentinel
- (id) retain { return self; }
- (oneway void) release {}
- (id) autorelease { return self; }
+ (void) load { CDUnloaded = class_createInstance(self, 0); }
@end
@implementation CDDelta
- (id) init { if ((self = [super init])) { add = [NSMutableSet new]; rem = [NSMutableSet new]; } return self; }
- (void) dealloc { [add release]; [rem release]; [super dealloc]; }
@end

@implementation NSManagedObjectID
+ (int) version { return 1; }
- (id) copyWithZone: (NSZone *) z { return [self retain]; }
- (void) dealloc { [_storeID release]; [super dealloc]; }
- (NSEntityDescription *) entity { return _ent; }
- (NSString *) entityName { return [_ent name]; }
- (NSPersistentStore *) persistentStore { return _store; }
- (BOOL) isTemporaryID { return _temp; }
- (NSUInteger) hash { return (NSUInteger) (_pk * 2654435761u) ^ (_temp ? 0x5555 : 0); }
- (BOOL) isEqual: (id) o {
    if (o == self) return YES;
    if (![o isKindOfClass: [NSManagedObjectID class]]) return NO;
    NSManagedObjectID *i = o;
    if (i->_pk != _pk || i->_temp != _temp) return NO;
    if (_temp) return YES;
    return (i->_ent == _ent || [CDRoot(i->_ent)->_name isEqualToString: CDRoot(_ent)->_name]) && (i->_storeID == _storeID || [i->_storeID isEqualToString: _storeID]);
}
- (NSURL *) URIRepresentation {
    if (_temp) return [NSURL URLWithString: [NSString stringWithFormat: @"x-coredata:///%@/t%lld", [_ent name], _pk]];
    return [NSURL URLWithString: [NSString stringWithFormat: @"x-coredata://%@/%@/p%lld", _storeID, [_ent name], _pk]];
}
- (NSComparisonResult) compare: (NSManagedObjectID *) o { return _pk < o->_pk ? NSOrderedAscending : _pk > o->_pk ? NSOrderedDescending : NSOrderedSame; }
- (NSString *) description { return [NSString stringWithFormat: @"0x%llx <%@>", (long long) (long) self, [[self URIRepresentation] absoluteString]]; }
@end
NSManagedObjectID *CDMakeID(NSPersistentStore *s, NSEntityDescription *e, int64_t pk) {
    NSManagedObjectID *i = [[[NSManagedObjectID alloc] init] autorelease]; i->_store = s; i->_storeID = [[s identifier] retain]; i->_ent = e; i->_pk = pk; return i;
}
NSManagedObjectID *CDTempID(NSEntityDescription *e) {
    static _Atomic int64_t n; NSManagedObjectID *i = [[[NSManagedObjectID alloc] init] autorelease]; i->_ent = e; i->_pk = ++n; i->_temp = YES; return i;
}

// --- Selektor -> Eigenschaft -------------------------------------------------------------------
typedef struct { SEL s; NSString *key; } Slot;
#define SLOTS 65536
static Slot slots[SLOTS]; static pthread_mutex_t slotLock = PTHREAD_MUTEX_INITIALIZER;
static NSString *keyFor(SEL s) {
    for (unsigned long h = ((unsigned long) s >> 3) * 2654435761u;; h++) { Slot *x = &slots[h % SLOTS]; if (x->s == s) return x->key; if (!x->s) return nil; }
}
static void noteKey(SEL s, NSString *k) {
    pthread_mutex_lock(&slotLock);
    for (unsigned long h = ((unsigned long) s >> 3) * 2654435761u;; h++) { Slot *x = &slots[h % SLOTS]; if (x->s == s) break; if (!x->s) { x->key = [k copy]; __sync_synchronize(); x->s = s; break; } }
    pthread_mutex_unlock(&slotLock);
}

static BOOL observed(NSManagedObject *o) { return [o observationInfo] != NULL; }
static int need(NSManagedObject *o, NSString *k) {
    int i = CDIndex(o->_e, k);
    if (i < 0) [NSException raise: @"NSUnknownKeyException" format: @"[<%@ %p> valueForUndefinedKey:]: the entity %@ is not key value coding-compliant for the key \"%@\".", [o class], o, [o->_e name], k];
    return i;
}

static id getObj(NSManagedObject *o, SEL s) { return CDGet(o, need(o, keyFor(s))); }
static void setObj(NSManagedObject *o, SEL s, id v) { CDSet(o, need(o, keyFor(s)), v); }
static id primGet(NSManagedObject *o, SEL s) { return [o primitiveValueForKey: keyFor(s)]; }
static void primSet(NSManagedObject *o, SEL s, id v) { [(id) o setPrimitiveValue: v forKey: keyFor(s)]; }
#define SCALAR(T, N, rd, num) \
    static T get##N(NSManagedObject *o, SEL s) { return [CDGet(o, need(o, keyFor(s))) rd]; } \
    static void set##N(NSManagedObject *o, SEL s, T v) { CDSet(o, need(o, keyFor(s)), [NSNumber num: v]); }
SCALAR(char, C, charValue, numberWithChar) SCALAR(bool, B, boolValue, numberWithBool) SCALAR(short, S, shortValue, numberWithShort) SCALAR(int, I, intValue, numberWithInt)
SCALAR(long long, Q, longLongValue, numberWithLongLong) SCALAR(float, F, floatValue, numberWithFloat)
static double getD(NSManagedObject *o, SEL s) { id v = CDGet(o, need(o, keyFor(s))); return [v isKindOfClass: [NSDate class]] ? [v timeIntervalSinceReferenceDate] : [v doubleValue]; }
static void setD(NSManagedObject *o, SEL s, double d) { int i = need(o, keyFor(s)); CDSet(o, i, o->_e->_p[i].type == CDDate ? (id) [NSDate dateWithTimeIntervalSinceReferenceDate: d] : [NSNumber numberWithDouble: d]); }
static void manyAdd1(NSManagedObject *o, SEL s, id x) { if (x) CDManyRaw(o, need(o, keyFor(s)), x, YES, YES); }
static void manyRem1(NSManagedObject *o, SEL s, id x) { if (x) CDManyRaw(o, need(o, keyFor(s)), x, NO, YES); }
static void manyAddN(NSManagedObject *o, SEL s, id c) { int i = need(o, keyFor(s)); for (id x in [[c copy] autorelease]) CDManyRaw(o, i, x, YES, YES); }
static void manyRemN(NSManagedObject *o, SEL s, id c) { int i = need(o, keyFor(s)); for (id x in [[c copy] autorelease]) CDManyRaw(o, i, x, NO, YES); }

static BOOL install(Class c, SEL s, NSString *key, BOOL set, char t) {
    noteKey(s, key); IMP f = NULL; const char *en = "@@:"; char buf[8];
    switch (t) {
#define T(ch, N) case ch: f = set ? (IMP) set##N : (IMP) get##N; break;
    T('c', C) T('B', B) T('s', S) T('i', I) T('f', F) T('d', D)
    case 'q': case 'Q': case 'l': case 'L': f = set ? (IMP) setQ : (IMP) getQ; break;
    case 'I': f = set ? (IMP) setI : (IMP) getI; break; case 'S': f = set ? (IMP) setS : (IMP) getS; break; case 'C': f = set ? (IMP) setC : (IMP) getC; break;
    default: t = '@'; f = set ? (IMP) setObj : (IMP) getObj;
    }
    if (set) snprintf(buf, sizeof buf, "v@:%c", t); else snprintf(buf, sizeof buf, "%c@:", t);
    en = buf;
    class_addMethod(c, s, f, en);
    return YES;
}
static char typeOf(Class c, NSString *key) {
    objc_property_t p = class_getProperty(c, [key UTF8String]); if (!p) return '@';
    char *t = property_copyAttributeValue(p, "T"); char r = t ? t[0] : '@'; free(t); return r;
}
static NSString *lower1(NSString *s) { return [s length] ? [[[s substringToIndex: 1] lowercaseString] stringByAppendingString: [s substringFromIndex: 1]] : s; }

NSManagedObject *CDNewObject(NSEntityDescription *e, NSManagedObjectContext *c, NSManagedObjectID *oid) {
    if (!e->_p) CDFreeze(e);
    NSManagedObject *o = class_createInstance(e->_cls, 0); o->_e = e; o->_ctx = c; o->_oid = [oid retain]; return o;
}
void CDAlloc(NSManagedObject *o) { NSEntityDescription *e = o->_e; o->_v = calloc(e->_n + 1, sizeof(id)); for (int i = 0; i < e->_n; i++) if (e->_p[i].kind == CDToMany && !e->_p[i].transient) o->_v[i] = CDUnloaded; }
static void freeVals(NSManagedObject *o, id **pv) { id *v = *pv; if (!v) return; *pv = NULL; for (int i = 0; i < o->_e->_n; i++) [v[i] release]; free(v); }
void CDClear(NSManagedObject *o) { freeVals(o, &o->_v); freeVals(o, &o->_snap); [o->_delta release]; o->_delta = nil; o->_f &= ~CDF_UPD; }
void CDClean(NSManagedObject *o) { freeVals(o, &o->_snap); [o->_delta release]; o->_delta = nil; o->_f &= ~(CDF_INS | CDF_UPD); }
void CDPut(NSManagedObject *o, int i, id v) { if (o->_v[i] == v) return; [v retain]; [o->_v[i] release]; o->_v[i] = v; }
id CDCopyValue(id v) { return [v isKindOfClass: [NSString class]] || [v isKindOfClass: [NSData class]] ? [[v copy] autorelease] : v; }

static void fire(NSManagedObject *o) {
    if (o->_v) return;
    CDAlloc(o);
    if (!o->_ctx || (o->_f & CDF_GONE)) return;
    if (o->_f & CDF_FIRING) return;
    o->_f |= CDF_FIRING;
    BOOL ok = NO;
    if (o->_ctx->_parent) {
        NSManagedObjectContext *pc = o->_ctx->_parent; __block BOOL found = NO; NSManagedObjectContext *me = o->_ctx;
        [pc performBlockAndWait: ^{
            NSManagedObject *po = [pc objectWithID: o->_oid]; found = po && !(po->_f & CDF_GONE);
            for (int i = 0; i < o->_e->_n; i++) { CDProp *p = &o->_e->_p[i]; if (p->transient) continue; if (p->kind == CDAttr) CDPut(o, i, CDGet(po, i)); else if (p->kind == CDToOne) CDPut(o, i, [CDGet(po, i) objectID]); }
            o->_opt = po->_opt;
        }];
        (void) me; ok = found;
    } else ok = [o->_oid->_store cdLoad: o];
    o->_f &= ~CDF_FIRING;
    if (!ok && !(o->_f & CDF_INS)) o->_f |= CDF_GONE;
    [o awakeFromFetch];
}
static void snapshot(NSManagedObject *o) {
    if (o->_snap || (o->_f & CDF_INS)) return;
    int n = o->_e->_n; o->_snap = calloc(n + 1, sizeof(id));
    for (int i = 0; i < n; i++) o->_snap[i] = o->_e->_p[i].kind == CDToMany ? CDUnloaded : [o->_v[i] retain];
}

static CDDelta *delta(NSManagedObject *o, int i, BOOL make) {
    NSNumber *k = [NSNumber numberWithInt: i]; CDDelta *d = [o->_delta objectForKey: k];
    if (!d && make) { if (!o->_delta) o->_delta = [NSMutableDictionary new]; d = [[CDDelta new] autorelease]; [o->_delta setObject: d forKey: k]; }
    return d;
}
static NSMutableSet *loadMany(NSManagedObject *o, int i) {
    CDProp *p = &o->_e->_p[i];
    id c = p->ordered ? (id) [NSMutableOrderedSet orderedSet] : (id) [NSMutableSet set];
    NSManagedObjectContext *x = o->_ctx;
    if (x && x->_parent) {
        __block NSArray *ids = nil; NSManagedObjectContext *pc = x->_parent;
        [pc performBlockAndWait: ^{ NSMutableArray *a = [NSMutableArray new]; for (NSManagedObject *m in CDGet([pc objectWithID: o->_oid], i)) [a addObject: [m objectID]]; ids = a; }];
        for (NSManagedObjectID *d in ids) [c addObject: [x objectWithID: d]];
        [ids release];
    } else if (x && !o->_oid->_temp) for (NSManagedObjectID *d in [o->_oid->_store cdIDs: o rel: i]) { NSManagedObject *m = [x objectWithID: d]; if (m && !(m->_f & (CDF_DEL | CDF_GONE))) [c addObject: m]; }
    CDDelta *dl = delta(o, i, NO);
    if (dl) { for (id m in dl->add) [c addObject: m]; for (id m in dl->rem) [c removeObject: m]; }
    CDPut(o, i, c);
    return c;
}
id CDGet(NSManagedObject *o, int i) {
    if (!o->_v) fire(o);
    CDProp *p = &o->_e->_p[i]; id v = o->_v[i];
    if (p->kind == CDAttr || !v) {
        if (p->kind == CDToMany && !v) { v = p->ordered ? (id) [NSMutableOrderedSet orderedSet] : (id) [NSMutableSet set]; CDPut(o, i, v); }
        return [[v retain] autorelease];
    }
    if (p->kind == CDToOne) {
        if (object_getClass(v) == [NSManagedObjectID class]) { NSManagedObject *m = [o->_ctx objectWithID: v]; if (m && (m->_f & (CDF_DEL | CDF_GONE))) m = nil; CDPut(o, i, m); v = m; }
    } else if (v == CDUnloaded) v = loadMany(o, i);
    return [[v retain] autorelease];
}

void CDSetRaw(NSManagedObject *o, int i, id x) {
    NSString *k = o->_e->_p[i].name; if (!o->_v) fire(o); CDStep(o, 0, i, o->_v[i], NO);
    [o willChangeValueForKey: k]; CDPut(o, i, x); [o didChangeValueForKey: k];
}
// Ein Objekt in eine zu-n-Beziehung aufnehmen oder daraus lösen; track: Gegenseite mitführen
@interface NSManagedObject (Meldung)
- (void) cdWill: (NSString *) k how: (NSKeyValueSetMutationKind) m objs: (NSSet *) s;
- (void) cdDid: (NSString *) k how: (NSKeyValueSetMutationKind) m objs: (NSSet *) s;
@end
void CDManyRaw(NSManagedObject *o, int i, NSManagedObject *x, BOOL add, BOOL track) {
    CDProp *p = &o->_e->_p[i]; if (!o->_v) fire(o);
    id cur = o->_v[i];
    if (!cur) { CDGet(o, i); cur = o->_v[i]; }
    if (cur != CDUnloaded && [cur containsObject: x] == add) return;
    BOOL ob = observed(o); NSSet *s = ob ? [NSSet setWithObject: x] : nil;
    snapshot(o);
    if (ob && !p->ordered) [o cdWill: p->name how: add ? NSKeyValueUnionSetMutation : NSKeyValueMinusSetMutation objs: s];
    CDDelta *d = delta(o, i, YES); [x retain];
    if (add) { if ([d->rem containsObject: x]) [d->rem removeObject: x]; else [d->add addObject: x]; if (cur != CDUnloaded) [cur addObject: x]; }
    else { if ([d->add containsObject: x]) [d->add removeObject: x]; else [d->rem addObject: x]; if (cur != CDUnloaded) [cur removeObject: x]; }
    CDStep(o, 1, i, x, !add);
    [o->_ctx cdMark: o];
    if (ob && !p->ordered) [o cdDid: p->name how: add ? NSKeyValueUnionSetMutation : NSKeyValueMinusSetMutation objs: s];
    if (track && p->inv) {
        int j = CDIndex(x->_e, p->inv);
        if (j >= 0) {
            if (x->_e->_p[j].kind == CDToMany) CDManyRaw(x, j, o, add, NO);
            else if (add) { NSManagedObject *old = CDGet(x, j); if (old && old != o) CDManyRaw(old, i, x, NO, NO); CDSetRaw(x, j, o); }
            else if (CDGet(x, j) == o) CDSetRaw(x, j, nil);
        }
    }
    [x release];
}
void CDSet(NSManagedObject *o, int i, id v) {
    CDProp *p = &o->_e->_p[i];
    if (v == (id) [NSNull null]) v = nil;
    if (p->kind == CDAttr) { CDSetRaw(o, i, CDCopyValue(v)); return; }
    if (p->kind == CDToMany) {
        id cur = CDGet(o, i); if (cur == v) return;
        if (p->ordered) { NSArray *want = [v isKindOfClass: [NSOrderedSet class]] ? [v array] : [v allObjects]; for (id x in [[[cur array] copy] autorelease]) if (![v containsObject: x]) CDManyRaw(o, i, x, NO, YES); for (id x in want) CDManyRaw(o, i, x, YES, YES); [cur removeAllObjects]; [cur addObjectsFromArray: want]; return; }
        for (id x in [[cur copy] autorelease]) if (![v containsObject: x]) CDManyRaw(o, i, x, NO, YES);
        for (id x in [[v copy] autorelease]) CDManyRaw(o, i, x, YES, YES);
        return;
    }
    NSManagedObject *old = CDGet(o, i); if (old == v) { return; }
    [[old retain] autorelease]; [[v retain] autorelease];
    CDSetRaw(o, i, v);
    if (!p->inv) return;
    if (old) { int j = CDIndex(old->_e, p->inv); if (j >= 0) { if (old->_e->_p[j].kind == CDToMany) CDManyRaw(old, j, o, NO, NO); else CDSetRaw(old, j, nil); } }
    if (v) {
        NSManagedObject *n = v; int j = CDIndex(n->_e, p->inv);
        if (j >= 0) {
            if (n->_e->_p[j].kind == CDToMany) CDManyRaw(n, j, o, YES, NO);
            else { NSManagedObject *prev = CDGet(n, j); if (prev && prev != o) CDSetRaw(prev, i, nil); CDSetRaw(n, j, o); }
        }
    }
}

// Änderbare Sicht auf eine zu-n-Beziehung
@interface CDSetProxy : NSMutableSet { @public NSManagedObject *_o; int _i; } @end
@implementation CDSetProxy
- (void) dealloc { [_o release]; [super dealloc]; }
- (NSUInteger) count { return [CDGet(_o, _i) count]; }
- (id) member: (id) x { return [CDGet(_o, _i) member: x]; }
- (NSEnumerator *) objectEnumerator { return [[[CDGet(_o, _i) copy] autorelease] objectEnumerator]; }
- (void) addObject: (id) x { CDManyRaw(_o, _i, x, YES, YES); }
- (void) removeObject: (id) x { CDManyRaw(_o, _i, x, NO, YES); }
- (Class) classForCoder { return [NSMutableSet class]; }
@end
@interface CDOrderedProxy : NSMutableOrderedSet { @public NSManagedObject *_o; int _i; } @end
@implementation CDOrderedProxy
- (void) dealloc { [_o release]; [super dealloc]; }
- (NSUInteger) count { return [CDGet(_o, _i) count]; }
- (id) objectAtIndex: (NSUInteger) n { return [CDGet(_o, _i) objectAtIndex: n]; }
- (NSUInteger) indexOfObject: (id) x { return [CDGet(_o, _i) indexOfObject: x]; }
- (void) insertObject: (id) x atIndex: (NSUInteger) n { if ([CDGet(_o, _i) containsObject: x]) return; CDManyRaw(_o, _i, x, YES, YES); NSMutableOrderedSet *s = CDGet(_o, _i); [s removeObject: x]; [s insertObject: x atIndex: n]; }
- (void) removeObjectAtIndex: (NSUInteger) n { CDManyRaw(_o, _i, [self objectAtIndex: n], NO, YES); }
- (void) replaceObjectAtIndex: (NSUInteger) n withObject: (id) x { [self removeObjectAtIndex: n]; [self insertObject: x atIndex: n]; }
@end

@implementation NSManagedObject
+ (NSEntityDescription *) entity { return CDEntityForClass(self); }
+ (NSString *) entityName { return [[self entity] name] ?: NSStringFromClass(self); }
+ (NSFetchRequest *) fetchRequest { NSFetchRequest *r = [NSFetchRequest fetchRequestWithEntityName: [self entityName]]; NSEntityDescription *e = [self entity]; if (e) [r setEntity: e]; return r; }
+ (BOOL) contextShouldIgnoreUnmodeledPropertyChanges { return YES; }
+ (BOOL) automaticallyNotifiesObserversForKey: (NSString *) k { NSEntityDescription *e = CDEntityForClass(self); return e && CDIndex(e, k) >= 0 ? NO : [super automaticallyNotifiesObserversForKey: k]; }
+ (BOOL) resolveInstanceMethod: (SEL) s {
    NSEntityDescription *e = CDEntityForClass(self);
    if (!e) return [super resolveInstanceMethod: s];
    const char *cn = sel_getName(s); size_t l = strlen(cn); int colons = 0; for (size_t i = 0; i < l; i++) colons += cn[i] == ':';
    NSString *n = [NSString stringWithUTF8String: cn];
    if (colons == 0) {
        if (CDIndex(e, n) >= 0) return install(self, s, n, NO, typeOf(self, n));
        if (!strncmp(cn, "primitive", 9)) {
            NSString *k = [n substringFromIndex: 9]; if (CDIndex(e, k) < 0) k = lower1(k);
            if (CDIndex(e, k) >= 0) { noteKey(s, k); return class_addMethod(self, s, (IMP) primGet, "@@:"); }
        }
        if (!strncmp(cn, "is", 2)) { NSString *k = lower1([n substringFromIndex: 2]); if (CDIndex(e, k) >= 0) return install(self, s, k, NO, typeOf(self, k)); }
    } else if (colons == 1 && cn[l - 1] == ':') {
        NSString *m = [n substringToIndex: l - 1];
        if (!strncmp(cn, "setPrimitive", 12)) {
            NSString *k = [m substringFromIndex: 12]; if (CDIndex(e, k) < 0) k = lower1(k);
            if (CDIndex(e, k) >= 0) { noteKey(s, k); return class_addMethod(self, s, (IMP) primSet, "v@:@"); }
        } else if (!strncmp(cn, "set", 3)) {
            NSString *k = [m substringFromIndex: 3]; if (CDIndex(e, k) < 0) k = lower1(k);
            if (CDIndex(e, k) >= 0) return install(self, s, k, YES, typeOf(self, k));
        }
        BOOL add = !strncmp(cn, "add", 3), rem = !strncmp(cn, "remove", 6);
        if (add || rem) {
            NSString *k = lower1([m substringFromIndex: add ? 3 : 6]); int i = CDIndex(e, k);
            if (i >= 0 && e->_p[i].kind == CDToMany) { noteKey(s, k); return class_addMethod(self, s, add ? (IMP) manyAddN : (IMP) manyRemN, "v@:@"); }
            if ([k hasSuffix: @"Object"]) { k = [k substringToIndex: [k length] - 6]; i = CDIndex(e, k); if (i >= 0 && e->_p[i].kind == CDToMany) { noteKey(s, k); return class_addMethod(self, s, add ? (IMP) manyAdd1 : (IMP) manyRem1, "v@:@"); } }
        }
    }
    // @property (getter=…, setter=…)
    unsigned cnt; for (Class c = self; c && c != [NSManagedObject class]; c = class_getSuperclass(c)) {
        objc_property_t *ps = class_copyPropertyList(c, &cnt); BOOL hit = NO;
        for (unsigned i = 0; i < cnt && !hit; i++) {
            char *g = property_copyAttributeValue(ps[i], "G"), *st = property_copyAttributeValue(ps[i], "S"); NSString *k = [NSString stringWithUTF8String: property_getName(ps[i])];
            if (((g && !strcmp(g, cn)) || (st && !strcmp(st, cn))) && CDIndex(e, k) >= 0) hit = install(self, s, k, st && !strcmp(st, cn), typeOf(self, k));
            free(g); free(st);
        }
        free(ps); if (hit) return YES;
    }
    return [super resolveInstanceMethod: s];
}
- (id) initWithEntity: (NSEntityDescription *) e insertIntoManagedObjectContext: (NSManagedObjectContext *) c {
    if (!e) { [self release]; [NSException raise: NSInvalidArgumentException format: @"An NSManagedObject must have a valid NSEntityDescription."]; }
    if (!(self = [super init])) return nil;
    CDFreeze(e); _e = e; _oid = [CDTempID(e) retain];
    CDAlloc(self);
    for (int i = 0; i < e->_n; i++) if (e->_p[i].kind == CDAttr) _v[i] = [((NSAttributeDescription *) e->_p[i].d)->_default retain]; else if (e->_p[i].kind == CDToMany) _v[i] = e->_p[i].ordered ? (id) [NSMutableOrderedSet new] : (id) [NSMutableSet new];
    if (c) { [c insertObject: self]; }
    return self;
}
- (id) initWithContext: (NSManagedObjectContext *) c {
    NSEntityDescription *e = nil; NSString *n = NSStringFromClass([self class]);
    for (NSEntityDescription *x in [[[c persistentStoreCoordinator] managedObjectModel] entities]) if ([[x managedObjectClassName] isEqualToString: n]) { e = x; break; }
    return [self initWithEntity: e ?: [[self class] entity] insertIntoManagedObjectContext: c];
}
- (void) dealloc { freeVals(self, &_v); freeVals(self, &_snap); [_delta release]; [_oid release]; [super dealloc]; }
- (NSManagedObjectContext *) managedObjectContext { return _ctx; }
- (NSEntityDescription *) entity { return _e; }
- (NSManagedObjectID *) objectID { return [[_oid retain] autorelease]; }
- (NSUInteger) hash { return (NSUInteger) self >> 4; }
- (BOOL) isEqual: (id) o { return o == self; }
- (BOOL) isInserted { return (_f & CDF_INS) != 0; }
- (BOOL) isUpdated { return (_f & CDF_UPD) != 0; }
- (BOOL) isDeleted { return (_f & CDF_DEL) != 0; }
- (BOOL) hasChanges { return (_f & (CDF_INS | CDF_UPD | CDF_DEL)) != 0; }
- (BOOL) hasPersistentChangedValues { return (_f & CDF_INS) || [[self changedValues] count] > 0; }
- (BOOL) isFault { return _v == NULL; }
- (NSUInteger) faultingState { return _v == NULL; }
- (BOOL) hasFaultForRelationshipNamed: (NSString *) k { int i = need(self, k); return !_v || _v[i] == CDUnloaded || (_v[i] && object_getClass(_v[i]) == [NSManagedObjectID class]); }
- (NSArray *) objectIDsForRelationshipNamed: (NSString *) k {
    int i = need(self, k); if (!_v) fire(self);
    if (_v[i] == CDUnloaded && !_ctx->_parent && !delta(self, i, NO)) return [_oid->_store cdIDs: self rel: i] ?: [NSArray array];
    id v = CDGet(self, i); if (_e->_p[i].kind == CDToOne) return v ? [NSArray arrayWithObject: [v objectID]] : [NSArray array];
    NSMutableArray *a = [NSMutableArray array]; for (NSManagedObject *m in v) [a addObject: [m objectID]]; return a;
}
- (void) willAccessValueForKey: (NSString *) k { if (!_v) fire(self); }
- (void) didAccessValueForKey: (NSString *) k {}
- (void) willChangeValueForKey: (NSString *) k { if (CDIndex(_e, k) >= 0) { if (!_v) fire(self); snapshot(self); } if (observed(self)) [super willChangeValueForKey: k]; }
- (void) didChangeValueForKey: (NSString *) k { int i = CDIndex(_e, k); if (i >= 0 && !_e->_p[i].transient) [_ctx cdMark: self]; if (observed(self)) [super didChangeValueForKey: k]; }
- (void) cdWill: (NSString *) k how: (NSKeyValueSetMutationKind) m objs: (NSSet *) s { [super willChangeValueForKey: k withSetMutation: m usingObjects: s]; }
- (void) cdDid: (NSString *) k how: (NSKeyValueSetMutationKind) m objs: (NSSet *) s { [super didChangeValueForKey: k withSetMutation: m usingObjects: s]; }
- (void) willChangeValueForKey: (NSString *) k withSetMutation: (NSKeyValueSetMutationKind) m usingObjects: (NSSet *) s { if (CDIndex(_e, k) >= 0) { if (!_v) fire(self); snapshot(self); } if (observed(self)) [super willChangeValueForKey: k withSetMutation: m usingObjects: s]; }
// Die App hat ihre Menge (primitive…) schon selbst geändert: nur Buchführung und Gegenseite nachziehen
- (void) didChangeValueForKey: (NSString *) k withSetMutation: (NSKeyValueSetMutationKind) m usingObjects: (NSSet *) s {
    int i = CDIndex(_e, k);
    if (i >= 0 && _e->_p[i].kind == CDToMany && (m == NSKeyValueUnionSetMutation || m == NSKeyValueMinusSetMutation)) {
        BOOL add = m == NSKeyValueUnionSetMutation; id cur = CDGet(self, i);
        for (id x in [[s copy] autorelease]) { if (add) [cur removeObject: x]; else [cur addObject: x]; CDManyRaw(self, i, x, add, YES); }
    }
    if (observed(self)) [super didChangeValueForKey: k withSetMutation: m usingObjects: s];
}
- (id) primitiveValueForKey: (NSString *) k { return CDGet(self, need(self, k)); }
- (void) setPrimitiveValue: (id) v forKey: (NSString *) k {
    int i = need(self, k); if (!_v) fire(self); if (v == (id) [NSNull null]) v = nil;
    if (_e->_p[i].kind == CDToMany) v = _e->_p[i].ordered ? (id) [[v mutableCopy] autorelease] : (id) [NSMutableSet setWithSet: v ?: [NSSet set]];
    CDPut(self, i, CDCopyValue(v));
}
static IMP impFor(id o, SEL s) { Method m = s ? class_getInstanceMethod(object_getClass(o), s) : NULL; return m ? method_getImplementation(m) : NULL; }
- (id) valueForKey: (NSString *) k {
    int i = CDIndex(_e, k);
    if (i < 0) { if ([k isEqualToString: @"self"]) return self; return [super valueForKey: k]; }
    IMP f = impFor(self, NSSelectorFromString(k));
    if (!f || f == (IMP) getObj) return CDGet(self, i);
    return [super valueForKey: k];
}
- (void) setValue: (id) v forKey: (NSString *) k {
    int i = CDIndex(_e, k); if (i < 0) { [super setValue: v forKey: k]; return; }
    IMP f = impFor(self, NSSelectorFromString([NSString stringWithFormat: @"set%@%@:", [[k substringToIndex: 1] uppercaseString], [k substringFromIndex: 1]]));
    BOOL ours = !f || f == (IMP) setObj || f == (IMP) setC || f == (IMP) setB || f == (IMP) setS || f == (IMP) setI || f == (IMP) setQ || f == (IMP) setF || f == (IMP) setD;
    if (ours) CDSet(self, i, v); else [super setValue: v forKey: k];
}
- (id) valueForUndefinedKey: (NSString *) k { return CDIndex(_e, k) >= 0 ? CDGet(self, CDIndex(_e, k)) : [super valueForUndefinedKey: k]; }
- (NSMutableSet *) mutableSetValueForKey: (NSString *) k {
    int i = CDIndex(_e, k); if (i < 0 || _e->_p[i].kind != CDToMany) return [super mutableSetValueForKey: k];
    CDSetProxy *p = [[[CDSetProxy alloc] init] autorelease]; p->_o = [self retain]; p->_i = i; return p;
}
- (NSMutableOrderedSet *) mutableOrderedSetValueForKey: (NSString *) k {
    int i = CDIndex(_e, k); if (i < 0 || _e->_p[i].kind != CDToMany) return [super mutableOrderedSetValueForKey: k];
    CDOrderedProxy *p = [[[CDOrderedProxy alloc] init] autorelease]; p->_o = [self retain]; p->_i = i; return p;
}
static id outside(id v) { return v ?: (id) [NSNull null]; }
- (NSDictionary *) changedValues {
    NSMutableDictionary *d = [NSMutableDictionary dictionary]; if (!_v) return d;
    for (int i = 0; i < _e->_n; i++) {
        CDProp *p = &_e->_p[i]; if (p->transient) continue;
        if (p->kind == CDToMany) { CDDelta *x = delta(self, i, NO); if (x && ([x->add count] || [x->rem count])) [d setObject: [[CDGet(self, i) copy] autorelease] forKey: p->name]; continue; }
        if (_f & CDF_INS) { if (_v[i]) [d setObject: outside(CDGet(self, i)) forKey: p->name]; continue; }
        if (!_snap) continue;
        id a = _snap[i], b = _v[i]; if (a == b) continue;
        if (p->kind == CDToOne) { id x = [a isKindOfClass: [NSManagedObject class]] ? [a objectID] : a, y = [b isKindOfClass: [NSManagedObject class]] ? [b objectID] : b; if (x == y || [x isEqual: y]) continue; }
        else if ([a isEqual: b]) continue;
        [d setObject: outside(CDGet(self, i)) forKey: p->name];
    }
    return d;
}
- (NSDictionary *) changedValuesForCurrentEvent { return [self changedValues]; }
- (NSDictionary *) committedValuesForKeys: (NSArray *) ks {
    NSMutableDictionary *d = [NSMutableDictionary dictionary]; if (!_v) fire(self);
    for (NSString *k in ks ?: [[_e propertiesByName] allKeys]) {
        int i = CDIndex(_e, k); if (i < 0 || _e->_p[i].kind == CDFetched) continue; CDProp *p = &_e->_p[i]; id v;
        if (_f & CDF_INS) v = nil;
        else if (p->kind == CDToMany) { NSMutableSet *s = [NSMutableSet set]; for (id x in CDGet(self, i)) [s addObject: x]; CDDelta *x = delta(self, i, NO); if (x) { [s minusSet: x->add]; [s unionSet: x->rem]; } v = s; }
        else if (_snap) { v = _snap[i]; if ([v isKindOfClass: [NSManagedObjectID class]]) v = [_ctx objectWithID: v]; }
        else v = CDGet(self, i);
        [d setObject: outside(v) forKey: k];
    }
    return d;
}
- (NSDictionary *) dictionaryWithValuesForKeys: (NSArray *) ks { NSMutableDictionary *d = [NSMutableDictionary dictionary]; for (NSString *k in ks) [d setObject: outside([self valueForKey: k]) forKey: k]; return d; }
- (void) setValuesForKeysWithDictionary: (NSDictionary *) d { for (NSString *k in d) { id v = [d objectForKey: k]; [self setValue: v == [NSNull null] ? nil : v forKey: k]; } }
- (void) awakeFromFetch {}
- (void) awakeFromInsert {}
- (void) awakeFromSnapshotEvents: (NSUInteger) f {}
- (void) prepareForDeletion {}
- (void) willSave {}
- (void) didSave {}
- (void) willTurnIntoFault {}
- (void) didTurnIntoFault {}
- (BOOL) validateValue: (id *) v forKey: (NSString *) k error: (NSError **) e {
    int i = CDIndex(_e, k); if (i < 0) return [super validateValue: v forKey: k error: e];
    CDProp *p = &_e->_p[i]; BOOL empty = !*v || (p->kind == CDToMany && [*v count] == 0);
    if (!p->d->_optional && empty) { if (e) *e = CDError(CDErrMandatory, [NSString stringWithFormat: @"%@ is a required value.", k], [NSDictionary dictionaryWithObjectsAndKeys: k, @"NSValidationErrorKey", self, @"NSValidationErrorObject", nil]); return NO; }
    if (!empty) for (NSPredicate *q in p->d->_valPreds) if (![q evaluateWithObject: *v]) { if (e) *e = CDError(1550, [NSString stringWithFormat: @"The operation couldn’t be completed. (%@)", k], [NSDictionary dictionaryWithObjectsAndKeys: k, @"NSValidationErrorKey", self, @"NSValidationErrorObject", q, @"NSValidationErrorPredicate", *v, @"NSValidationErrorValue", nil]); return NO; }
    SEL s = NSSelectorFromString([NSString stringWithFormat: @"validate%@%@:error:", [[k substringToIndex: 1] uppercaseString], [k substringFromIndex: 1]]);
    if ([self respondsToSelector: s]) return ((BOOL (*)(id, SEL, id *, NSError **)) objc_msgSend)(self, s, v, e);
    return YES;
}
- (BOOL) cdValidate: (NSError **) e {
    NSMutableArray *errs = [NSMutableArray array];
    for (int i = 0; i < _e->_n; i++) { CDProp *p = &_e->_p[i]; if (p->transient || p->kind == CDFetched || (p->kind == CDToMany && _v[i] == CDUnloaded)) continue; id v = CDGet(self, i); NSError *x = nil; if (![self validateValue: &v forKey: p->name error: &x]) [errs addObject: x ?: CDError(CDErrValidation, p->name, nil)]; }
    if ([errs count] == 0) return YES;
    if (e) *e = [errs count] == 1 ? [errs objectAtIndex: 0] : CDError(CDErrValidation, @"Multiple validation errors occurred.", [NSDictionary dictionaryWithObject: errs forKey: @"NSDetailedErrors"]);
    return NO;
}
- (BOOL) validateForInsert: (NSError **) e { return [self cdValidate: e]; }
- (BOOL) validateForUpdate: (NSError **) e { return [self cdValidate: e]; }
- (BOOL) validateForDelete: (NSError **) e {
    for (int i = 0; i < _e->_n; i++) if (_e->_p[i].kind != CDAttr && _e->_p[i].kind != CDFetched && ((NSRelationshipDescription *) _e->_p[i].d)->_rule == CDDeny) {
        id v = CDGet(self, i); BOOL some = _e->_p[i].kind == CDToMany ? [v count] > 0 : v != nil;
        if (some) { if (e) *e = CDError(CDErrDeny, [NSString stringWithFormat: @"Items cannot be deleted from %@.", _e->_p[i].name], [NSDictionary dictionaryWithObjectsAndKeys: _e->_p[i].name, @"NSValidationErrorKey", self, @"NSValidationErrorObject", nil]); return NO; }
    }
    return YES;
}
- (id) copyWithZone: (NSZone *) z { return [self retain]; }
- (NSString *) description { return [NSString stringWithFormat: @"<%@: %p> (entity: %@; id: %@; data: %@)", [self class], self, [_e name], _oid, _v ? [self cdDump] : @"<fault>"]; }
- (NSDictionary *) cdDump {
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    for (int i = 0; i < _e->_n; i++) { id v = _v[i]; if (v == CDUnloaded) v = @"<relationship fault>"; else if ([v isKindOfClass: [NSManagedObject class]]) v = [v objectID]; else if (_e->_p[i].kind == CDToMany) v = [NSString stringWithFormat: @"%lu Objekte", (unsigned long) [v count]]; [d setObject: v ?: @"nil" forKey: _e->_p[i].name]; }
    return d;
}
@end

// NSManagedObjectContext
#import "CD.h"

static const char ownQueue;

void CDRegister(NSManagedObjectContext *c, NSManagedObject *o) { if (o->_oid) CFDictionarySetValue(c->_reg, o->_oid, o); }
static void dropObj(const void *k, const void *v, void *x) { NSManagedObject *o = (id) v; (void) k; (void) x; CDClear(o); o->_ctx = nil; }
static NSSet *names(NSArray *a) { NSMutableSet *s = [NSMutableSet set]; for (NSEntityDescription *e in a) [s addObject: e->_name]; return s; }

void CDStep(NSManagedObject *o, int kind, int i, id x, BOOL add) {
    NSManagedObjectContext *c = o->_ctx; if (!c || !c->_undo || ![c->_undo isUndoRegistrationEnabled] || (o->_f & CDF_FIRING)) return;
    if (!c->_steps) c->_steps = [NSMutableArray new];
    [c->_steps addObject: [NSArray arrayWithObjects: o, [NSNumber numberWithInt: kind], [NSNumber numberWithInt: i], [NSNumber numberWithBool: add], x, nil]];
}
@implementation NSManagedObjectContext
- (id) init { return [self initWithConcurrencyType: 0]; }
- (id) initWithCoder: (NSCoder *) c { return [self initWithConcurrencyType: 0]; }
- (void) encodeWithCoder: (NSCoder *) c {}
- (id) initWithConcurrencyType: (NSUInteger) t {
    if (!(self = [super init])) return nil;
    _ctype = t; _lock = [NSRecursiveLock new];
    _reg = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    _ins = [NSMutableSet new]; _upd = [NSMutableSet new]; _del = [NSMutableSet new]; _nI = [NSMutableSet new]; _nU = [NSMutableSet new]; _nD = [NSMutableSet new]; _nR = [NSMutableSet new];
    _delInacc = YES; _stale = -1; _propagates = YES;
    if (t == 1) { _q = dispatch_queue_create("NSManagedObjectContext", DISPATCH_QUEUE_SERIAL); dispatch_queue_set_specific(_q, &ownQueue, self, NULL); }
    else if (t == 2) { _q = dispatch_get_main_queue(); }
    _policy = [[NSMergePolicy alloc] initWithMergeType: 0];
    return self;
}
- (void) dealloc {
    CFDictionaryApplyFunction(_reg, dropObj, NULL);
    for (NSManagedObject *o in _ins) o->_ctx = nil;
    CFRelease(_reg);
    [_ins release]; [_upd release]; [_del release]; [_nI release]; [_nU release]; [_nD release]; [_nR release];
    if (_ctype == 1) dispatch_release(_q);
    [_psc release]; [_parent release]; [_lock release]; [_info release]; [_name release]; [_author release]; [_policy release]; [_undo removeAllActionsWithTarget: self]; [_undo release]; [_steps release]; [_assign release]; [_tok release];
    [super dealloc];
}
- (void) lock { [_lock lock]; }
- (void) unlock { [_lock unlock]; }
- (BOOL) tryLock { return [_lock tryLock]; }
- (NSUInteger) concurrencyType { return _ctype; }
- (NSPersistentStoreCoordinator *) persistentStoreCoordinator { NSManagedObjectContext *c = self; while (c->_parent) c = c->_parent; return c->_psc; }
- (void) setPersistentStoreCoordinator: (NSPersistentStoreCoordinator *) p { if (p == _psc) return; [p retain]; [_psc release]; _psc = p; [p cdAttach: self]; }
- (NSManagedObjectContext *) parentContext { return _parent; }
- (void) setParentContext: (NSManagedObjectContext *) p { [p retain]; [_parent release]; _parent = p; [[self persistentStoreCoordinator] cdAttach: self]; }
- (NSMutableDictionary *) userInfo { if (!_info) _info = [NSMutableDictionary new]; return _info; }
- (NSString *) name { return _name; }
- (void) setName: (NSString *) n { n = [n copy]; [_name release]; _name = n; }
- (NSString *) transactionAuthor { return _author; }
- (void) setTransactionAuthor: (NSString *) n { n = [n copy]; [_author release]; _author = n; }
- (id) mergePolicy { return _policy; }
- (void) setMergePolicy: (id) p { p = p ? [p retain] : [[NSMergePolicy alloc] initWithMergeType: 0]; [_policy release]; _policy = p; }
- (NSUndoManager *) undoManager { return _undo; }
- (void) setUndoManager: (NSUndoManager *) u { [u retain]; [_undo release]; _undo = u; }
- (void) undo { [self processPendingChanges]; [_undo undo]; }
- (void) redo { [self processPendingChanges]; [_undo redo]; }
- (BOOL) propagatesDeletesAtEndOfEvent { return _propagates; }
- (void) setPropagatesDeletesAtEndOfEvent: (BOOL) b { _propagates = b; }
- (BOOL) retainsRegisteredObjects { return _retainsReg; }
- (void) setRetainsRegisteredObjects: (BOOL) b { _retainsReg = b; }
- (BOOL) shouldDeleteInaccessibleFaults { return _delInacc; }
- (void) setShouldDeleteInaccessibleFaults: (BOOL) b { _delInacc = b; }
- (NSTimeInterval) stalenessInterval { return _stale; }
- (void) setStalenessInterval: (NSTimeInterval) t { _stale = t; }
- (BOOL) automaticallyMergesChangesFromParent { return _auto; }
- (void) setAutomaticallyMergesChangesFromParent: (BOOL) b { _auto = b; }
- (BOOL) commitEditing { return YES; }
- (void) discardEditing {}
- (id) queryGenerationToken { return _tok; }
- (BOOL) setQueryGenerationFromToken: (id) t error: (NSError **) e { [t retain]; [_tok release]; _tok = t; return YES; }
- (id) _delegate { return nil; }
- (void) observeValueForKeyPath: (NSString *) k ofObject: (id) o change: (NSDictionary *) c context: (void *) x {}

// --- Warteschlange ---
- (void) cdRun: (void (^)(void)) b { NSAutoreleasePool *p = [NSAutoreleasePool new]; b(); [self processPendingChanges]; [p release]; }
- (void) performBlock: (void (^)(void)) b {
    if (_ctype == 0) [NSException raise: NSInvalidArgumentException format: @"Can only use -performBlock: on an NSManagedObjectContext that was created with a queue."];
    b = [b copy]; [self retain];
    dispatch_async(_q, ^{ [self cdRun: b]; [b release]; [self release]; });
}
- (void) performBlockAndWait: (void (^)(void)) b {
    if (_ctype == 0 || (_ctype == 2 && [NSThread isMainThread]) || (_ctype == 1 && dispatch_get_specific(&ownQueue) == self)) { b(); return; }
    dispatch_sync(_q, ^{ [self cdRun: b]; });
}

// --- Register ---
- (NSSet *) registeredObjects { CFIndex n = CFDictionaryGetCount(_reg); id *v = malloc(n * sizeof(id) + 8); CFDictionaryGetKeysAndValues(_reg, NULL, (const void **) v); NSSet *s = [NSSet setWithObjects: v count: n]; free(v); return s; }
- (NSSet *) insertedObjects { return [NSSet setWithSet: _ins]; }
- (NSSet *) updatedObjects { return [NSSet setWithSet: _upd]; }
- (NSSet *) deletedObjects { return [NSSet setWithSet: _del]; }
- (BOOL) hasChanges { return [_ins count] || [_upd count] || [_del count]; }
- (NSManagedObject *) objectRegisteredForID: (NSManagedObjectID *) i { return i ? [[(id) CFDictionaryGetValue(_reg, i) retain] autorelease] : nil; }
- (NSManagedObject *) objectWithID: (NSManagedObjectID *) i {
    if (!i) return nil;
    NSManagedObject *o = (id) CFDictionaryGetValue(_reg, i);
    if (o) return [[o retain] autorelease];
    o = CDNewObject(i->_ent, self, i); CDRegister(self, o);
    return [o autorelease];
}
- (NSManagedObject *) existingObjectWithID: (NSManagedObjectID *) i error: (NSError **) e {
    NSManagedObject *o = [self objectWithID: i];
    if (o && !(o->_f & (CDF_GONE | CDF_DEL))) { [o willAccessValueForKey: nil]; if (!(o->_f & CDF_GONE)) return o; }
    if (o && (o->_f & CDF_GONE)) CFDictionaryRemoveValue(_reg, i);
    if (e) *e = CDError(133000, @"An error occurred while attempting to load an object.", nil);
    return nil;
}
- (void) assignObject: (NSManagedObject *) o toPersistentStore: (NSPersistentStore *) s { if (!_assign) _assign = [NSMutableDictionary new]; if (s) [_assign setObject: s forKey: [NSValue valueWithNonretainedObject: o]]; }
- (NSPersistentStore *) cdStore: (NSManagedObject *) o { return o->_oid->_temp ? ([_assign objectForKey: [NSValue valueWithNonretainedObject: o]] ?: CDStoreFor(_psc, o->_e)) : o->_oid->_store; }
- (BOOL) obtainPermanentIDsForObjects: (NSArray *) a error: (NSError **) e {
    if (_parent) { __block BOOL ok = YES; return ok; }
    for (NSManagedObject *o in a) {
        if (!o->_oid->_temp) continue;
        NSPersistentStore *s = [self cdStore: o]; if (!s) { if (e) *e = CDError(CDErrSave, @"Kein Speicher für diese Entität.", nil); return NO; }
        [self cdRekey: o to: CDMakeID(s, o->_e, [s cdNextPK: o->_e])];
    }
    return YES;
}
- (void) cdRekey: (NSManagedObject *) o to: (NSManagedObjectID *) i {
    [o retain]; CFDictionaryRemoveValue(_reg, o->_oid); [i retain]; [o->_oid release]; o->_oid = i; CDRegister(self, o); [o release];
}

// --- Änderungen ---
- (void) cdSchedule {
    if (_sched) return; _sched = YES;
    if (_ctype == 1) { [self retain]; dispatch_async(_q, ^{ [self processPendingChanges]; [self release]; }); }
    else [self performSelector: @selector(cdLater) withObject: nil afterDelay: 0 inModes: [NSArray arrayWithObjects: NSRunLoopCommonModes, nil]];
}
- (void) cdLater { [self processPendingChanges]; }
- (void) cdMark: (NSManagedObject *) o {
    if (o->_f & (CDF_DEL | CDF_GONE)) return;
    if (!(o->_f & CDF_INS)) { if (!(o->_f & CDF_UPD)) { o->_f |= CDF_UPD; [_upd addObject: o]; } }
    if (!(o->_f & CDF_INS) || ![_nI containsObject: o]) [_nU addObject: o];
    [self cdSchedule];
}
- (void) insertObject: (NSManagedObject *) o {
    if (o->_f & CDF_INS && o->_ctx == self) return;
    o->_ctx = self; o->_f = (o->_f & ~(CDF_DEL | CDF_GONE)) | CDF_INS;
    [_ins addObject: o]; [_nI addObject: o]; [_nD removeObject: o]; CDRegister(self, o); [self cdSchedule]; CDStep(o, 2, 0, nil, NO);
    if (!_undoing) [o awakeFromInsert];
}
- (void) deleteObject: (NSManagedObject *) o {
    if (!o || (o->_f & CDF_DEL)) return;
    if (o->_ctx != self) [NSException raise: NSInvalidArgumentException format: @"An NSManagedObjectContext cannot delete objects in other contexts."];
    [[o retain] autorelease]; [o willAccessValueForKey: nil]; [o prepareForDeletion];
    o->_f |= CDF_DEL;
    NSEntityDescription *e = o->_e;
    for (int i = 0; i < e->_n; i++) {
        CDProp *p = &e->_p[i]; if ((p->kind != CDToOne && p->kind != CDToMany) || p->transient) continue;
        NSUInteger rule = ((NSRelationshipDescription *) p->d)->_rule; if (rule == CDNoAction || rule == CDDeny) continue;
        id v; // unbekannte Gegenstücke einer n:m-Beziehung nicht laden, nur bereits angemeldete lösen (die Datei räumt cdSave)
        if (p->kind == CDToMany && rule == CDNullify && o->_v[i] == CDUnloaded && !_parent && p->inv && ((NSRelationshipDescription *) p->d)->_inv && [((NSRelationshipDescription *) p->d)->_inv isToMany]) {
            NSMutableArray *a = [NSMutableArray array];
            for (NSManagedObjectID *x in [o->_oid->_store cdIDs: o rel: i]) { NSManagedObject *m = [self objectRegisteredForID: x]; if (m && m->_v) [a addObject: m]; }
            v = a;
        } else v = CDGet(o, i);
        if (!v) continue;
        for (NSManagedObject *d in p->kind == CDToOne ? [NSArray arrayWithObject: v] : [[v copy] autorelease]) {
            if (rule == CDCascade) { [self deleteObject: d]; continue; }
            int j = p->inv ? CDIndex(d->_e, p->inv) : -1; if (j < 0 || (d->_f & CDF_DEL)) continue;
            if (d->_e->_p[j].kind == CDToMany) CDManyRaw(d, j, o, NO, NO);
            else if (CDGet(d, j) == o) CDSetRaw(d, j, nil);
        }
    }
    CDStep(o, 3, 0, nil, NO); [_upd removeObject: o]; [_nU removeObject: o]; o->_f &= ~CDF_UPD;
    if (o->_f & CDF_INS) { o->_f &= ~CDF_INS; [_ins removeObject: o]; if ([_nI containsObject: o]) [_nI removeObject: o]; else [_nD addObject: o]; CFDictionaryRemoveValue(_reg, o->_oid); }
    else { [_del addObject: o]; [_nD addObject: o]; }
    [self cdSchedule];
}
- (void) cdUndelete: (NSManagedObject *) o {
    o->_f &= ~CDF_DEL; if ([_nD containsObject: o]) [_nD removeObject: o]; else [_nI addObject: o];
    if ([_del containsObject: o]) { [_del removeObject: o]; if (o->_snap || o->_delta) { o->_f |= CDF_UPD; [_upd addObject: o]; } }
    else { o->_f |= CDF_INS; [_ins addObject: o]; CDRegister(self, o); } // auch ein schon gelöscht gesichertes kommt als neues zurück
    CDStep(o, 2, 0, nil, NO); [self cdSchedule];
}
- (void) cdReplay: (NSArray *) a { // von hinten nach vorn; was dabei geschieht, ergibt die Schritte für die Gegenrichtung
    [self processPendingChanges]; _undoing = YES;
    for (NSArray *s in [a reverseObjectEnumerator]) { NSManagedObject *o = [s objectAtIndex: 0]; int i = [[s objectAtIndex: 2] intValue]; id x = [s count] > 4 ? [s objectAtIndex: 4] : nil;
        switch ([[s objectAtIndex: 1] intValue]) { case 0: CDSetRaw(o, i, x); break; case 1: CDManyRaw(o, i, x, [[s objectAtIndex: 3] boolValue], NO); break; case 2: [self deleteObject: o]; break; case 3: [self cdUndelete: o]; break; } }
    _undoing = NO; [self processPendingChanges];
}
- (void) detectConflictsForObject: (NSManagedObject *) o {}
- (void) processPendingChanges {
    _sched = NO; if (_busy) return; if ([_steps count]) { [_undo registerUndoWithTarget: self selector: @selector(cdReplay:) object: _steps]; [_steps release]; _steps = nil; } _busy = YES;
    @try {
        while ([_nI count] || [_nU count] || [_nD count] || [_nR count]) {
            NSMutableDictionary *d = [NSMutableDictionary dictionary]; NSSet *i = [NSSet setWithSet: _nI], *u = [NSSet setWithSet: _nU], *x = [NSSet setWithSet: _nD], *r = [NSSet setWithSet: _nR];
            [_nI removeAllObjects]; [_nU removeAllObjects]; [_nD removeAllObjects]; [_nR removeAllObjects];
            if ([i count]) [d setObject: i forKey: NSInsertedObjectsKey];
            if ([u count]) [d setObject: u forKey: NSUpdatedObjectsKey];
            if ([x count]) [d setObject: x forKey: NSDeletedObjectsKey];
            if ([r count]) [d setObject: r forKey: NSRefreshedObjectsKey];
            [[NSNotificationCenter defaultCenter] postNotificationName: @"NSObjectsChangedInManagingContextNotification" object: self userInfo: d];
        }
    } @finally { _busy = NO; }
}
- (void) refreshObject: (NSManagedObject *) o mergeChanges: (BOOL) keep {
    if (!o || (o->_f & (CDF_INS | CDF_DEL)) || !o->_v) return;
    if (keep && (o->_f & CDF_UPD)) {
        NSDictionary *ch = [[[o changedValues] retain] autorelease]; NSMutableArray *ds = [NSMutableArray array];
        for (NSNumber *k in o->_delta) [ds addObject: [NSArray arrayWithObjects: k, [o->_delta objectForKey: k], nil]];
        [o willTurnIntoFault]; CDClear(o); [_upd removeObject: o]; [o didTurnIntoFault];
        for (NSString *k in ch) { int i = CDIndex(o->_e, k); if (o->_e->_p[i].kind == CDToMany) continue; id v = [ch objectForKey: k]; [o willChangeValueForKey: k]; CDPut(o, i, v == [NSNull null] ? nil : v); [o didChangeValueForKey: k]; }
        for (NSArray *a in ds) { CDDelta *d = [a objectAtIndex: 1]; int i = [[a objectAtIndex: 0] intValue]; for (id x in d->add) CDManyRaw(o, i, x, YES, NO); for (id x in d->rem) CDManyRaw(o, i, x, NO, NO); }
    } else {
        NSMutableArray *ks = nil;
        if ([o observationInfo]) { ks = [NSMutableArray array]; for (int i = 0; i < o->_e->_n; i++) [ks addObject: o->_e->_p[i].name]; for (NSString *k in ks) [o willChangeValueForKey: k]; [o->_ctx->_nU removeObject: o]; }
        [o willTurnIntoFault]; CDClear(o); [_upd removeObject: o]; [_nU removeObject: o]; [o didTurnIntoFault];
        if (ks) { for (NSString *k in ks) [o didChangeValueForKey: k]; CDClean(o); [_upd removeObject: o]; [_nU removeObject: o]; }
    }
    [_nR addObject: o]; [self cdSchedule];
}
- (void) refreshAllObjects { for (NSManagedObject *o in [self registeredObjects]) [self refreshObject: o mergeChanges: YES]; }
- (void) reset {
    [_steps release]; _steps = nil; [_undo removeAllActionsWithTarget: self];
    CFDictionaryApplyFunction(_reg, dropObj, NULL);
    for (NSManagedObject *o in _ins) o->_ctx = nil;
    CFDictionaryRemoveAllValues(_reg); [_ins removeAllObjects]; [_upd removeAllObjects]; [_del removeAllObjects]; [_nI removeAllObjects]; [_nU removeAllObjects]; [_nD removeAllObjects]; [_nR removeAllObjects]; [_assign removeAllObjects];
    [[NSNotificationCenter defaultCenter] postNotificationName: @"NSObjectsChangedInManagingContextNotification" object: self userInfo: [NSDictionary dictionaryWithObject: [NSSet set] forKey: NSInvalidatedAllObjectsKey]];
}
- (void) rollback {
    [_steps release]; _steps = nil; [_undo removeAllActionsWithTarget: self]; NSUndoManager *um = _undo; _undo = nil;
    for (NSManagedObject *o in [_ins allObjects]) { CFDictionaryRemoveValue(_reg, o->_oid); o->_f &= ~CDF_INS; o->_ctx = nil; [_nD addObject: o]; [_nI removeObject: o]; }
    [_ins removeAllObjects];
    for (NSManagedObject *o in [_del allObjects]) { o->_f &= ~CDF_DEL; CDClear(o); [_nI addObject: o]; [_nD removeObject: o]; }
    [_del removeAllObjects];
    for (NSManagedObject *o in [_upd allObjects]) [self refreshObject: o mergeChanges: NO];
    [_upd removeAllObjects]; [_nU removeAllObjects];
    [self processPendingChanges]; _undo = um;
}

// --- Holen ---
static NSEntityDescription *entOf(NSManagedObjectContext *c, NSFetchRequest *r) {
    NSEntityDescription *e = nil;
    if (r->_ent) { e = [[[[c persistentStoreCoordinator] managedObjectModel] entitiesByName] objectForKey: [r->_ent name]] ?: r->_ent; }
    else if (r->_entName) e = [NSEntityDescription entityForName: r->_entName inManagedObjectContext: c];
    if (!e) [NSException raise: NSInvalidArgumentException format: @"executeFetchRequest:error: A fetch request must have an entity."];
    if (r->_ent != e) [r setEntity: e];
    return e;
}
- (NSArray *) cdPending: (NSFetchRequest *) r ents: (NSSet *) en { // offene Änderungen, die das Ergebnis berühren
    if (!r->_pend || (![_ins count] && ![_upd count] && ![_del count])) return nil;
    NSMutableArray *a = [NSMutableArray array];
    for (NSSet *s in [NSArray arrayWithObjects: _ins, _upd, _del, nil]) for (NSManagedObject *o in s) if ([en containsObject: o->_e->_name]) [a addObject: o];
    return [a count] ? a : nil;
}
- (NSArray *) executeFetchRequest: (NSFetchRequest *) r error: (NSError **) err {
    if (![r isKindOfClass: [NSFetchRequest class]]) return nil;
    NSEntityDescription *e = entOf(self, r); CDFreeze(e);
    if (r->_rt == 4) { NSUInteger n = [self countForFetchRequest: r error: err]; return n == NSNotFound ? nil : [NSArray arrayWithObject: [NSNumber numberWithUnsignedInteger: n]]; }
    NSSet *en = names(r->_sub ? CDWithSubs(e) : [NSArray arrayWithObject: e]);
    NSArray *pend = [self cdPending: r ents: en]; NSMutableArray *res = [NSMutableArray array]; BOOL exact = YES;
    if (_parent) {
        NSFetchRequest *q = [[r copy] autorelease]; q->_rt = 1; if (pend) { q->_limit = q->_offset = 0; }
        __block NSArray *ids = nil; __block NSError *pe = nil;
        [_parent performBlockAndWait: ^{ ids = [[_parent executeFetchRequest: q error: &pe] retain]; [pe retain]; }];
        [ids autorelease]; [pe autorelease]; if (!ids) { if (err) *err = pe; return nil; }
        for (NSManagedObjectID *i in ids) [res addObject: [self objectWithID: i]];
    } else {
        NSArray *ss = r->_stores ?: [_psc persistentStores];
        for (NSPersistentStore *s in ss) {
            BOOL ex = YES; NSArray *a = [s cdFetch: r ctx: self all: pend != nil || [ss count] > 1 exact: &ex error: err]; if (!a) return nil;
            if (!ex) exact = NO;
            if (r->_rt == 2 && ex && !pend && [ss count] == 1) return a;
            [res addObjectsFromArray: a];
        }
        if ([ss count] > 1) exact = NO;
    }
    if (pend || !exact) {
        NSMutableArray *f = [NSMutableArray arrayWithCapacity: [res count]]; NSSet *ps = [NSSet setWithArray: pend ?: [NSArray array]];
        for (NSManagedObject *o in res) { if (o->_f & CDF_DEL) continue; if ([ps containsObject: o]) continue; if (!exact && r->_pred && ![r->_pred evaluateWithObject: o]) continue; [f addObject: o]; }
        for (NSManagedObject *o in pend) { if (o->_f & CDF_DEL) continue; if (r->_pred && ![r->_pred evaluateWithObject: o]) continue; [f addObject: o]; }
        if ([r->_sort count]) [f sortUsingDescriptors: r->_sort];
        if (r->_offset) [f removeObjectsInRange: NSMakeRange(0, MIN(r->_offset, [f count]))];
        if (r->_limit && [f count] > r->_limit) [f removeObjectsInRange: NSMakeRange(r->_limit, [f count] - r->_limit)];
        res = f;
    }
    if (r->_rt == 1) { NSMutableArray *a = [NSMutableArray arrayWithCapacity: [res count]]; for (NSManagedObject *o in res) [a addObject: o->_oid]; return a; }
    if (r->_rt == 2) {
        NSMutableArray *a = [NSMutableArray array]; NSMutableArray *ks = [NSMutableArray array];
        for (id p in r->_props) [ks addObject: [p isKindOfClass: [NSString class]] ? p : [p name]];
        if (![ks count]) [ks addObjectsFromArray: [[e attributesByName] allKeys]];
        for (NSManagedObject *o in res) { NSMutableDictionary *d = [NSMutableDictionary dictionary]; for (NSString *k in ks) { id v = [o valueForKeyPath: k]; if ([v isKindOfClass: [NSManagedObject class]]) v = [v objectID]; if (v) [d setObject: v forKey: k]; } if (!r->_distinct || ![a containsObject: d]) [a addObject: d]; }
        return a;
    }
    if (CFDictionaryGetCount(_reg) > 20000) [self cdSweep: res];
    return res;
}
// Viele angemeldete Objekte, die sonst niemand hält: loslassen, damit große Bibliotheken den Speicher nicht füllen
- (void) cdSweep: (NSArray *) keep {
    CFIndex n = CFDictionaryGetCount(_reg); NSManagedObject **v = malloc(n * sizeof *v); CFDictionaryGetKeysAndValues(_reg, NULL, (const void **) v);
    for (CFIndex i = 0; i < n; i++) if ([v[i] retainCount] == 1 && !(v[i]->_f & (CDF_INS | CDF_UPD | CDF_DEL))) { NSManagedObject *o = v[i]; CFDictionaryRemoveValue(_reg, o->_oid); }
    free(v);
}
- (NSUInteger) countForFetchRequest: (NSFetchRequest *) r error: (NSError **) err {
    NSEntityDescription *e = entOf(self, r); CDFreeze(e);
    if (!_parent && ![self cdPending: r ents: names(r->_sub ? CDWithSubs(e) : [NSArray arrayWithObject: e])]) {
        NSUInteger n = 0; BOOL ok = YES;
        for (NSPersistentStore *s in r->_stores ?: [_psc persistentStores]) { NSNumber *c = [s cdCount: r]; if (!c) { ok = NO; break; } n += [c unsignedIntegerValue]; }
        if (ok) { if (r->_offset) n = n > r->_offset ? n - r->_offset : 0; if (r->_limit) n = MIN(n, r->_limit); return n; }
    }
    NSFetchRequest *q = [[r copy] autorelease]; q->_rt = 0; NSArray *a = [self executeFetchRequest: q error: err];
    return a ? [a count] : NSNotFound;
}
- (id) executeRequest: (NSPersistentStoreRequest *) r error: (NSError **) e {
    if ([r isKindOfClass: [NSFetchRequest class]]) return [self executeFetchRequest: (NSFetchRequest *) r error: e];
    if ([r isKindOfClass: [NSAsynchronousFetchRequest class]]) {
        NSAsynchronousFetchRequest *a = (id) r; NSAsynchronousFetchResult *x = [[NSAsynchronousFetchResult new] autorelease]; x->_req = [a retain]; x->_ctx = [self retain];
        if (_ctype == 0) { NSError *er = nil; x->_res = [[self executeFetchRequest: a->_req error: &er] retain]; x->_err = [er retain]; if (a->_done) a->_done(x); }
        else [self performBlock: ^{ NSError *er = nil; x->_res = [[self executeFetchRequest: a->_req error: &er] retain]; x->_err = [er retain]; if (a->_done) a->_done(x); }];
        return x;
    }
    if (_parent) { __block id x = nil; [_parent performBlockAndWait: ^{ x = [[_parent executeRequest: r error: NULL] retain]; }]; return [x autorelease]; }
    id last = nil;
    for (NSPersistentStore *s in r->_stores ?: [_psc persistentStores]) { id x = [s cdBatch: r ctx: self error: e]; if (!x) return nil; last = x; }
    return last;
}

// --- Sichern ---
- (BOOL) cdSaveToParent: (NSError **) err {
    NSManagedObjectContext *pc = _parent; __block BOOL ok = YES;
    [pc performBlockAndWait: ^{
        for (NSManagedObject *o in _ins) if (![pc objectRegisteredForID: o->_oid]) {
            NSManagedObject *n = CDNewObject(o->_e, pc, o->_oid); CDAlloc(n); for (int i = 0; i < n->_e->_n; i++) if (n->_v[i] == CDUnloaded) n->_v[i] = n->_e->_p[i].ordered ? (id) [NSMutableOrderedSet new] : (id) [NSMutableSet new];
            n->_ctx = pc; n->_f = CDF_INS; [pc->_ins addObject: n]; [pc->_nI addObject: n]; CDRegister(pc, n); [n release];
        }
        for (NSSet *s in [NSArray arrayWithObjects: _ins, _upd, nil]) for (NSManagedObject *o in s) {
            NSManagedObject *n = [pc objectWithID: o->_oid]; NSDictionary *ch = [o changedValues];
            for (NSString *k in ch) {
                int i = CDIndex(o->_e, k); CDProp *p = &o->_e->_p[i]; id v = [ch objectForKey: k]; if (v == [NSNull null]) v = nil;
                if (p->kind == CDAttr) CDSet(n, i, v); else if (p->kind == CDToOne) CDSet(n, i, v ? [pc objectWithID: [v objectID]] : nil);
                else { CDDelta *d = [o->_delta objectForKey: [NSNumber numberWithInt: i]]; for (NSManagedObject *x in d->add) CDManyRaw(n, i, [pc objectWithID: x->_oid], YES, YES); for (NSManagedObject *x in d->rem) CDManyRaw(n, i, [pc objectWithID: x->_oid], NO, YES); }
            }
        }
        for (NSManagedObject *o in _del) [pc deleteObject: [pc objectWithID: o->_oid]];
        [pc processPendingChanges];
    }];
    return ok;
}
- (BOOL) save: (NSError **) err {
    [self processPendingChanges];
    if (![self hasChanges]) return YES;
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc postNotificationName: @"NSManagingContextWillSaveChangesNotification" object: self];
    NSMutableSet *asked = [NSMutableSet set];
    for (int round = 0; round < 100; round++) { // willSave darf weiter ändern
        NSMutableSet *all = [NSMutableSet setWithSet: _ins]; [all unionSet: _upd]; [all unionSet: _del]; [all minusSet: asked];
        if (![all count]) break;
        for (NSManagedObject *o in all) { [asked addObject: o]; [o willSave]; }
        [self processPendingChanges];
    }
    NSMutableArray *errs = [NSMutableArray array]; NSError *x = nil;
    for (NSManagedObject *o in _ins) if (![o validateForInsert: &x] && x) [errs addObject: x];
    for (NSManagedObject *o in _upd) if (![o validateForUpdate: &x] && x) [errs addObject: x];
    for (NSManagedObject *o in _del) if (![o validateForDelete: &x] && x) [errs addObject: x];
    if ([errs count]) { if (err) *err = [errs count] == 1 ? [errs objectAtIndex: 0] : CDError(CDErrValidation, @"Multiple validation errors occurred.", [NSDictionary dictionaryWithObject: errs forKey: @"NSDetailedErrors"]); return NO; }
    if (_parent) { if (![self cdSaveToParent: err]) return NO; }
    else {
        NSArray *ss = [_psc persistentStores];
        if (![ss count]) { if (err) *err = CDError(CDErrSave, @"This NSPersistentStoreCoordinator has no persistent stores.  It cannot perform a save operation.", nil); return NO; }
        for (NSPersistentStore *s in ss) {
            NSMutableSet *i = [NSMutableSet set], *u = [NSMutableSet set], *d = [NSMutableSet set];
            for (NSManagedObject *o in _ins) if ([self cdStore: o] == s) [i addObject: o];
            for (NSManagedObject *o in _upd) if (o->_oid->_store == s) [u addObject: o];
            for (NSManagedObject *o in _del) if (o->_oid->_store == s) [d addObject: o];
            if (![i count] && ![u count] && ![d count]) continue;
            if (s->_ro) { if (err) *err = CDError(513, @"The persistent store is read-only.", nil); return NO; }
            if (![s cdSave: self ins: i upd: u del: d error: err]) return NO;
        }
    }
    NSSet *i = [NSSet setWithSet: _ins], *u = [NSSet setWithSet: _upd], *d = [NSSet setWithSet: _del];
    [_ins removeAllObjects]; [_upd removeAllObjects]; [_del removeAllObjects]; [_nI removeAllObjects]; [_nU removeAllObjects]; [_nD removeAllObjects]; [_assign removeAllObjects];
    for (NSManagedObject *o in i) CDClean(o);
    for (NSManagedObject *o in u) CDClean(o);
    for (NSManagedObject *o in d) { o->_f = CDF_GONE; CFDictionaryRemoveValue(_reg, o->_oid); }
    for (NSSet *s in [NSArray arrayWithObjects: i, u, d, nil]) for (NSManagedObject *o in s) [o didSave];
    NSMutableDictionary *info = [NSMutableDictionary dictionary];
    if ([i count]) [info setObject: i forKey: NSInsertedObjectsKey];
    if ([u count]) [info setObject: u forKey: NSUpdatedObjectsKey];
    if ([d count]) [info setObject: d forKey: NSDeletedObjectsKey];
    [nc postNotificationName: @"NSManagingContextDidSaveChangesNotification" object: self userInfo: info];
    [[self persistentStoreCoordinator] cdSaved: self info: info];
    for (NSManagedObject *o in d) { o->_ctx = nil; }
    return YES;
}

// --- Änderungen anderer Kontexte übernehmen ---
static NSArray *idsIn(NSDictionary *d, NSString *a, NSPersistentStoreCoordinator *c) {
    NSMutableArray *r = [NSMutableArray array];
    for (NSString *k in [NSArray arrayWithObjects: a, [a stringByAppendingString: @"_objectIDs"], [a isEqualToString: NSInsertedObjectsKey] ? @"inserted_objectIDs" : @"-", nil]) for (id x in [d objectForKey: k]) {
        id i = [x isKindOfClass: [NSManagedObject class]] ? ((NSManagedObject *) x)->_oid : [x isKindOfClass: [NSURL class]] ? [c managedObjectIDForURIRepresentation: x] : x; if (i) [r addObject: i];
    }
    return r;
}
- (void) cdMerge: (NSDictionary *) info {
    NSPersistentStoreCoordinator *c = [self persistentStoreCoordinator]; BOOL any = NO;
    for (NSManagedObjectID *i in idsIn(info, NSInsertedObjectsKey, c)) { NSManagedObject *o = [self objectWithID: i]; if (o->_f & CDF_GONE) o->_f &= ~CDF_GONE; if (o->_v && !(o->_f & (CDF_INS | CDF_UPD | CDF_DEL))) CDClear(o); [_nI addObject: o]; any = YES; }
    for (NSString *k in [NSArray arrayWithObjects: NSUpdatedObjectsKey, NSRefreshedObjectsKey, nil]) for (NSManagedObjectID *i in idsIn(info, k, c)) { NSManagedObject *o = [self objectRegisteredForID: i]; if (o && o->_v) { [self refreshObject: o mergeChanges: YES]; any = YES; } else if (o) { [_nR addObject: o]; any = YES; } }
    for (NSManagedObjectID *i in idsIn(info, NSDeletedObjectsKey, c)) {
        NSManagedObject *o = [self objectRegisteredForID: i]; if (!o || (o->_f & CDF_GONE)) continue;
        if (o->_v) for (int j = 0; j < o->_e->_n; j++) { CDProp *p = &o->_e->_p[j]; if ((p->kind != CDToOne && p->kind != CDToMany) || !p->inv || !o->_v[j] || o->_v[j] == CDUnloaded || object_getClass(o->_v[j]) == [NSManagedObjectID class]) continue;
            for (NSManagedObject *m in p->kind == CDToOne ? [NSArray arrayWithObject: o->_v[j]] : [[o->_v[j] copy] autorelease]) if (m->_v && !(m->_f & (CDF_UPD | CDF_INS | CDF_DEL))) [self refreshObject: m mergeChanges: NO]; }
        [_upd removeObject: o]; [_del removeObject: o]; o->_f = CDF_GONE; [_nD addObject: o]; CFDictionaryRemoveValue(_reg, i); any = YES;
    }
    if (any) [self processPendingChanges];
}
- (void) mergeChangesFromContextDidSaveNotification: (NSNotification *) n { if ([n object] == self) return; [self cdMerge: [n userInfo]]; }
+ (void) mergeChangesFromRemoteContextSave: (NSDictionary *) d intoContexts: (NSArray *) cs { for (NSManagedObjectContext *c in cs) { if (c->_ctype == 0) [c cdMerge: d]; else [c performBlockAndWait: ^{ [c cdMerge: d]; }]; } }
- (NSString *) description { return [NSString stringWithFormat: @"<%@: %p>%@", [self class], self, _name ? [@" " stringByAppendingString: _name] : @""]; }
@end

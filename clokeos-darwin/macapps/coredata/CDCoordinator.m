// NSPersistentStoreCoordinator, Speicher im Arbeitsspeicher und als Datei, Container, Anfragen, Konstanten
#import "CD.h"
extern id objc_storeWeak(id *, id); extern id objc_loadWeak(id *); extern void objc_destroyWeak(id *);
#define STR(n, v) NSString *const n = v;
STR(NSSQLiteStoreType, @"SQLite") STR(NSBinaryStoreType, @"Binary") STR(NSInMemoryStoreType, @"InMemory") STR(NSXMLStoreType, @"XML")
STR(NSStoreTypeKey, @"NSStoreType") STR(NSStoreUUIDKey, @"NSStoreUUID") STR(NSStoreModelVersionHashesKey, @"NSStoreModelVersionHashes") STR(NSStoreModelVersionIdentifiersKey, @"NSStoreModelVersionIdentifiers")
STR(NSPersistentStoreOSCompatibility, @"NSPersistentStoreOSCompatibility") STR(NSStoreModelVersionHashesVersionKey, @"NSStoreModelVersionHashesVersion")
STR(NSInsertedObjectsKey, @"inserted") STR(NSUpdatedObjectsKey, @"updated") STR(NSDeletedObjectsKey, @"deleted") STR(NSRefreshedObjectsKey, @"refreshed") STR(NSInvalidatedObjectsKey, @"invalidated") STR(NSInvalidatedAllObjectsKey, @"invalidatedAll")
STR(NSInsertedObjectIDsKey, @"inserted_objectIDs") STR(NSUpdatedObjectIDsKey, @"updated_objectIDs") STR(NSDeletedObjectIDsKey, @"deleted_objectIDs") STR(NSRefreshedObjectIDsKey, @"refreshed_objectIDs") STR(NSInvalidatedObjectIDsKey, @"invalidated_objectIDs")
STR(NSManagedObjectContextObjectsDidChangeNotification, @"NSObjectsChangedInManagingContextNotification") STR(NSManagedObjectContextWillSaveNotification, @"NSManagingContextWillSaveChangesNotification") STR(NSManagedObjectContextDidSaveNotification, @"NSManagingContextDidSaveChangesNotification")
STR(NSManagedObjectContextDidSaveObjectIDsNotification, @"NSManagedObjectContextDidSaveObjectIDsNotification") STR(NSManagedObjectContextDidMergeChangesObjectIDsNotification, @"NSManagedObjectContextDidMergeChangesObjectIDsNotification") STR(NSManagedObjectContextQueryGenerationKey, @"NSManagedObjectContextQueryGenerationKey")
STR(NSPersistentStoreCoordinatorStoresWillChangeNotification, @"NSPersistentStoreCoordinatorStoresWillChangeNotification") STR(NSPersistentStoreCoordinatorStoresDidChangeNotification, @"_NSStoresChangedNotification") STR(NSPersistentStoreCoordinatorWillRemoveStoreNotification, @"_NSStoresWillRemoveNotification")
STR(NSPersistentStoreRemoteChangeNotification, @"NSPersistentStoreRemoteChangeNotification") STR(NSPersistentStoreRemoteChangeNotificationPostOptionKey, @"NSPersistentStoreRemoteChangeNotificationOptionKey") STR(NSPersistentStoreURLKey, @"storeURL") STR(NSPersistentHistoryTokenKey, @"historyToken") STR(NSPersistentHistoryTrackingKey, @"NSPersistentHistoryTrackingKey")
STR(NSAddedPersistentStoresKey, @"added") STR(NSRemovedPersistentStoresKey, @"removed") STR(NSUUIDChangedPersistentStoresKey, @"changedUUID")
STR(NSReadOnlyPersistentStoreOption, @"NSReadOnlyPersistentStoreOption") STR(NSValidateXMLStoreOption, @"NSValidateXMLStoreOption") STR(NSPersistentStoreTimeoutOption, @"NSPersistentStoreTimeoutOption") STR(NSSQLitePragmasOption, @"NSSQLitePragmasOption") STR(NSSQLiteAnalyzeOption, @"NSSQLiteAnalyzeOption") STR(NSSQLiteManualVacuumOption, @"NSSQLiteManualVacuumOption") STR(NSIgnorePersistentStoreVersioningOption, @"NSIgnorePersistentStoreVersioningOption")
STR(NSMigratePersistentStoresAutomaticallyOption, @"NSMigratePersistentStoresAutomaticallyOption") STR(NSInferMappingModelAutomaticallyOption, @"NSInferMappingModelAutomaticallyOption") STR(NSPersistentStoreForceDestroyOption, @"NSPersistentStoreForceDestroyOption") STR(NSPersistentStoreFileProtectionKey, @"NSPersistentStoreFileProtectionKey") STR(NSPersistentStoreConnectionPoolMaxSizeKey, @"NSPersistentStoreConnectionPoolMaxSize")
STR(NSBinaryStoreSecureDecodingClasses, @"NSBinaryStoreSecureDecodingClasses") STR(NSBinaryStoreInsecureDecodingCompatibilityOption, @"NSBinaryStoreInsecureDecodingCompatibilityOption") STR(NSPersistentStoreStagedMigrationManagerOptionKey, @"NSPersistentStoreStagedMigrationManagerOptionKey") STR(NSPersistentStoreDeferredLightweightMigrationOptionKey, @"NSPersistentStoreDeferredLightweightMigrationOptionKey")
STR(NSDetailedErrorsKey, @"NSDetailedErrors") STR(NSValidationObjectErrorKey, @"NSValidationErrorObject") STR(NSValidationKeyErrorKey, @"NSValidationErrorKey") STR(NSValidationPredicateErrorKey, @"NSValidationErrorPredicate") STR(NSValidationValueErrorKey, @"NSValidationErrorValue")
STR(NSAffectedStoresErrorKey, @"NSAffectedStoresErrorKey") STR(NSAffectedObjectsErrorKey, @"NSAffectedObjectsErrorKey") STR(NSPersistentStoreSaveConflictsErrorKey, @"conflictList") STR(NSSQLiteErrorDomain, @"NSSQLiteErrorDomain")
STR(NSMigrationManagerKey, @"manager") STR(NSMigrationSourceObjectKey, @"source") STR(NSMigrationDestinationObjectKey, @"destination") STR(NSMigrationEntityMappingKey, @"entityMapping") STR(NSMigrationPropertyMappingKey, @"propertyMapping") STR(NSMigrationEntityPolicyKey, @"entityPolicy")
STR(NSCoreDataCoreSpotlightExporter, @"NSCoreDataCoreSpotlightExporter")
double NSCoreDataVersionNumber = 1527.0;
id NSErrorMergePolicy, NSMergeByPropertyStoreTrumpMergePolicy, NSMergeByPropertyObjectTrumpMergePolicy, NSOverwriteMergePolicy, NSRollbackMergePolicy;

NSError *CDError(NSInteger code, NSString *text, NSDictionary *more) {
    NSMutableDictionary *d = [NSMutableDictionary dictionaryWithDictionary: more ?: [NSDictionary dictionary]]; if (text) [d setObject: text forKey: NSLocalizedDescriptionKey];
    return [NSError errorWithDomain: NSCocoaErrorDomain code: code userInfo: d];
}

@implementation NSMergePolicy
+ (void) load { NSErrorMergePolicy = [[NSMergePolicy alloc] initWithMergeType: 0]; NSMergeByPropertyStoreTrumpMergePolicy = [[NSMergePolicy alloc] initWithMergeType: 1]; NSMergeByPropertyObjectTrumpMergePolicy = [[NSMergePolicy alloc] initWithMergeType: 2]; NSOverwriteMergePolicy = [[NSMergePolicy alloc] initWithMergeType: 3]; NSRollbackMergePolicy = [[NSMergePolicy alloc] initWithMergeType: 4]; }
+ (NSMergePolicy *) errorMergePolicy { return NSErrorMergePolicy; }
+ (NSMergePolicy *) mergeByPropertyStoreTrumpMergePolicy { return NSMergeByPropertyStoreTrumpMergePolicy; }
+ (NSMergePolicy *) mergeByPropertyObjectTrumpMergePolicy { return NSMergeByPropertyObjectTrumpMergePolicy; }
+ (NSMergePolicy *) overwriteMergePolicy { return NSOverwriteMergePolicy; }
+ (NSMergePolicy *) rollbackMergePolicy { return NSRollbackMergePolicy; }
- (id) initWithMergeType: (NSUInteger) t { if ((self = [super init])) _type = t; return self; }
- (id) initWithCoder: (NSCoder *) c { return [self initWithMergeType: [c decodeIntegerForKey: @"type"]]; }
- (void) encodeWithCoder: (NSCoder *) c { [c encodeInteger: _type forKey: @"type"]; }
- (NSUInteger) mergeType { return _type; }
- (BOOL) resolveConflicts: (NSArray *) l error: (NSError **) e { return _type != 0; }
- (BOOL) resolveOptimisticLockingVersionConflicts: (NSArray *) l error: (NSError **) e { return [self resolveConflicts: l error: e]; }
- (BOOL) resolveConstraintConflicts: (NSArray *) l error: (NSError **) e { return [self resolveConflicts: l error: e]; }
@end
@implementation NSMergeConflict
- (id) initWithSource: (NSManagedObject *) o newVersion: (NSUInteger) n oldVersion: (NSUInteger) v cachedSnapshot: (NSDictionary *) c persistedSnapshot: (NSDictionary *) p { if ((self = [super init])) { _obj = [o retain]; _new = n; _old = v; _objSnap = [c retain]; _perSnap = [p retain]; } return self; }
- (void) dealloc { [_obj release]; [_objSnap release]; [_perSnap release]; [super dealloc]; }
- (NSManagedObject *) sourceObject { return _obj; }
- (NSUInteger) newVersionNumber { return _new; }
- (NSUInteger) oldVersionNumber { return _old; }
- (NSDictionary *) cachedSnapshot { return _objSnap; }
- (NSDictionary *) objectSnapshot { return _objSnap; }
- (NSDictionary *) persistedSnapshot { return _perSnap; }
@end
@implementation NSConstraintConflict
- (void) dealloc { [_constraint release]; [_objs release]; [_vals release]; [super dealloc]; }
- (NSArray *) constraint { return _constraint; }
- (NSDictionary *) constraintValues { return _vals; }
- (NSArray *) conflictingObjects { return _objs; }
- (NSManagedObject *) databaseObject { return nil; }
@end

// --- Anfragen ---
@implementation NSPersistentStoreRequest
- (void) dealloc { [_stores release]; [super dealloc]; }
- (id) copyWithZone: (NSZone *) z { NSPersistentStoreRequest *r = [[[self class] alloc] init]; r->_stores = [_stores copy]; return r; }
- (NSUInteger) requestType { return 0; }
- (NSArray *) affectedStores { return _stores; }
- (void) setAffectedStores: (NSArray *) a { a = [a copy]; [_stores release]; _stores = a; }
@end
#define PROP(T, get, set, iv) - (T) get { return iv; } - (void) set: (T) v { [v retain]; [iv release]; iv = v; }
#define PROPC(T, get, set, iv) - (T) get { return iv; } - (void) set: (T) v { v = [v copy]; [iv release]; iv = v; }
#define NUM(T, get, set, iv) - (T) get { return iv; } - (void) set: (T) v { iv = v; }
@implementation NSFetchRequest
+ (BOOL) supportsSecureCoding { return YES; }
+ (NSFetchRequest *) fetchRequest { return [[[self alloc] init] autorelease]; }
+ (NSFetchRequest *) fetchRequestWithEntityName: (NSString *) n { return [[[self alloc] initWithEntityName: n] autorelease]; }
- (id) init { if ((self = [super init])) { _sub = _pend = _faults = _vals = YES; } return self; }
- (id) initWithEntityName: (NSString *) n { if ((self = [self init])) _entName = [n copy]; return self; }
- (id) initWithCoder: (NSCoder *) c {
    if (!(self = [self init])) return nil;
    _entName = [([c decodeObjectForKey: @"NSEntityName"] ?: [[c decodeObjectForKey: @"NSEntity"] name]) copy]; _pred = [[c decodeObjectForKey: @"NSPredicate"] retain]; _sort = [[c decodeObjectForKey: @"NSSortDescriptors"] retain]; _limit = [c decodeIntegerForKey: @"NSFetchLimit"];
    return self;
}
- (void) encodeWithCoder: (NSCoder *) c { [c encodeObject: [self entityName] forKey: @"NSEntityName"]; [c encodeObject: _pred forKey: @"NSPredicate"]; [c encodeObject: _sort forKey: @"NSSortDescriptors"]; [c encodeInteger: _limit forKey: @"NSFetchLimit"]; }
- (id) copyWithZone: (NSZone *) z {
    NSFetchRequest *r = [super copyWithZone: z]; r->_ent = [_ent retain]; r->_entName = [_entName copy]; r->_pred = [_pred retain]; r->_having = [_having retain]; r->_sort = [_sort copy]; r->_props = [_props copy]; r->_group = [_group copy]; r->_prefetch = [_prefetch copy];
    r->_limit = _limit; r->_offset = _offset; r->_batch = _batch; r->_rt = _rt; r->_sub = _sub; r->_pend = _pend; r->_distinct = _distinct; r->_faults = _faults; r->_vals = _vals; r->_refresh = _refresh; return r;
}
- (void) dealloc { [_ent release]; [_entName release]; [_pred release]; [_having release]; [_sort release]; [_props release]; [_group release]; [_prefetch release]; [super dealloc]; }
- (NSUInteger) requestType { return 1; }
- (NSString *) entityName { return _ent ? [_ent name] : _entName; }
- (NSArray *) execute: (NSError **) e { return nil; }
PROP(NSEntityDescription *, entity, setEntity, _ent) PROP(NSPredicate *, predicate, setPredicate, _pred) PROP(NSPredicate *, havingPredicate, setHavingPredicate, _having)
PROPC(NSArray *, sortDescriptors, setSortDescriptors, _sort) PROPC(NSArray *, propertiesToFetch, setPropertiesToFetch, _props) PROPC(NSArray *, propertiesToGroupBy, setPropertiesToGroupBy, _group) PROPC(NSArray *, relationshipKeyPathsForPrefetching, setRelationshipKeyPathsForPrefetching, _prefetch)
NUM(NSUInteger, fetchLimit, setFetchLimit, _limit) NUM(NSUInteger, fetchOffset, setFetchOffset, _offset) NUM(NSUInteger, fetchBatchSize, setFetchBatchSize, _batch) NUM(NSUInteger, resultType, setResultType, _rt)
NUM(BOOL, includesSubentities, setIncludesSubentities, _sub) NUM(BOOL, includesPendingChanges, setIncludesPendingChanges, _pend) NUM(BOOL, returnsDistinctResults, setReturnsDistinctResults, _distinct) NUM(BOOL, returnsObjectsAsFaults, setReturnsObjectsAsFaults, _faults) NUM(BOOL, includesPropertyValues, setIncludesPropertyValues, _vals) NUM(BOOL, shouldRefreshRefetchedObjects, setShouldRefreshRefetchedObjects, _refresh)
- (NSString *) description { return [NSString stringWithFormat: @"<%@: %p> (entity: %@; predicate: (%@); sortDescriptors: (%@); limit: %lu)", [self class], self, [self entityName], _pred, _sort, (unsigned long) _limit]; }
@end
@implementation NSSaveChangesRequest
- (id) initWithInsertedObjects: (NSSet *) i updatedObjects: (NSSet *) u deletedObjects: (NSSet *) d lockedObjects: (NSSet *) l { if ((self = [super init])) { _i = [i copy]; _u = [u copy]; _d = [d copy]; _l = [l copy]; } return self; }
- (void) dealloc { [_i release]; [_u release]; [_d release]; [_l release]; [super dealloc]; }
- (NSUInteger) requestType { return 2; } - (NSSet *) insertedObjects { return _i; } - (NSSet *) updatedObjects { return _u; } - (NSSet *) deletedObjects { return _d; } - (NSSet *) lockedObjects { return _l; }
@end
@implementation NSBatchInsertRequest
+ (id) batchInsertRequestWithEntityName: (NSString *) n objects: (NSArray *) a { return [[[self alloc] initWithEntityName: n objects: a] autorelease]; }
+ (id) batchInsertRequestWithEntityName: (NSString *) n dictionaryHandler: (id) h { return [[[self alloc] initWithEntityName: n dictionaryHandler: h] autorelease]; }
+ (id) batchInsertRequestWithEntityName: (NSString *) n managedObjectHandler: (id) h { return [[[self alloc] initWithEntityName: n managedObjectHandler: h] autorelease]; }
- (id) initWithEntityName: (NSString *) n objects: (NSArray *) a { if ((self = [super init])) { _entName = [n copy]; _objs = [a copy]; } return self; }
- (id) initWithEntity: (NSEntityDescription *) e objects: (NSArray *) a { if ((self = [self initWithEntityName: [e name] objects: a])) _ent = [e retain]; return self; }
- (id) initWithEntityName: (NSString *) n dictionaryHandler: (id) h { if ((self = [super init])) { _entName = [n copy]; _dict = [h copy]; } return self; }
- (id) initWithEntity: (NSEntityDescription *) e dictionaryHandler: (id) h { if ((self = [self initWithEntityName: [e name] dictionaryHandler: h])) _ent = [e retain]; return self; }
- (id) initWithEntityName: (NSString *) n managedObjectHandler: (id) h { if ((self = [super init])) { _entName = [n copy]; _mo = [h copy]; } return self; }
- (id) initWithEntity: (NSEntityDescription *) e managedObjectHandler: (id) h { if ((self = [self initWithEntityName: [e name] managedObjectHandler: h])) _ent = [e retain]; return self; }
- (void) dealloc { [_entName release]; [_ent release]; [_objs release]; [_dict release]; [_mo release]; [super dealloc]; }
- (NSUInteger) requestType { return 5; } - (NSString *) entityName { return _entName; } - (NSEntityDescription *) entity { return _ent; }
PROPC(NSArray *, objectsToInsert, setObjectsToInsert, _objs) NUM(NSUInteger, resultType, setResultType, _rt)
- (id) dictionaryHandler { return _dict; } - (void) setDictionaryHandler: (id) h { h = [h copy]; [_dict release]; _dict = h; }
- (id) managedObjectHandler { return _mo; } - (void) setManagedObjectHandler: (id) h { h = [h copy]; [_mo release]; _mo = h; }
@end
@implementation NSBatchUpdateRequest
+ (id) batchUpdateRequestWithEntityName: (NSString *) n { return [[[self alloc] initWithEntityName: n] autorelease]; }
- (id) initWithEntityName: (NSString *) n { if ((self = [super init])) { _entName = [n copy]; _sub = YES; } return self; }
- (id) initWithEntity: (NSEntityDescription *) e { if ((self = [self initWithEntityName: [e name]])) _ent = [e retain]; return self; }
- (void) dealloc { [_entName release]; [_ent release]; [_pred release]; [_props release]; [super dealloc]; }
- (NSUInteger) requestType { return 6; } - (NSString *) entityName { return _entName; } - (NSEntityDescription *) entity { return _ent; }
PROP(NSPredicate *, predicate, setPredicate, _pred) PROPC(NSDictionary *, propertiesToUpdate, setPropertiesToUpdate, _props) NUM(BOOL, includesSubentities, setIncludesSubentities, _sub) NUM(NSUInteger, resultType, setResultType, _rt)
@end
@implementation NSBatchDeleteRequest
- (id) initWithFetchRequest: (NSFetchRequest *) r { if ((self = [super init])) _req = [r copy]; return self; }
- (id) initWithObjectIDs: (NSArray *) a { NSFetchRequest *r = [NSFetchRequest fetchRequestWithEntityName: [[[a lastObject] entity] name]]; [r setPredicate: [NSPredicate predicateWithFormat: @"self IN %@", a]]; return [self initWithFetchRequest: r]; }
- (void) dealloc { [_req release]; [super dealloc]; }
- (NSUInteger) requestType { return 7; } - (NSFetchRequest *) fetchRequest { return _req; } NUM(NSUInteger, resultType, setResultType, _rt)
@end
@implementation NSPersistentStoreResult
- (void) dealloc { [_res release]; [super dealloc]; } - (id) result { return _res; } - (NSUInteger) resultType { return _rt; }
@end
@implementation NSBatchInsertResult @end
@implementation NSBatchUpdateResult @end
@implementation NSBatchDeleteResult @end
@implementation NSPersistentStoreAsynchronousResult
- (void) dealloc { [_ctx release]; [_err release]; [_prog release]; [super dealloc]; } - (NSManagedObjectContext *) managedObjectContext { return _ctx; } - (NSError *) operationError { return _err; } - (NSProgress *) progress { return _prog; } - (void) cancel {}
@end
@implementation NSAsynchronousFetchRequest
- (id) initWithFetchRequest: (NSFetchRequest *) r completionBlock: (void (^)(id)) b { if ((self = [super init])) { _req = [r retain]; _done = [b copy]; } return self; }
- (void) dealloc { [_req release]; [_done release]; [super dealloc]; } - (NSFetchRequest *) fetchRequest { return _req; } - (id) completionBlock { return _done; } NUM(NSInteger, estimatedResultCount, setEstimatedResultCount, _est)
@end
@implementation NSAsynchronousFetchResult
- (void) dealloc { [_req release]; [super dealloc]; } - (NSAsynchronousFetchRequest *) fetchRequest { return _req; } - (NSArray *) finalResult { return _res; }
@end
@interface NSFetchRequestExpression : NSExpression { NSExpression *_f, *_c; BOOL _n; } @end
@implementation NSFetchRequestExpression
+ (NSExpression *) expressionForFetch: (NSExpression *) f context: (NSExpression *) c countOnly: (BOOL) n { NSFetchRequestExpression *x = [[[self alloc] initWithExpressionType: 50] autorelease]; x->_f = [f retain]; x->_c = [c retain]; x->_n = n; return x; }
- (void) dealloc { [_f release]; [_c release]; [super dealloc]; } - (NSExpression *) requestExpression { return _f; } - (NSExpression *) contextExpression { return _c; } - (BOOL) isCountOnlyRequest { return _n; }
- (id) expressionValueWithObject: (id) o context: (NSMutableDictionary *) d { NSManagedObjectContext *c = [_c expressionValueWithObject: o context: d]; NSFetchRequest *r = [_f expressionValueWithObject: o context: d]; NSArray *a = [c executeFetchRequest: r error: NULL]; return _n ? (id) [NSNumber numberWithUnsignedInteger: [a count]] : a; }
@end

// --- Speicher ---
@implementation NSPersistentStore
+ (NSDictionary *) metadataForPersistentStoreWithURL: (NSURL *) u error: (NSError **) e { return nil; }
+ (BOOL) setMetadata: (NSDictionary *) m forPersistentStoreWithURL: (NSURL *) u error: (NSError **) e { return NO; }
- (id) initWithPersistentStoreCoordinator: (NSPersistentStoreCoordinator *) c configurationName: (NSString *) n URL: (NSURL *) u options: (NSDictionary *) o {
    if (!(self = [super init])) return nil;
    _psc = c; _config = [n copy]; _url = [u retain]; _opts = [o copy]; _ro = [[o objectForKey: NSReadOnlyPersistentStoreOption] boolValue];
    _uuid = [[[NSUUID UUID] UUIDString] copy];
    _meta = [[NSMutableDictionary alloc] initWithObjectsAndKeys: [self type], NSStoreTypeKey, _uuid, NSStoreUUIDKey, nil];
    return self;
}
- (void) dealloc { [self cdClose]; [_url release]; [_config release]; [_uuid release]; [_opts release]; [_meta release]; [super dealloc]; }
- (NSPersistentStoreCoordinator *) persistentStoreCoordinator { return _psc; }
- (NSString *) type { return @"InMemory"; }
- (NSString *) configurationName { return _config ?: @"PF_DEFAULT_CONFIGURATION_NAME"; }
- (NSDictionary *) options { return _opts; }
- (NSURL *) URL { return _url; }
- (void) setURL: (NSURL *) u { [u retain]; [_url release]; _url = u; }
- (NSString *) identifier { return _uuid; }
- (void) setIdentifier: (NSString *) s { s = [s copy]; [_uuid release]; _uuid = s; [_meta setObject: s forKey: NSStoreUUIDKey]; }
- (BOOL) isReadOnly { return _ro; }
- (void) setReadOnly: (BOOL) b { _ro = b; }
- (NSDictionary *) metadata { return [[_meta copy] autorelease]; }
- (void) setMetadata: (NSDictionary *) m { [_meta addEntriesFromDictionary: m]; }
- (BOOL) loadMetadata: (NSError **) e { return YES; }
- (void) didAddToPersistentStoreCoordinator: (id) c {}
- (void) willRemoveFromPersistentStoreCoordinator: (id) c {}
- (id) copyWithZone: (NSZone *) z { return [self retain]; }
- (BOOL) cdOpen: (NSError **) e { return YES; }
- (BOOL) cdLoad: (NSManagedObject *) o { return NO; }
- (NSArray *) cdIDs: (NSManagedObject *) o rel: (int) i { return nil; }
- (NSArray *) cdFetch: (NSFetchRequest *) r ctx: (NSManagedObjectContext *) c all: (BOOL) all exact: (BOOL *) x error: (NSError **) e { return [NSArray array]; }
- (NSNumber *) cdCount: (NSFetchRequest *) r { return nil; }
- (BOOL) cdSave: (NSManagedObjectContext *) c ins: (NSSet *) i upd: (NSSet *) u del: (NSSet *) d error: (NSError **) e { return NO; }
- (id) cdBatch: (NSPersistentStoreRequest *) r ctx: (NSManagedObjectContext *) c error: (NSError **) e { if (e) *e = CDError(134092, @"Unsupported request", nil); return nil; }
- (int64_t) cdNextPK: (NSEntityDescription *) e { return 0; }
- (void) cdClose {}
- (NSString *) description { return [NSString stringWithFormat: @"<%@: %p> (URL: %@)", [self class], self, _url]; }
@end
@interface NSAtomicStore : NSPersistentStore @end
@implementation NSAtomicStore @end
@interface NSIncrementalStore : NSPersistentStore @end
@implementation NSIncrementalStore @end

// Zeilen: Wurzelentität -> pk -> { "e": Entität, "o": Version, Eigenschaft -> Wert bzw. pk-Angabe [Entität, pk] oder Liste davon }
@implementation CDMemoryStore
- (id) initWithPersistentStoreCoordinator: (NSPersistentStoreCoordinator *) c configurationName: (NSString *) n URL: (NSURL *) u options: (NSDictionary *) o {
    if ((self = [super initWithPersistentStoreCoordinator: c configurationName: n URL: u options: o])) { _rows = [NSMutableDictionary new]; _max = [NSMutableDictionary new]; pthread_mutexattr_t a; pthread_mutexattr_init(&a); pthread_mutexattr_settype(&a, PTHREAD_MUTEX_RECURSIVE); pthread_mutex_init(&_m, &a); }
    return self;
}
- (void) dealloc { [_rows release]; [_max release]; [super dealloc]; }
- (NSMutableDictionary *) cdTable: (NSEntityDescription *) e { NSString *k = CDRoot(e)->_name; NSMutableDictionary *t = [_rows objectForKey: k]; if (!t) { t = [NSMutableDictionary dictionary]; [_rows setObject: t forKey: k]; } return t; }
- (int64_t) cdNextPK: (NSEntityDescription *) e { pthread_mutex_lock(&_m); NSString *k = CDRoot(e)->_name; int64_t n = [[_max objectForKey: k] longLongValue] + 1; [_max setObject: [NSNumber numberWithLongLong: n] forKey: k]; pthread_mutex_unlock(&_m); return n; }
- (NSManagedObjectID *) cdRef: (NSArray *) a { NSEntityDescription *e = [[[_psc managedObjectModel] entitiesByName] objectForKey: [a objectAtIndex: 0]]; return e ? CDMakeID(self, e, [[a objectAtIndex: 1] longLongValue]) : nil; }
- (BOOL) cdLoad: (NSManagedObject *) o {
    pthread_mutex_lock(&_m); NSDictionary *r = [[[[self cdTable: o->_e] objectForKey: [NSNumber numberWithLongLong: o->_oid->_pk]] retain] autorelease]; pthread_mutex_unlock(&_m);
    if (!r) return NO;
    o->_opt = [[r objectForKey: @"\1o"] longLongValue];
    for (int i = 0; i < o->_e->_n; i++) { CDProp *p = &o->_e->_p[i]; if (p->transient || p->kind == CDToMany || p->kind == CDFetched) continue; id v = [r objectForKey: p->name]; CDPut(o, i, p->kind == CDToOne && v ? [self cdRef: v] : v); }
    return YES;
}
- (NSArray *) cdIDs: (NSManagedObject *) o rel: (int) i {
    pthread_mutex_lock(&_m); NSArray *l = [[[[[self cdTable: o->_e] objectForKey: [NSNumber numberWithLongLong: o->_oid->_pk]] objectForKey: o->_e->_p[i].name] retain] autorelease]; pthread_mutex_unlock(&_m);
    NSMutableArray *a = [NSMutableArray array]; for (NSArray *x in l) { id r = [self cdRef: x]; if (r) [a addObject: r]; } return a;
}
- (NSArray *) cdFetch: (NSFetchRequest *) r ctx: (NSManagedObjectContext *) c all: (BOOL) all exact: (BOOL *) x error: (NSError **) e {
    NSMutableArray *a = [NSMutableArray array]; NSDictionary *es = [[_psc managedObjectModel] entitiesByName]; NSMutableSet *en = [NSMutableSet set]; for (NSEntityDescription *d in r->_sub ? CDWithSubs(r->_ent) : [NSArray arrayWithObject: r->_ent]) [en addObject: d->_name];
    pthread_mutex_lock(&_m); NSDictionary *t = [[[self cdTable: r->_ent] copy] autorelease]; pthread_mutex_unlock(&_m);
    for (NSNumber *pk in [[t allKeys] sortedArrayUsingSelector: @selector(compare:)]) { NSString *n = [[t objectForKey: pk] objectForKey: @"\1e"]; if ([en containsObject: n]) [a addObject: [c objectWithID: CDMakeID(self, [es objectForKey: n], [pk longLongValue])]]; }
    *x = NO; return a;
}
- (NSArray *) cdKey: (NSManagedObject *) o { return [NSArray arrayWithObjects: o->_e->_name, [NSNumber numberWithLongLong: o->_oid->_pk], nil]; }
- (BOOL) cdSave: (NSManagedObjectContext *) c ins: (NSSet *) ins upd: (NSSet *) upd del: (NSSet *) del error: (NSError **) e {
    if (![c obtainPermanentIDsForObjects: [ins allObjects] error: e]) return NO;
    pthread_mutex_lock(&_m);
    for (NSSet *s in [NSArray arrayWithObjects: ins, upd, nil]) for (NSManagedObject *o in s) {
        NSMutableDictionary *t = [self cdTable: o->_e]; NSNumber *pk = [NSNumber numberWithLongLong: o->_oid->_pk];
        NSMutableDictionary *r = [NSMutableDictionary dictionaryWithDictionary: [t objectForKey: pk] ?: [NSDictionary dictionary]];
        [r setObject: o->_e->_name forKey: @"\1e"]; [r setObject: [NSNumber numberWithLongLong: ++o->_opt] forKey: @"\1o"];
        for (int i = 0; i < o->_e->_n; i++) {
            CDProp *p = &o->_e->_p[i]; if (p->transient || p->kind == CDFetched || (p->kind == CDToMany && o->_v[i] == CDUnloaded && ![o->_delta objectForKey: [NSNumber numberWithInt: i]])) continue;
            id v = CDGet(o, i);
            if (p->kind == CDToOne && v) v = [self cdKey: v]; else if (p->kind == CDToMany) { NSMutableArray *l = [NSMutableArray array]; for (NSManagedObject *m in v) [l addObject: [self cdKey: m]]; v = l; }
            if (v) [r setObject: v forKey: p->name]; else [r removeObjectForKey: p->name];
        }
        [t setObject: r forKey: pk];
    }
    for (NSManagedObject *o in del) [[self cdTable: o->_e] removeObjectForKey: [NSNumber numberWithLongLong: o->_oid->_pk]];
    BOOL ok = [self cdWrite: e]; pthread_mutex_unlock(&_m); return ok;
}
- (BOOL) cdWrite: (NSError **) e { return YES; }
@end
@implementation CDFileStore
- (NSString *) type { return NSBinaryStoreType; }
- (BOOL) cdOpen: (NSError **) e {
    if (![[NSFileManager defaultManager] fileExistsAtPath: [_url path]]) {
        if (_ro) { if (e) *e = CDError(260, @"The file couldn’t be opened because there is no such file.", nil); return NO; }
        return [self cdWrite: e];
    }
    NSDictionary *d = nil; @try { d = [NSKeyedUnarchiver unarchiveObjectWithFile: [_url path]]; } @catch (NSException *x) { NSLog(@"CoreData: error: %@: %@", [_url path], x); }
    if (![d isKindOfClass: [NSDictionary class]] || ![d objectForKey: @"rows"]) { if (e) *e = CDError(CDErrOpen, @"The store could not be opened (unknown format).", nil); return NO; }
    for (NSString *k in [d objectForKey: @"rows"]) [_rows setObject: [NSMutableDictionary dictionaryWithDictionary: [[d objectForKey: @"rows"] objectForKey: k]] forKey: k];
    [_max addEntriesFromDictionary: [d objectForKey: @"max"]]; [_meta addEntriesFromDictionary: [d objectForKey: @"meta"]];
    NSString *u = [_meta objectForKey: NSStoreUUIDKey]; if (u) [self setIdentifier: u];
    return YES;
}
- (BOOL) cdWrite: (NSError **) e {
    NSData *d = [NSKeyedArchiver archivedDataWithRootObject: [NSDictionary dictionaryWithObjectsAndKeys: _rows, @"rows", _max, @"max", _meta, @"meta", nil]];
    return [d writeToFile: [_url path] options: NSDataWritingAtomic error: e];
}
@end
@implementation CDXMLStore - (NSString *) type { return NSXMLStoreType; } @end

// --- Koordinator ---
@interface CDWeak : NSObject { @public id ref; } @end
@implementation CDWeak
- (id) initWith: (id) o { if ((self = [super init])) objc_storeWeak(&ref, o); return self; }
- (id) get { return objc_loadWeak(&ref); }
- (void) dealloc { objc_destroyWeak(&ref); [super dealloc]; }
@end
NSPersistentStore *CDStoreFor(NSPersistentStoreCoordinator *c, NSEntityDescription *e) {
    for (NSPersistentStore *s in c->_stores) { if (s->_ro && [c->_stores count] > 1) continue; if (!s->_config || [s->_config hasPrefix: @"PF_"]) return s; for (NSEntityDescription *x in [c->_model entitiesForConfiguration: s->_config]) if ([x->_name isEqualToString: e->_name]) return s; }
    return nil;
}
@implementation NSPersistentStoreCoordinator
- (id) initWithManagedObjectModel: (NSManagedObjectModel *) m {
    if (!m) { [self release]; [NSException raise: NSInvalidArgumentException format: @"Cannot create an NSPersistentStoreCoordinator with a nil model"]; }
    if ((self = [super init])) { _model = [m retain]; _stores = [NSMutableArray new]; _boxes = [NSMutableArray new]; _byID = [NSMutableDictionary new]; _lock = [NSRecursiveLock new]; _q = dispatch_queue_create("NSPersistentStoreCoordinator", DISPATCH_QUEUE_SERIAL); CDRegisterModel(m); }
    return self;
}
- (id) init { return [self initWithManagedObjectModel: nil]; }
- (void) dealloc { [_model release]; [_stores release]; [_boxes release]; [_byID release]; [_lock release]; [_name release]; if (_q) dispatch_release(_q); [super dealloc]; }
- (NSManagedObjectModel *) managedObjectModel { return _model; }
- (NSArray *) persistentStores { @synchronized (_stores) { return [[_stores copy] autorelease]; } }
- (NSString *) name { return _name; }
- (void) setName: (NSString *) n { n = [n copy]; [_name release]; _name = n; }
- (id) delegate { return nil; }
- (void) setDelegate: (id) d {}
- (void) lock { [_lock lock]; } - (void) unlock { [_lock unlock]; } - (BOOL) tryLock { return [_lock tryLock]; }
- (void) performBlock: (void (^)(void)) b { b = [b copy]; dispatch_async(_q, ^{ NSAutoreleasePool *p = [NSAutoreleasePool new]; b(); [b release]; [p release]; }); }
- (void) performBlockAndWait: (void (^)(void)) b { static const char me; if (dispatch_get_specific(&me) == self) { b(); return; } dispatch_queue_set_specific(_q, &me, self, NULL); dispatch_sync(_q, b); }
static NSMutableDictionary *types;
+ (NSDictionary *) registeredStoreTypes { return [NSDictionary dictionaryWithObjectsAndKeys: [NSValue valueWithNonretainedObject: [CDSQLStore class]], NSSQLiteStoreType, [NSValue valueWithNonretainedObject: [CDFileStore class]], NSBinaryStoreType, [NSValue valueWithNonretainedObject: [CDMemoryStore class]], NSInMemoryStoreType, nil]; }
+ (void) registerStoreClass: (Class) c forStoreType: (NSString *) t { if (!types) types = [NSMutableDictionary new]; if (c) [types setObject: c forKey: t]; else [types removeObjectForKey: t]; }
static Class storeClass(NSString *t, NSURL *u) {
    if (!t && u) { NSData *d = [NSData dataWithContentsOfURL: u options: NSDataReadingMappedIfSafe error: NULL]; t = [d length] < 16 || !memcmp([d bytes], "SQLite format 3", 15) ? NSSQLiteStoreType : NSBinaryStoreType; }
    Class c = [types objectForKey: t]; if (c) return c;
    if (!t || [t isEqualToString: NSSQLiteStoreType] || [t hasSuffix: @".sqlite"]) return [CDSQLStore class];
    if ([t isEqualToString: NSInMemoryStoreType]) return [CDMemoryStore class];
    if ([t isEqualToString: NSXMLStoreType]) return [CDXMLStore class];
    return [t isEqualToString: NSBinaryStoreType] ? [CDFileStore class] : Nil;
}
- (void) cdNote: (NSString *) key store: (NSPersistentStore *) s { [[NSNotificationCenter defaultCenter] postNotificationName: NSPersistentStoreCoordinatorStoresDidChangeNotification object: self userInfo: [NSDictionary dictionaryWithObject: [NSArray arrayWithObject: s] forKey: key]]; }
- (NSPersistentStore *) addPersistentStoreWithType: (NSString *) t configuration: (NSString *) c URL: (NSURL *) u options: (NSDictionary *) o error: (NSError **) e {
    Class k = storeClass(t, u); if (!k) { if (e) *e = CDError(134000, [NSString stringWithFormat: @"Unknown store type %@", t], nil); return nil; }
    for (NSPersistentStore *x in [self persistentStores]) if (u && [[x->_url path] isEqualToString: [u path]]) { return x; }
    NSPersistentStore *s = [[[k alloc] initWithPersistentStoreCoordinator: self configurationName: c URL: u options: o] autorelease]; NSError *er = nil;
    if (![s->_meta objectForKey: NSStoreModelVersionHashesKey]) { NSMutableDictionary *h = [NSMutableDictionary dictionary]; for (NSEntityDescription *x in [_model entitiesForConfiguration: c]) [h setObject: [x versionHash] forKey: x->_name]; [s->_meta setObject: h forKey: NSStoreModelVersionHashesKey]; [s->_meta setObject: @"1" forKey: @"ClokeOSHashes"]; [s->_meta setObject: [[_model versionIdentifiers] allObjects] forKey: NSStoreModelVersionIdentifiersKey]; [s->_meta setObject: [NSNumber numberWithInt: 3] forKey: NSStoreModelVersionHashesVersionKey]; }
    if (![s cdOpen: &er]) { if (e) *e = er ?: CDError(CDErrOpen, @"The persistent store could not be opened.", nil); return nil; }
    @synchronized (_stores) { [_stores addObject: s]; }
    [s didAddToPersistentStoreCoordinator: self]; [self cdNote: NSAddedPersistentStoresKey store: s];
    return s;
}
- (void) addPersistentStoreWithDescription: (NSPersistentStoreDescription *) d completionHandler: (void (^)(NSPersistentStoreDescription *, NSError *)) h {
    void (^run)(void) = ^{ NSError *e = nil; [self addPersistentStoreWithType: d->_type configuration: d->_config URL: d->_url options: d->_opts error: &e]; if (h) h(d, e); };
    if (d->_async) { run = [[run copy] autorelease]; dispatch_async(dispatch_get_global_queue(0, 0), run); } else run();
}
- (BOOL) removePersistentStore: (NSPersistentStore *) s error: (NSError **) e {
    if (!s) return NO; [[s retain] autorelease];
    [[NSNotificationCenter defaultCenter] postNotificationName: NSPersistentStoreCoordinatorWillRemoveStoreNotification object: s]; [s willRemoveFromPersistentStoreCoordinator: self];
    @synchronized (_stores) { [_stores removeObjectIdenticalTo: s]; } [s cdClose]; [self cdNote: NSRemovedPersistentStoresKey store: s]; return YES;
}
- (NSPersistentStore *) persistentStoreForURL: (NSURL *) u { for (NSPersistentStore *s in [self persistentStores]) if ([[s->_url path] isEqualToString: [u path]]) return s; return nil; }
- (NSURL *) URLForPersistentStore: (NSPersistentStore *) s { return s->_url; }
- (BOOL) setURL: (NSURL *) u forPersistentStore: (NSPersistentStore *) s { [s setURL: u]; return YES; }
- (NSDictionary *) metadataForPersistentStore: (NSPersistentStore *) s { return [s metadata]; }
- (void) setMetadata: (NSDictionary *) m forPersistentStore: (NSPersistentStore *) s { [s setMetadata: m]; }
+ (NSDictionary *) metadataForPersistentStoreOfType: (NSString *) t URL: (NSURL *) u options: (NSDictionary *) o error: (NSError **) e {
    if (![[NSFileManager defaultManager] fileExistsAtPath: [u path]]) { if (e) *e = CDError(260, @"The file couldn’t be opened because there is no such file.", nil); return nil; }
    Class k = storeClass(t, u); if (k == [CDSQLStore class]) return CDSQLMetadata(u, e);
    if ([k isSubclassOfClass: [CDFileStore class]]) { NSDictionary *d = nil; @try { d = [NSKeyedUnarchiver unarchiveObjectWithFile: [u path]]; } @catch (NSException *x) {} if ([d isKindOfClass: [NSDictionary class]] && [d objectForKey: @"meta"]) return [d objectForKey: @"meta"]; }
    NSDictionary *m = k ? [k metadataForPersistentStoreWithURL: u error: e] : nil; if (!m && e && !*e) *e = CDError(CDErrOpen, @"Unknown store format", nil); return m;
}
+ (NSDictionary *) metadataForPersistentStoreOfType: (NSString *) t URL: (NSURL *) u error: (NSError **) e { return [self metadataForPersistentStoreOfType: t URL: u options: nil error: e]; }
+ (NSDictionary *) metadataForPersistentStoreWithURL: (NSURL *) u error: (NSError **) e { return [self metadataForPersistentStoreOfType: nil URL: u options: nil error: e]; }
+ (BOOL) setMetadata: (NSDictionary *) m forPersistentStoreOfType: (NSString *) t URL: (NSURL *) u options: (NSDictionary *) o error: (NSError **) e { return storeClass(t, u) == [CDSQLStore class] ? CDSQLSetMetadata(u, m, e) : NO; }
+ (BOOL) setMetadata: (NSDictionary *) m forPersistentStoreOfType: (NSString *) t URL: (NSURL *) u error: (NSError **) e { return [self setMetadata: m forPersistentStoreOfType: t URL: u options: nil error: e]; }
static BOOL wipe(NSURL *u) { NSFileManager *f = [NSFileManager defaultManager]; for (NSString *x in [NSArray arrayWithObjects: @"", @"-wal", @"-shm", nil]) { NSString *p = [[u path] stringByAppendingString: x]; if ([f fileExistsAtPath: p] && ![f removeItemAtPath: p error: NULL]) return NO; } return YES; }
- (BOOL) destroyPersistentStoreAtURL: (NSURL *) u withType: (NSString *) t options: (NSDictionary *) o error: (NSError **) e { return wipe(u); }
- (BOOL) replacePersistentStoreAtURL: (NSURL *) d destinationOptions: (NSDictionary *) o withPersistentStoreFromURL: (NSURL *) s sourceOptions: (NSDictionary *) so storeType: (NSString *) t error: (NSError **) e {
    if (storeClass(t, s) == [CDSQLStore class]) return wipe(d) && CDSQLCopy(s, d, e);
    return wipe(d) && [[NSFileManager defaultManager] copyItemAtURL: s toURL: d error: e];
}
- (NSPersistentStore *) migratePersistentStore: (NSPersistentStore *) s toURL: (NSURL *) u options: (NSDictionary *) o withType: (NSString *) t error: (NSError **) e {
    if (storeClass(t, u) != [s class] || ![s->_url path]) { if (e) *e = CDError(CDErrMigration, @"Umwandeln zwischen Speicherarten wird nicht unterstützt.", nil); return nil; }
    if (![self replacePersistentStoreAtURL: u destinationOptions: o withPersistentStoreFromURL: s->_url sourceOptions: nil storeType: [s type] error: e]) return nil;
    NSString *c = [[s->_config copy] autorelease]; [self removePersistentStore: s error: NULL];
    return [self addPersistentStoreWithType: t configuration: c URL: u options: o error: e];
}
- (NSManagedObjectID *) managedObjectIDForURIRepresentation: (NSURL *) u {
    if (![[u scheme] isEqualToString: @"x-coredata"]) return nil;
    NSArray *p = [[u path] pathComponents]; if ([p count] < 3) return nil;
    NSEntityDescription *e = [[_model entitiesByName] objectForKey: [p objectAtIndex: 1]]; NSString *l = [p objectAtIndex: 2]; if (!e || ![l hasPrefix: @"p"]) return nil;
    for (NSPersistentStore *s in [self persistentStores]) if ([[s identifier] caseInsensitiveCompare: [u host] ?: @""] == NSOrderedSame) return CDMakeID(s, e, [[l substringFromIndex: 1] longLongValue]);
    return nil;
}
- (NSManagedObjectID *) managedObjectIDFromUTF8String: (const char *) s length: (NSUInteger) n { NSString *x = [[[NSString alloc] initWithBytes: s length: n encoding: NSUTF8StringEncoding] autorelease]; return x ? [self managedObjectIDForURIRepresentation: [NSURL URLWithString: x]] : nil; }
- (BOOL) obtainPermanentIDsForObjects: (NSArray *) a error: (NSError **) e { return [a count] ? [((NSManagedObject *) [a objectAtIndex: 0])->_ctx obtainPermanentIDsForObjects: a error: e] : YES; }
- (id) executeRequest: (NSPersistentStoreRequest *) r withContext: (NSManagedObjectContext *) c error: (NSError **) e { return [c executeRequest: r error: e]; }
- (id) currentPersistentHistoryTokenFromStores: (NSArray *) s { return nil; }
- (void) cdAttach: (NSManagedObjectContext *) c { @synchronized (_boxes) { for (NSUInteger i = [_boxes count]; i--;) { id x = [[_boxes objectAtIndex: i] get]; if (!x) [_boxes removeObjectAtIndex: i]; else if (x == c) return; } CDWeak *w = [[CDWeak alloc] initWith: c]; [_boxes addObject: w]; [w release]; } }
- (void) cdSaved: (NSManagedObjectContext *) from info: (NSDictionary *) info {
    NSMutableArray *cs = [NSMutableArray array]; @synchronized (_boxes) { for (CDWeak *w in _boxes) { NSManagedObjectContext *c = [w get]; if (c && c != from && c->_auto && c->_parent == from->_parent) [cs addObject: c]; else if (c && c->_auto && c->_parent == from) [cs addObject: c]; } }
    if (![cs count]) return;
    NSMutableDictionary *ids = [NSMutableDictionary dictionary]; // nur IDs über die Fadengrenze geben
    for (NSString *k in info) { NSMutableArray *a = [NSMutableArray array]; for (id o in [info objectForKey: k]) [a addObject: [o isKindOfClass: [NSManagedObject class]] ? ((NSManagedObject *) o)->_oid : o]; [ids setObject: a forKey: k]; }
    for (NSManagedObjectContext *c in cs) { if (c->_ctype == 0) [c cdMerge: ids]; else [c performBlock: ^{ [c cdMerge: ids]; }]; }
}
@end

// --- Container ---
@implementation NSPersistentStoreDescription
+ (id) persistentStoreDescriptionWithURL: (NSURL *) u { return [[[self alloc] initWithURL: u] autorelease]; }
- (id) init { return [self initWithURL: [NSURL fileURLWithPath: @"/dev/null"]]; }
- (id) initWithURL: (NSURL *) u { if ((self = [super init])) { _url = [u copy]; _type = [NSSQLiteStoreType copy]; _opts = [[NSMutableDictionary alloc] initWithObjectsAndKeys: (id) kCFBooleanTrue, NSMigratePersistentStoresAutomaticallyOption, (id) kCFBooleanTrue, NSInferMappingModelAutomaticallyOption, nil]; } return self; }
- (id) copyWithZone: (NSZone *) z { NSPersistentStoreDescription *d = [[NSPersistentStoreDescription alloc] initWithURL: _url]; [d setType: _type]; [d setConfiguration: _config]; [d->_opts setDictionary: _opts]; d->_async = _async; return d; }
- (void) dealloc { [_url release]; [_type release]; [_config release]; [_opts release]; [super dealloc]; }
PROPC(NSString *, type, setType, _type) PROPC(NSString *, configuration, setConfiguration, _config) PROPC(NSURL *, URL, setURL, _url) NUM(BOOL, shouldAddStoreAsynchronously, setShouldAddStoreAsynchronously, _async)
- (NSDictionary *) options { return [[_opts copy] autorelease]; }
- (void) setOption: (id) v forKey: (NSString *) k { if (v) [_opts setObject: v forKey: k]; else [_opts removeObjectForKey: k]; }
- (NSDictionary *) sqlitePragmas { return [_opts objectForKey: NSSQLitePragmasOption] ?: [NSDictionary dictionary]; }
- (void) setValue: (id) v forPragmaNamed: (NSString *) n { NSMutableDictionary *d = [NSMutableDictionary dictionaryWithDictionary: [self sqlitePragmas]]; if (v) [d setObject: v forKey: n]; else [d removeObjectForKey: n]; [_opts setObject: d forKey: NSSQLitePragmasOption]; }
- (BOOL) isReadOnly { return [[_opts objectForKey: NSReadOnlyPersistentStoreOption] boolValue]; }
- (void) setReadOnly: (BOOL) b { [_opts setObject: [NSNumber numberWithBool: b] forKey: NSReadOnlyPersistentStoreOption]; }
- (NSTimeInterval) timeout { return [[_opts objectForKey: NSPersistentStoreTimeoutOption] doubleValue]; }
- (void) setTimeout: (NSTimeInterval) t { [_opts setObject: [NSNumber numberWithDouble: t] forKey: NSPersistentStoreTimeoutOption]; }
- (BOOL) shouldMigrateStoreAutomatically { return [[_opts objectForKey: NSMigratePersistentStoresAutomaticallyOption] boolValue]; }
- (void) setShouldMigrateStoreAutomatically: (BOOL) b { [_opts setObject: [NSNumber numberWithBool: b] forKey: NSMigratePersistentStoresAutomaticallyOption]; }
- (BOOL) shouldInferMappingModelAutomatically { return [[_opts objectForKey: NSInferMappingModelAutomaticallyOption] boolValue]; }
- (void) setShouldInferMappingModelAutomatically: (BOOL) b { [_opts setObject: [NSNumber numberWithBool: b] forKey: NSInferMappingModelAutomaticallyOption]; }
@end
@implementation NSPersistentContainer
+ (NSURL *) defaultDirectoryURL {
    NSString *p = [NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES) objectAtIndex: 0], *n = [[NSBundle mainBundle] objectForInfoDictionaryKey: @"CFBundleName"] ?: [[NSProcessInfo processInfo] processName];
    p = [p stringByAppendingPathComponent: n]; [[NSFileManager defaultManager] createDirectoryAtPath: p withIntermediateDirectories: YES attributes: nil error: NULL]; return [NSURL fileURLWithPath: p];
}
+ (id) persistentContainerWithName: (NSString *) n { return [[[self alloc] initWithName: n] autorelease]; }
+ (id) persistentContainerWithName: (NSString *) n managedObjectModel: (NSManagedObjectModel *) m { return [[[self alloc] initWithName: n managedObjectModel: m] autorelease]; }
- (id) initWithName: (NSString *) n {
    NSManagedObjectModel *m = nil; NSMutableArray *bs = [NSMutableArray arrayWithObjects: [NSBundle mainBundle], [NSBundle bundleForClass: [self class]], nil];
    for (NSBundle *b in bs) { NSURL *u = [b URLForResource: n withExtension: @"momd"] ?: [b URLForResource: n withExtension: @"mom"]; if (u) { m = [[[NSManagedObjectModel alloc] initWithContentsOfURL: u] autorelease]; break; } }
    if (!m) { NSLog(@"CoreData: error: Failed to load model named %@", n); m = [[NSManagedObjectModel new] autorelease]; }
    return [self initWithName: n managedObjectModel: m];
}
- (id) initWithName: (NSString *) n managedObjectModel: (NSManagedObjectModel *) m {
    if (!(self = [super init])) return nil;
    _name = [n copy]; _model = [m retain]; _psc = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel: m];
    _view = [[NSManagedObjectContext alloc] initWithConcurrencyType: 2]; [_view setPersistentStoreCoordinator: _psc];
    _descs = [[NSArray alloc] initWithObjects: [NSPersistentStoreDescription persistentStoreDescriptionWithURL: [[[self class] defaultDirectoryURL] URLByAppendingPathComponent: [n stringByAppendingPathExtension: @"sqlite"]]], nil];
    return self;
}
- (void) dealloc { [_name release]; [_model release]; [_view release]; [_psc release]; [_descs release]; [super dealloc]; }
- (NSString *) name { return _name; } - (NSManagedObjectModel *) managedObjectModel { return _model; } - (NSPersistentStoreCoordinator *) persistentStoreCoordinator { return _psc; } - (NSManagedObjectContext *) viewContext { return _view; }
PROPC(NSArray *, persistentStoreDescriptions, setPersistentStoreDescriptions, _descs)
- (void) loadPersistentStoresWithCompletionHandler: (void (^)(NSPersistentStoreDescription *, NSError *)) h { for (NSPersistentStoreDescription *d in _descs) [_psc addPersistentStoreWithDescription: d completionHandler: h]; }
- (NSManagedObjectContext *) newBackgroundContext { NSManagedObjectContext *c = [[NSManagedObjectContext alloc] initWithConcurrencyType: 1]; [c setPersistentStoreCoordinator: _psc]; return c; }
- (void) performBackgroundTask: (void (^)(NSManagedObjectContext *)) b { NSManagedObjectContext *c = [self newBackgroundContext]; [c performBlock: ^{ b(c); }]; [c release]; }
@end

// Umzug zwischen Modellen: nur die automatische Anpassung (CDSQLStore cdOpen:); diese Klassen sind da, damit Programme starten
@interface NSMappingModel : NSObject @end
@implementation NSMappingModel
+ (id) mappingModelFromBundles: (NSArray *) b forSourceModel: (id) s destinationModel: (id) d { return nil; }
+ (id) inferredMappingModelForSourceModel: (id) s destinationModel: (id) d error: (NSError **) e { return [[NSMappingModel new] autorelease]; }
- (id) initWithContentsOfURL: (NSURL *) u { return [self init]; } - (NSArray *) entityMappings { return [NSArray array]; } - (void) setEntityMappings: (NSArray *) a {}
@end
@interface NSEntityMapping : NSObject @end
@implementation NSEntityMapping @end
@interface NSPropertyMapping : NSObject @end
@implementation NSPropertyMapping @end
@interface NSEntityMigrationPolicy : NSObject @end
@implementation NSEntityMigrationPolicy @end
@interface NSMigrationManager : NSObject @end
@implementation NSMigrationManager
- (id) initWithSourceModel: (id) s destinationModel: (id) d { return [self init]; }
- (BOOL) migrateStoreFromURL: (NSURL *) s type: (NSString *) st options: (NSDictionary *) so withMappingModel: (id) m toDestinationURL: (NSURL *) d destinationType: (NSString *) dt destinationOptions: (NSDictionary *) o error: (NSError **) e { if (e) *e = CDError(CDErrMigration, @"Umzug mit eigenem Abbildungsmodell wird nicht unterstützt.", nil); return NO; }
@end
@interface NSQueryGenerationToken : NSObject @end
@implementation NSQueryGenerationToken + (id) currentQueryGenerationToken { static id t; if (!t) t = [NSQueryGenerationToken new]; return t; } - (id) copyWithZone: (NSZone *) z { return [self retain]; } @end
@interface NSPersistentHistoryToken : NSObject @end
@implementation NSPersistentHistoryToken @end
@interface NSPersistentHistoryChangeRequest : NSPersistentStoreRequest @end
@implementation NSPersistentHistoryChangeRequest
+ (id) fetchHistoryAfterToken: (id) t { return [[self new] autorelease]; } + (id) fetchHistoryAfterDate: (id) d { return [[self new] autorelease]; } + (id) deleteHistoryBeforeToken: (id) t { return [[self new] autorelease]; } + (id) deleteHistoryBeforeDate: (id) d { return [[self new] autorelease]; }
- (void) setResultType: (NSInteger) t {}
@end
@interface NSCoreDataCoreSpotlightDelegate : NSObject @end
@implementation NSCoreDataCoreSpotlightDelegate @end
@interface NSPersistentCloudKitContainer : NSPersistentContainer @end
@implementation NSPersistentCloudKitContainer - (BOOL) initializeCloudKitSchemaWithOptions: (NSUInteger) o error: (NSError **) e { return YES; } - (BOOL) canUpdateRecordForManagedObjectWithID: (id) i { return YES; } - (BOOL) canDeleteRecordForManagedObjectWithID: (id) i { return YES; } @end
@interface NSPersistentCloudKitContainerOptions : NSObject { NSString *_id; } @end
@implementation NSPersistentCloudKitContainerOptions - (id) initWithContainerIdentifier: (NSString *) s { if ((self = [super init])) _id = [s copy]; return self; } - (NSString *) containerIdentifier { return _id; } @end

// Einfacher Beobachter für Listen: ein Abschnitt je sectionNameKeyPath, bei Änderungen neu geholt
@interface NSFetchedResultsController : NSObject { NSFetchRequest *_r; NSManagedObjectContext *_c; NSString *_k, *_cache; id _d; NSArray *_o, *_s; } @end
@interface CDSection : NSObject { @public NSString *name; NSMutableArray *objs; } @end
@implementation CDSection - (void) dealloc { [name release]; [objs release]; [super dealloc]; } - (NSString *) name { return name; } - (NSString *) indexTitle { return [name length] ? [[name substringToIndex: 1] uppercaseString] : @""; } - (NSUInteger) numberOfObjects { return [objs count]; } - (NSArray *) objects { return objs; } @end
@implementation NSFetchedResultsController
- (id) initWithFetchRequest: (NSFetchRequest *) r managedObjectContext: (NSManagedObjectContext *) c sectionNameKeyPath: (NSString *) k cacheName: (NSString *) n { if ((self = [super init])) { _r = [r retain]; _c = [c retain]; _k = [k copy]; _cache = [n copy]; [[NSNotificationCenter defaultCenter] addObserver: self selector: @selector(cdChanged:) name: NSManagedObjectContextObjectsDidChangeNotification object: c]; } return self; }
- (void) dealloc { [[NSNotificationCenter defaultCenter] removeObserver: self]; [_r release]; [_c release]; [_k release]; [_cache release]; [_o release]; [_s release]; [super dealloc]; }
+ (void) deleteCacheWithName: (NSString *) n {}
- (NSFetchRequest *) fetchRequest { return _r; } - (NSManagedObjectContext *) managedObjectContext { return _c; } - (NSString *) sectionNameKeyPath { return _k; } - (NSString *) cacheName { return _cache; } - (id) delegate { return _d; } - (void) setDelegate: (id) d { _d = d; } - (NSArray *) fetchedObjects { return _o; } - (NSArray *) sections { return _s; }
- (BOOL) performFetch: (NSError **) e {
    NSArray *a = [_c executeFetchRequest: _r error: e]; if (!a) return NO; NSMutableArray *s = [NSMutableArray array]; CDSection *cur = nil;
    for (id o in a) { NSString *n = _k ? [[o valueForKeyPath: _k] description] ?: @"" : @""; if (!cur || ![cur->name isEqualToString: n]) { cur = [[CDSection new] autorelease]; cur->name = [n copy]; cur->objs = [NSMutableArray new]; [s addObject: cur]; } [cur->objs addObject: o]; }
    if (!_k && ![s count]) { cur = [[CDSection new] autorelease]; cur->name = @""; cur->objs = [NSMutableArray new]; [s addObject: cur]; }
    a = [a copy]; [_o release]; _o = a; s = [s copy]; [_s release]; _s = s; return YES;
}
- (void) cdChanged: (NSNotification *) n {
    if (!_o) return; NSArray *old = [[_o retain] autorelease]; NSSet *u = [[n userInfo] objectForKey: NSUpdatedObjectsKey]; if (![self performFetch: NULL]) return;
    BOOL hit = ![old isEqualToArray: _o]; for (id o in _o) if (!hit && [u containsObject: o]) hit = YES;
    if (hit && [_d respondsToSelector: @selector(controllerWillChangeContent:)]) [_d performSelector: @selector(controllerWillChangeContent:) withObject: self];
    if (hit && [_d respondsToSelector: @selector(controllerDidChangeContent:)]) [_d performSelector: @selector(controllerDidChangeContent:) withObject: self];
}
- (id) objectAtIndexPath: (NSIndexPath *) p { return [((CDSection *) [_s objectAtIndex: [p indexAtPosition: 0]])->objs objectAtIndex: [p indexAtPosition: 1]]; }
- (NSIndexPath *) indexPathForObject: (id) o { for (NSUInteger s = 0; s < [_s count]; s++) { NSUInteger i = [((CDSection *) [_s objectAtIndex: s])->objs indexOfObjectIdenticalTo: o]; if (i != NSNotFound) { NSUInteger x[2] = { s, i }; return [NSIndexPath indexPathWithIndexes: x length: 2]; } } return nil; }
@end

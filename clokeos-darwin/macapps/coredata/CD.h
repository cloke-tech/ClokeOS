// CoreData für ClokeOS: eigene Umsetzung mit Apples SQLite-Dateiformat (Z-Tabellen), Speicher- und Binärablage.
// Ersetzt Cocotrons Gerüst; gebaut von macapps/appkit.sh. Alles MRC.
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#include <pthread.h>
#include <sqlite3.h>
@class NSProgress;

@class NSManagedObjectModel, NSEntityDescription, NSManagedObjectContext, NSManagedObjectID, NSPersistentStore, NSPersistentStoreCoordinator,
       NSRelationshipDescription, NSFetchRequest, NSMergePolicy, NSFetchIndexDescription;

enum { CDInt16 = 100, CDInt32 = 200, CDInt64 = 300, CDDecimal = 400, CDDouble = 500, CDFloat = 600, CDString = 700, CDBool = 800, CDDate = 900,
       CDBinary = 1000, CDUUID = 1100, CDURI = 1200, CDTransformable = 1800, CDObjectID = 2000 };
enum { CDNoAction, CDNullify, CDCascade, CDDeny };
enum { CDAttr, CDToOne, CDToMany, CDFetched };
enum { CDErrValidation = 1560, CDErrMandatory = 1570, CDErrDeny = 1600, CDErrOpen = 134080, CDErrIncompatible = 134100, CDErrSave = 134030,
       CDErrConstraint = 133021, CDErrMerge = 133020, CDErrMigration = 134110 };

@interface NSPropertyDescription : NSObject <NSCoding, NSCopying> {
@public
    NSEntityDescription *_ent; // nicht gehalten
    NSString *_name, *_renaming, *_hashModifier;
    BOOL _optional, _transient, _indexed, _spotlight;
    NSDictionary *_userInfo;
    NSArray *_valPreds, *_valWarnings;
}
- (NSEntityDescription *) entity;
- (NSString *) name;
- (void) setName: (NSString *) n;
- (BOOL) isOptional;
- (BOOL) isTransient;
@end
@interface NSAttributeDescription : NSPropertyDescription {
@public
    NSUInteger _type;
    NSString *_valueClass, *_transformer;
    id _default;
    BOOL _external, _cloudEnc, _history;
}
- (NSUInteger) attributeType;
- (id) defaultValue;
@end
@interface NSRelationshipDescription : NSPropertyDescription {
@public
    NSEntityDescription *_dest; // nicht gehalten
    NSRelationshipDescription *_inv; // nicht gehalten
    NSString *_destName, *_invName;
    NSUInteger _rule, _min, _max;
    BOOL _ordered;
}
- (NSEntityDescription *) destinationEntity;
- (NSRelationshipDescription *) inverseRelationship;
- (BOOL) isToMany;
@end
@interface NSFetchedPropertyDescription : NSPropertyDescription { NSFetchRequest *_req; }
- (NSFetchRequest *) fetchRequest;
@end
@interface NSExpressionDescription : NSPropertyDescription { @public NSExpression *_expr; NSUInteger _rtype; }
- (NSExpression *) expression;
@end

typedef struct { NSPropertyDescription *d; NSString *name; unsigned char kind; BOOL transient, ordered; int type; NSString *inv; } CDProp;

@interface NSEntityDescription : NSObject <NSCoding, NSCopying, NSFastEnumeration> {
@public
    NSString *_name, *_class, *_renaming, *_hashModifier;
    NSManagedObjectModel *_model; // nicht gehalten
    NSEntityDescription *_super; // nicht gehalten
    NSMutableDictionary *_own, *_subs;
    NSArray *_unique, *_indexes, *_compound;
    NSDictionary *_userInfo;
    NSDictionary *_all, *_attrs, *_rels;
    BOOL _abstract;
    CDProp *_p; int _n; CFMutableDictionaryRef _idx; Class _cls;
}
+ (NSEntityDescription *) entityForName: (NSString *) n inManagedObjectContext: (NSManagedObjectContext *) c;
- (NSString *) name;
- (NSString *) managedObjectClassName;
- (NSManagedObjectModel *) managedObjectModel;
- (NSEntityDescription *) superentity;
- (NSArray *) subentities;
- (NSArray *) properties;
- (NSDictionary *) propertiesByName;
- (NSArray *) uniquenessConstraints;
- (NSArray *) indexes;
- (BOOL) isKindOfEntity: (NSEntityDescription *) e;
- (BOOL) isAbstract;
- (NSData *) versionHash;
@end
int CDIndex(NSEntityDescription *e, NSString *name); // -1, wenn unbekannt
void CDFreeze(NSEntityDescription *e);
NSEntityDescription *CDRoot(NSEntityDescription *e);
NSArray *CDWithSubs(NSEntityDescription *e);

@interface NSManagedObjectModel : NSObject <NSCoding, NSCopying, NSFastEnumeration> {
@public
    NSMutableDictionary *_ents, *_configs, *_templates;
    NSSet *_versions;
    NSDictionary *_loc;
}
+ (NSManagedObjectModel *) mergedModelFromBundles: (NSArray *) b;
- (id) initWithContentsOfURL: (NSURL *) u;
- (NSArray *) entities;
- (NSDictionary *) entitiesByName;
- (NSArray *) entitiesForConfiguration: (NSString *) c;
- (NSDictionary *) entityVersionHashesByName;
- (BOOL) isConfiguration: (NSString *) c compatibleWithStoreMetadata: (NSDictionary *) m;
- (NSSet *) versionIdentifiers;
@end
NSEntityDescription *CDEntityForClass(Class c);
void CDRegisterModel(NSManagedObjectModel *m);

@interface NSManagedObjectID : NSObject <NSCopying> {
@public
    NSPersistentStore *_store; NSString *_storeID; NSEntityDescription *_ent; int64_t _pk; BOOL _temp;
}
- (NSEntityDescription *) entity;
- (BOOL) isTemporaryID;
- (NSURL *) URIRepresentation;
@end
NSManagedObjectID *CDMakeID(NSPersistentStore *s, NSEntityDescription *e, int64_t pk); // autoreleased
NSManagedObjectID *CDTempID(NSEntityDescription *e);

@interface CDDelta : NSObject { @public NSMutableSet *add, *rem; } @end

enum { CDF_INS = 1, CDF_UPD = 2, CDF_DEL = 4, CDF_GONE = 8, CDF_FIRING = 16 };
@interface NSManagedObject : NSObject {
@public
    NSManagedObjectContext *_ctx; // nicht gehalten
    NSManagedObjectID *_oid;
    NSEntityDescription *_e;
    id *_v, *_snap;
    NSMutableDictionary *_delta;
    int64_t _opt;
    unsigned _f;
}
- (id) initWithEntity: (NSEntityDescription *) e insertIntoManagedObjectContext: (NSManagedObjectContext *) c;
- (NSManagedObjectID *) objectID;
- (NSEntityDescription *) entity;
- (NSManagedObjectContext *) managedObjectContext;
- (id) primitiveValueForKey: (NSString *) k;
- (NSDictionary *) changedValues;
- (void) awakeFromInsert;
- (void) awakeFromFetch;
- (void) willSave;
- (void) didSave;
- (void) prepareForDeletion;
- (void) willTurnIntoFault;
- (void) didTurnIntoFault;
- (BOOL) validateForInsert: (NSError **) e;
- (BOOL) validateForUpdate: (NSError **) e;
- (BOOL) validateForDelete: (NSError **) e;
@end
extern id CDUnloaded; // zu-n-Beziehung noch nicht gelesen
NSManagedObject *CDNewObject(NSEntityDescription *e, NSManagedObjectContext *c, NSManagedObjectID *oid); // retained, Fault
void CDAlloc(NSManagedObject *o);          // _v anlegen (leer, zu-n = CDUnloaded)
void CDPut(NSManagedObject *o, int i, id v); // roh setzen, ohne Meldungen
id CDGet(NSManagedObject *o, int i);
void CDSet(NSManagedObject *o, int i, id v); // mit Gegenbeziehung und Meldungen
void CDClear(NSManagedObject *o);          // zurück zum Fault
void CDClean(NSManagedObject *o);          // Zustand = gesichert
void CDManyRaw(NSManagedObject *o, int i, NSManagedObject *x, BOOL add, BOOL track);
id CDCopyValue(id v);

@interface NSMergePolicy : NSObject <NSCoding> { @public NSUInteger _type; }
- (id) initWithMergeType: (NSUInteger) t;
- (NSUInteger) mergeType; // 0 Fehler, 1 Datei gewinnt, 2 Objekt gewinnt, 3 überschreiben, 4 zurückrollen
@end
@interface NSMergeConflict : NSObject { @public NSManagedObject *_obj; NSUInteger _old, _new; NSDictionary *_objSnap, *_perSnap; } @end
@interface NSConstraintConflict : NSObject { @public NSArray *_constraint, *_objs; NSDictionary *_vals; } @end

@interface NSPersistentStoreRequest : NSObject <NSCopying> { @public NSArray *_stores; }
- (NSUInteger) requestType; // 1 Holen, 2 Sichern, 5 Stapel-Einfügen, 6 Stapel-Ändern, 7 Stapel-Löschen
@end
@interface NSFetchRequest : NSPersistentStoreRequest <NSCoding> {
@public
    NSEntityDescription *_ent; NSString *_entName; NSPredicate *_pred, *_having; NSArray *_sort, *_props, *_group, *_prefetch;
    NSUInteger _limit, _offset, _batch, _rt; BOOL _sub, _pend, _distinct, _faults, _vals, _refresh;
}
+ (NSFetchRequest *) fetchRequestWithEntityName: (NSString *) n;
- (NSEntityDescription *) entity;
- (void) setEntity: (NSEntityDescription *) e;
- (void) setPredicate: (NSPredicate *) p;
- (void) setResultType: (NSUInteger) t; // 0 Objekte, 1 IDs, 2 Wörterbücher, 4 Anzahl
@end
@interface NSSaveChangesRequest : NSPersistentStoreRequest { @public NSSet *_i, *_u, *_d, *_l; } @end
@interface NSBatchInsertRequest : NSPersistentStoreRequest { @public NSString *_entName; NSEntityDescription *_ent; NSArray *_objs; BOOL (^_dict)(NSMutableDictionary *); BOOL (^_mo)(NSManagedObject *); NSUInteger _rt; } @end
@interface NSBatchUpdateRequest : NSPersistentStoreRequest { @public NSString *_entName; NSEntityDescription *_ent; NSPredicate *_pred; NSDictionary *_props; BOOL _sub; NSUInteger _rt; } @end
@interface NSBatchDeleteRequest : NSPersistentStoreRequest { @public NSFetchRequest *_req; NSUInteger _rt; } @end
@interface NSPersistentStoreResult : NSObject { @public id _res; NSUInteger _rt; } - (id) result; - (NSUInteger) resultType; @end
@interface NSBatchInsertResult : NSPersistentStoreResult @end
@interface NSBatchUpdateResult : NSPersistentStoreResult @end
@interface NSBatchDeleteResult : NSPersistentStoreResult @end
@interface NSPersistentStoreAsynchronousResult : NSPersistentStoreResult { @public NSManagedObjectContext *_ctx; NSError *_err; NSProgress *_prog; } @end
@interface NSAsynchronousFetchRequest : NSPersistentStoreRequest { @public NSFetchRequest *_req; void (^_done)(id); NSInteger _est; } @end
@interface NSAsynchronousFetchResult : NSPersistentStoreAsynchronousResult { @public NSAsynchronousFetchRequest *_req; } - (NSArray *) finalResult; @end

@interface NSPersistentStore : NSObject {
@public
    NSPersistentStoreCoordinator *_psc; // nicht gehalten
    NSURL *_url; NSString *_config, *_uuid; NSDictionary *_opts; NSMutableDictionary *_meta; BOOL _ro;
}
- (id) initWithPersistentStoreCoordinator: (NSPersistentStoreCoordinator *) c configurationName: (NSString *) n URL: (NSURL *) u options: (NSDictionary *) o;
- (NSString *) type;
- (NSString *) identifier;
- (NSDictionary *) metadata;
- (void) setMetadata: (NSDictionary *) m;
// Innenleben
- (BOOL) cdOpen: (NSError **) e;
- (BOOL) cdLoad: (NSManagedObject *) o;
- (NSArray *) cdIDs: (NSManagedObject *) o rel: (int) i;
- (NSArray *) cdFetch: (NSFetchRequest *) r ctx: (NSManagedObjectContext *) c all: (BOOL) all exact: (BOOL *) exact error: (NSError **) e;
- (NSNumber *) cdCount: (NSFetchRequest *) r;
- (BOOL) cdSave: (NSManagedObjectContext *) c ins: (NSSet *) i upd: (NSSet *) u del: (NSSet *) d error: (NSError **) e;
- (id) cdBatch: (NSPersistentStoreRequest *) r ctx: (NSManagedObjectContext *) c error: (NSError **) e;
- (int64_t) cdNextPK: (NSEntityDescription *) e;
- (void) cdClose;
@end
@interface CDMemoryStore : NSPersistentStore { @public NSMutableDictionary *_rows, *_max; pthread_mutex_t _m; } @end
@interface CDFileStore : CDMemoryStore @end
@interface CDXMLStore : CDFileStore @end
@interface CDSQLStore : NSPersistentStore {
@public
    sqlite3 *_w, *_r; pthread_mutex_t _mw, _mr; NSMutableDictionary *_tabs, *_nums, *_ents, *_stmts;
}
@end
NSDictionary *CDSQLMetadata(NSURL *u, NSError **e);
BOOL CDSQLSetMetadata(NSURL *u, NSDictionary *m, NSError **e);
BOOL CDSQLCopy(NSURL *from, NSURL *to, NSError **e);

@interface NSPersistentStoreCoordinator : NSObject <NSLocking> {
@public
    NSManagedObjectModel *_model; NSMutableArray *_stores; NSMutableArray *_boxes; NSRecursiveLock *_lock; NSString *_name; dispatch_queue_t _q; NSMutableDictionary *_byID;
}
- (id) initWithManagedObjectModel: (NSManagedObjectModel *) m;
- (NSManagedObjectModel *) managedObjectModel;
- (NSArray *) persistentStores;
- (NSPersistentStore *) addPersistentStoreWithType: (NSString *) t configuration: (NSString *) c URL: (NSURL *) u options: (NSDictionary *) o error: (NSError **) e;
- (NSManagedObjectID *) managedObjectIDForURIRepresentation: (NSURL *) u;
- (void) cdAttach: (NSManagedObjectContext *) c;
- (void) cdSaved: (NSManagedObjectContext *) from info: (NSDictionary *) info;
@end
NSPersistentStore *CDStoreFor(NSPersistentStoreCoordinator *c, NSEntityDescription *e);

@interface NSManagedObjectContext : NSObject <NSCoding, NSLocking> {
@public
    NSPersistentStoreCoordinator *_psc; NSManagedObjectContext *_parent; NSUInteger _ctype; dispatch_queue_t _q; NSRecursiveLock *_lock;
    CFMutableDictionaryRef _reg; // NSManagedObjectID -> NSManagedObject, beide gehalten
    NSMutableSet *_ins, *_upd, *_del, *_nI, *_nU, *_nD, *_nR;
    NSMutableDictionary *_info; NSString *_name, *_author; id _policy; NSUndoManager *_undo; NSMutableArray *_steps; NSMutableDictionary *_assign;
    BOOL _auto, _sched, _busy, _undoing, _propagates, _retainsReg, _delInacc; NSTimeInterval _stale; id _tok;
}
- (id) initWithConcurrencyType: (NSUInteger) t;
- (NSPersistentStoreCoordinator *) persistentStoreCoordinator;
- (void) setPersistentStoreCoordinator: (NSPersistentStoreCoordinator *) c;
- (NSArray *) executeFetchRequest: (NSFetchRequest *) r error: (NSError **) e;
- (NSManagedObject *) objectWithID: (NSManagedObjectID *) i;
- (NSManagedObject *) objectRegisteredForID: (NSManagedObjectID *) i;
- (void) insertObject: (NSManagedObject *) o;
- (void) deleteObject: (NSManagedObject *) o;
- (void) processPendingChanges;
- (void) performBlock: (void (^)(void)) b;
- (void) performBlockAndWait: (void (^)(void)) b;
- (void) setMergePolicy: (id) p;
- (id) mergePolicy;
- (BOOL) save: (NSError **) e;
- (void) cdMark: (NSManagedObject *) o;
- (void) cdMerge: (NSDictionary *) info;
@end
void CDRegister(NSManagedObjectContext *c, NSManagedObject *o);

@interface NSPersistentStoreDescription : NSObject <NSCopying> { @public NSString *_type, *_config; NSURL *_url; NSMutableDictionary *_opts; BOOL _async; } @end
@interface NSPersistentContainer : NSObject { @public NSString *_name; NSManagedObjectModel *_model; NSPersistentStoreCoordinator *_psc; NSManagedObjectContext *_view; NSArray *_descs; } @end

NSError *CDError(NSInteger code, NSString *text, NSDictionary *more);
extern NSString *const NSSQLiteStoreType, *const NSBinaryStoreType, *const NSInMemoryStoreType, *const NSXMLStoreType;
extern NSString *const NSStoreTypeKey, *const NSStoreUUIDKey, *const NSStoreModelVersionHashesKey, *const NSStoreModelVersionIdentifiersKey;
extern NSString *const NSInsertedObjectsKey, *const NSUpdatedObjectsKey, *const NSDeletedObjectsKey, *const NSRefreshedObjectsKey, *const NSInvalidatedAllObjectsKey;
extern NSString *const NSReadOnlyPersistentStoreOption, *const NSSQLitePragmasOption, *const NSMigratePersistentStoresAutomaticallyOption, *const NSInferMappingModelAutomaticallyOption;
// Schritte zum Widerrufen: welches 0 = Wert/zu-1 (x alter Wert), 1 = zu-n (add: Objekt x war vorher drin), 2 = eingefügt, 3 = gelöscht
void CDStep(NSManagedObject *o, int kind, int i, id x, BOOL add);
void CDSetRaw(NSManagedObject *o, int i, id x);
// Methoden, die mehrere Quellen brauchen (Rückgabetyp BOOL darf nicht als id gelesen werden)
@interface NSFetchIndexDescription : NSObject <NSCoding, NSCopying> { @public NSString *_name; NSArray *_el; NSPredicate *_pred; NSEntityDescription *_ent; }
- (NSString *) name; - (NSArray *) elements;
@end
@interface NSFetchIndexElementDescription : NSObject <NSCoding, NSCopying> { @public NSString *_pname; NSPropertyDescription *_prop; NSUInteger _ctype; BOOL _asc; NSFetchIndexDescription *_idx; }
- (NSString *) propertyName; - (BOOL) isAscending;
@end
@interface NSManagedObjectContext (Ablage)
- (BOOL) obtainPermanentIDsForObjects: (NSArray *) a error: (NSError **) e; - (id) executeRequest: (NSPersistentStoreRequest *) r error: (NSError **) e; - (void) cdRekey: (NSManagedObject *) o to: (NSManagedObjectID *) i;
@end

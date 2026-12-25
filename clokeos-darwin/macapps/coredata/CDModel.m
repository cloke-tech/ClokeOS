// Modellbeschreibungen: NSManagedObjectModel, NSEntityDescription, Eigenschaften, Indizes. Liest von Xcodes momc übersetzte .mom/.momd.
#import "CD.h"
#include <CommonCrypto/CommonDigest.h>
#define KEYED(c) if (![(c) allowsKeyedCoding]) { [NSException raise: NSInvalidArgumentException format: @"CoreData braucht einen NSKeyedArchiver"]; }
#define SWAP(iv, val) do { id cdn_ = (val); if (iv != cdn_) { [cdn_ retain]; [(id) iv release]; *(id *) &iv = cdn_; } } while (0)
#define SWAPC(iv, val) do { id cdn_ = [(id) (val) copy]; [(id) iv release]; *(id *) &iv = cdn_; } while (0)


@implementation NSPropertyDescription
+ (BOOL) supportsSecureCoding { return YES; }
- (id) init { if ((self = [super init])) _optional = YES; return self; }
- (id) initWithCoder: (NSCoder *) c {
    KEYED(c);
    if (!(self = [super init])) return nil;
    _ent = [c decodeObjectForKey: @"NSEntity"];
    _name = [[c decodeObjectForKey: @"NSPropertyName"] copy];
    _renaming = [[c decodeObjectForKey: @"NSRenamingIdentifier"] copy];
    _hashModifier = [[c decodeObjectForKey: @"NSVersionHashModifier"] copy];
    _optional = [c decodeBoolForKey: @"NSIsOptional"];
    _transient = [c decodeBoolForKey: @"NSIsTransient"];
    _indexed = [c decodeBoolForKey: @"NSIsIndexed"];
    _userInfo = [[c decodeObjectForKey: @"NSUserInfo"] retain];
    _valPreds = [[c decodeObjectForKey: @"NSValidationPredicates"] retain];
    _valWarnings = [[c decodeObjectForKey: @"NSValidationWarnings"] retain];
    return self;
}
- (void) encodeWithCoder: (NSCoder *) c {
    KEYED(c);
    [c encodeConditionalObject: _ent forKey: @"NSEntity"];
    [c encodeObject: _name forKey: @"NSPropertyName"];
    [c encodeObject: _renaming forKey: @"NSRenamingIdentifier"];
    [c encodeObject: _hashModifier forKey: @"NSVersionHashModifier"];
    [c encodeBool: _optional forKey: @"NSIsOptional"];
    [c encodeBool: _transient forKey: @"NSIsTransient"];
    [c encodeObject: _userInfo forKey: @"NSUserInfo"];
    [c encodeObject: _valPreds forKey: @"NSValidationPredicates"];
    [c encodeObject: _valWarnings forKey: @"NSValidationWarnings"];
}
- (id) copyWithZone: (NSZone *) z {
    NSPropertyDescription *p = [[[self class] alloc] init];
    p->_name = [_name copy]; p->_renaming = [_renaming copy]; p->_hashModifier = [_hashModifier copy];
    p->_optional = _optional; p->_transient = _transient; p->_indexed = _indexed; p->_spotlight = _spotlight;
    p->_userInfo = [_userInfo copy]; p->_valPreds = [_valPreds copy]; p->_valWarnings = [_valWarnings copy];
    return p;
}
- (void) dealloc { [_name release]; [_renaming release]; [_hashModifier release]; [_userInfo release]; [_valPreds release]; [_valWarnings release]; [super dealloc]; }
- (NSEntityDescription *) entity { return _ent; }
- (NSString *) name { return _name; }
- (void) setName: (NSString *) n { SWAPC(_name, n); }
- (BOOL) isOptional { return _optional; }
- (void) setOptional: (BOOL) b { _optional = b; }
- (BOOL) isTransient { return _transient; }
- (void) setTransient: (BOOL) b { _transient = b; }
- (BOOL) isIndexed { return _indexed; }
- (void) setIndexed: (BOOL) b { _indexed = b; }
- (BOOL) isIndexedBySpotlight { return _spotlight; }
- (void) setIndexedBySpotlight: (BOOL) b { _spotlight = b; }
- (BOOL) isStoredInExternalRecord { return NO; }
- (void) setStoredInExternalRecord: (BOOL) b {}
- (BOOL) isReadOnly { return NO; }
- (NSDictionary *) userInfo { return _userInfo ?: [NSDictionary dictionary]; }
- (void) setUserInfo: (NSDictionary *) d { SWAPC(_userInfo, d); }
- (NSArray *) validationPredicates { return _valPreds ?: [NSArray array]; }
- (NSArray *) validationWarnings { return _valWarnings ?: [NSArray array]; }
- (void) setValidationPredicates: (NSArray *) p withValidationWarnings: (NSArray *) w { SWAPC(_valPreds, p); SWAPC(_valWarnings, w); }
- (NSString *) versionHashModifier { return _hashModifier; }
- (void) setVersionHashModifier: (NSString *) s { SWAPC(_hashModifier, s); }
- (NSString *) renamingIdentifier { return _renaming ?: _name; }
- (void) setRenamingIdentifier: (NSString *) s { SWAPC(_renaming, s); }
- (NSString *) cdSig { return [NSString stringWithFormat: @"%@|%@|%d%d", _name, _hashModifier, _optional, _transient]; }
- (NSData *) versionHash {
    unsigned char h[CC_SHA256_DIGEST_LENGTH]; const char *s = [[self cdSig] UTF8String];
    CC_SHA256(s, (CC_LONG) strlen(s), h);
    return [NSData dataWithBytes: h length: sizeof h];
}
- (NSString *) description { return [NSString stringWithFormat: @"(<%@: %p>), name %@, isOptional %d, isTransient %d, entity %@", [self class], self, _name, _optional, _transient, [_ent name]]; }
@end

@implementation NSAttributeDescription
- (id) initWithCoder: (NSCoder *) c {
    if (!(self = [super initWithCoder: c])) return nil;
    _type = [c decodeIntegerForKey: @"NSAttributeType"];
    _valueClass = [[c decodeObjectForKey: @"NSAttributeValueClassName"] copy];
    _default = [[c decodeObjectForKey: @"NSDefaultValue"] retain];
    _transformer = [[c decodeObjectForKey: @"NSValueTransformerName"] copy];
    _external = [c decodeBoolForKey: @"NSAllowsExternalBinaryDataStorage"] || [c decodeBoolForKey: @"NSStoresInExternalRecord"];
    return self;
}
- (void) encodeWithCoder: (NSCoder *) c {
    [super encodeWithCoder: c];
    [c encodeInteger: _type forKey: @"NSAttributeType"]; [c encodeObject: _valueClass forKey: @"NSAttributeValueClassName"];
    [c encodeObject: _default forKey: @"NSDefaultValue"]; [c encodeObject: _transformer forKey: @"NSValueTransformerName"];
    [c encodeBool: _external forKey: @"NSAllowsExternalBinaryDataStorage"];
}
- (id) copyWithZone: (NSZone *) z {
    NSAttributeDescription *a = [super copyWithZone: z];
    a->_type = _type; a->_valueClass = [_valueClass copy]; a->_default = [_default retain]; a->_transformer = [_transformer copy]; a->_external = _external;
    return a;
}
- (void) dealloc { [_valueClass release]; [_default release]; [_transformer release]; [super dealloc]; }
- (NSUInteger) attributeType { return _type; }
- (void) setAttributeType: (NSUInteger) t { _type = t; }
- (NSString *) attributeValueClassName {
    if (_valueClass) return _valueClass;
    switch (_type) {
    case CDInt16: case CDInt32: case CDInt64: case CDDouble: case CDFloat: case CDBool: return @"NSNumber";
    case CDDecimal: return @"NSDecimalNumber"; case CDString: return @"NSString"; case CDDate: return @"NSDate"; case CDBinary: return @"NSData";
    case CDUUID: return @"NSUUID"; case CDURI: return @"NSURL"; case CDObjectID: return @"NSManagedObjectID";
    }
    return nil;
}
- (void) setAttributeValueClassName: (NSString *) s { SWAPC(_valueClass, s); }
- (id) defaultValue { return _default; }
- (void) setDefaultValue: (id) v { SWAP(_default, v); }
- (NSString *) valueTransformerName { return _transformer; }
- (void) setValueTransformerName: (NSString *) s { SWAPC(_transformer, s); }
- (BOOL) allowsExternalBinaryDataStorage { return _external; }
- (void) setAllowsExternalBinaryDataStorage: (BOOL) b { _external = b; }
- (BOOL) allowsCloudEncryption { return _cloudEnc; }
- (void) setAllowsCloudEncryption: (BOOL) b { _cloudEnc = b; }
- (BOOL) preservesValueInHistoryOnDeletion { return _history; }
- (void) setPreservesValueInHistoryOnDeletion: (BOOL) b { _history = b; }
- (NSString *) cdSig { return [[super cdSig] stringByAppendingFormat: @"|a%lu|%@|%d", (unsigned long) _type, _transformer, _external]; }
@end

@implementation NSRelationshipDescription
- (id) initWithCoder: (NSCoder *) c {
    if (!(self = [super initWithCoder: c])) return nil;
    _dest = [c decodeObjectForKey: @"NSDestinationEntity"];
    _inv = [c decodeObjectForKey: @"NSInverseRelationship"];
    _destName = [([c decodeObjectForKey: @"_NSDestinationEntityName"] ?: [c decodeObjectForKey: @"NSDestinationEntityName"]) copy];
    _invName = [([c decodeObjectForKey: @"_NSInverseRelationshipName"] ?: [c decodeObjectForKey: @"NSInverseRelationshipName"]) copy];
    _rule = [c decodeIntegerForKey: @"NSDeleteRule"]; _min = [c decodeIntegerForKey: @"NSMinCount"]; _max = [c decodeIntegerForKey: @"NSMaxCount"];
    _ordered = [c decodeBoolForKey: @"NSOrdered"] || [c decodeBoolForKey: @"NSIsOrdered"];
    return self;
}
- (void) encodeWithCoder: (NSCoder *) c {
    [super encodeWithCoder: c];
    [c encodeConditionalObject: _dest forKey: @"NSDestinationEntity"]; [c encodeConditionalObject: _inv forKey: @"NSInverseRelationship"];
    [c encodeObject: _dest ? [_dest name] : _destName forKey: @"_NSDestinationEntityName"]; [c encodeObject: _inv ? [_inv name] : _invName forKey: @"_NSInverseRelationshipName"];
    [c encodeInteger: _rule forKey: @"NSDeleteRule"]; [c encodeInteger: _min forKey: @"NSMinCount"]; [c encodeInteger: _max forKey: @"NSMaxCount"];
    [c encodeBool: _ordered forKey: @"NSOrdered"];
}
- (id) copyWithZone: (NSZone *) z {
    NSRelationshipDescription *r = [super copyWithZone: z];
    r->_destName = [(_dest ? [_dest name] : _destName) copy]; r->_invName = [(_inv ? [_inv name] : _invName) copy];
    r->_rule = _rule; r->_min = _min; r->_max = _max; r->_ordered = _ordered;
    return r;
}
- (id) init { if ((self = [super init])) _rule = CDNullify; return self; }
- (void) dealloc { [_destName release]; [_invName release]; [super dealloc]; }
- (NSEntityDescription *) destinationEntity { return _dest; }
- (void) setDestinationEntity: (NSEntityDescription *) e { _dest = e; SWAPC(_destName, [e name]); }
- (NSRelationshipDescription *) inverseRelationship { return _inv; }
- (void) setInverseRelationship: (NSRelationshipDescription *) r { _inv = r; SWAPC(_invName, [r name]); }
- (NSUInteger) deleteRule { return _rule; }
- (void) setDeleteRule: (NSUInteger) r { _rule = r; }
- (NSUInteger) minCount { return _min; }
- (void) setMinCount: (NSUInteger) n { _min = n; }
- (NSUInteger) maxCount { return _max; }
- (void) setMaxCount: (NSUInteger) n { _max = n; }
- (BOOL) isToMany { return _max != 1; }
- (BOOL) isOrdered { return _ordered; }
- (void) setOrdered: (BOOL) b { _ordered = b; }
- (NSString *) cdSig { return [[super cdSig] stringByAppendingFormat: @"|r%@|%@|%d%d", _dest ? [_dest name] : _destName, _inv ? [_inv name] : _invName, [self isToMany], _ordered]; }
@end

@implementation NSFetchedPropertyDescription
- (id) initWithCoder: (NSCoder *) c { if ((self = [super initWithCoder: c])) _req = [[c decodeObjectForKey: @"NSFetchRequest"] retain]; return self; }
- (void) encodeWithCoder: (NSCoder *) c { [super encodeWithCoder: c]; [c encodeObject: _req forKey: @"NSFetchRequest"]; }
- (id) copyWithZone: (NSZone *) z { NSFetchedPropertyDescription *f = [super copyWithZone: z]; f->_req = [_req copy]; return f; }
- (void) dealloc { [_req release]; [super dealloc]; }
- (NSFetchRequest *) fetchRequest { return _req; }
- (void) setFetchRequest: (NSFetchRequest *) r { SWAP(_req, r); }
- (BOOL) isReadOnly { return YES; }
@end

@implementation NSExpressionDescription
- (id) copyWithZone: (NSZone *) z { NSExpressionDescription *f = [super copyWithZone: z]; f->_expr = [_expr retain]; f->_rtype = _rtype; return f; }
- (void) dealloc { [_expr release]; [super dealloc]; }
- (NSExpression *) expression { return _expr; }
- (void) setExpression: (NSExpression *) x { SWAP(_expr, x); }
- (NSUInteger) expressionResultType { return _rtype; }
- (void) setExpressionResultType: (NSUInteger) t { _rtype = t; }
- (NSUInteger) resultType { return _rtype; }
- (void) setResultType: (NSUInteger) t { _rtype = t; }
@end

@interface NSDerivedAttributeDescription : NSAttributeDescription { NSExpression *_der; } @end
@implementation NSDerivedAttributeDescription
- (id) initWithCoder: (NSCoder *) c { if ((self = [super initWithCoder: c])) _der = [[c decodeObjectForKey: @"NSDerivationExpression"] retain]; return self; }
- (void) dealloc { [_der release]; [super dealloc]; }
- (NSExpression *) derivationExpression { return _der; }
- (void) setDerivationExpression: (NSExpression *) x { SWAP(_der, x); }
@end

@implementation NSFetchIndexElementDescription
+ (BOOL) supportsSecureCoding { return YES; }
- (id) initWithProperty: (NSPropertyDescription *) p collationType: (NSUInteger) t { if ((self = [super init])) { _prop = [p retain]; _pname = [[p name] copy]; _ctype = t; _asc = YES; } return self; }
- (id) initWithCoder: (NSCoder *) c {
    if ((self = [super init])) { _pname = [[c decodeObjectForKey: @"NSPropertyName"] copy]; _ctype = [c decodeIntegerForKey: @"NSFetchIndexElementType"]; _asc = [c decodeBoolForKey: @"NSAscending"]; _idx = [c decodeObjectForKey: @"NSFetchIndexDescription"]; }
    return self;
}
- (void) encodeWithCoder: (NSCoder *) c { [c encodeObject: _pname forKey: @"NSPropertyName"]; [c encodeInteger: _ctype forKey: @"NSFetchIndexElementType"]; [c encodeBool: _asc forKey: @"NSAscending"]; [c encodeConditionalObject: _idx forKey: @"NSFetchIndexDescription"]; }
- (id) copyWithZone: (NSZone *) z { return [self retain]; }
- (void) dealloc { [_pname release]; [_prop release]; [super dealloc]; }
- (NSPropertyDescription *) property { return _prop; }
- (NSString *) propertyName { return _pname; }
- (NSUInteger) collationType { return _ctype; }
- (void) setCollationType: (NSUInteger) t { _ctype = t; }
- (BOOL) isAscending { return _asc; }
- (void) setAscending: (BOOL) b { _asc = b; }
- (NSFetchIndexDescription *) indexDescription { return _idx; }
@end
@implementation NSFetchIndexDescription
+ (BOOL) supportsSecureCoding { return YES; }
- (id) initWithName: (NSString *) n elements: (NSArray *) e { if ((self = [super init])) { _name = [n copy]; _el = [e copy]; } return self; }
- (id) initWithCoder: (NSCoder *) c {
    if ((self = [super init])) { _name = [[c decodeObjectForKey: @"NSIndexName"] copy]; _el = [[c decodeObjectForKey: @"NSIndexElements"] retain]; _pred = [[c decodeObjectForKey: @"NSPartialIndexPredicate"] retain]; _ent = [c decodeObjectForKey: @"NSEntity"]; }
    return self;
}
- (void) encodeWithCoder: (NSCoder *) c { [c encodeObject: _name forKey: @"NSIndexName"]; [c encodeObject: _el forKey: @"NSIndexElements"]; [c encodeObject: _pred forKey: @"NSPartialIndexPredicate"]; [c encodeConditionalObject: _ent forKey: @"NSEntity"]; }
- (id) copyWithZone: (NSZone *) z { return [self retain]; }
- (void) dealloc { [_name release]; [_el release]; [_pred release]; [super dealloc]; }
- (NSString *) name { return _name; }
- (void) setName: (NSString *) n { SWAPC(_name, n); }
- (NSArray *) elements { return _el; }
- (void) setElements: (NSArray *) e { SWAPC(_el, e); }
- (NSEntityDescription *) entity { return _ent; }
- (NSPredicate *) partialIndexPredicate { return _pred; }
- (void) setPartialIndexPredicate: (NSPredicate *) p { SWAP(_pred, p); }
@end

@implementation NSEntityDescription
+ (BOOL) supportsSecureCoding { return YES; }
+ (NSEntityDescription *) entityForName: (NSString *) n inManagedObjectContext: (NSManagedObjectContext *) c {
    NSManagedObjectContext *x = c;
    while (x && x->_parent) x = x->_parent;
    if (!x) { [NSException raise: NSInvalidArgumentException format: @"+entityForName: nil is not a legal NSManagedObjectContext parameter searching for entity name '%@'", n]; }
    return [[[[x persistentStoreCoordinator] managedObjectModel] entitiesByName] objectForKey: n];
}
+ (NSManagedObject *) insertNewObjectForEntityForName: (NSString *) n inManagedObjectContext: (NSManagedObjectContext *) c {
    NSEntityDescription *e = [self entityForName: n inManagedObjectContext: c];
    if (!e) [NSException raise: NSInternalInconsistencyException format: @"+entityForName: could not locate an entity named '%@' in this model.", n];
    CDFreeze(e);
    return [[[e->_cls alloc] initWithEntity: e insertIntoManagedObjectContext: c] autorelease];
}
- (id) init { if ((self = [super init])) { _own = [NSMutableDictionary new]; _subs = [NSMutableDictionary new]; } return self; }
- (id) initWithCoder: (NSCoder *) c {
    KEYED(c);
    if (!(self = [super init])) return nil;
    _name = [[c decodeObjectForKey: @"NSEntityName"] copy];
    _class = [[c decodeObjectForKey: @"NSClassNameForEntity"] copy];
    _model = [c decodeObjectForKey: @"NSManagedObjectModel"];
    _super = [c decodeObjectForKey: @"NSSuperentity"];
    _own = [[NSMutableDictionary alloc] initWithDictionary: [c decodeObjectForKey: @"NSProperties"] ?: [NSDictionary dictionary]];
    _subs = [[NSMutableDictionary alloc] initWithDictionary: [c decodeObjectForKey: @"NSSubentities"] ?: [NSDictionary dictionary]];
    _userInfo = [[c decodeObjectForKey: @"NSUserInfo"] retain];
    _unique = [[c decodeObjectForKey: @"NSUniqueTuples"] retain];
    id ix = [c decodeObjectForKey: @"NSFetchIndexDescriptions"] ?: [c decodeObjectForKey: @"NSIndexes"] ?: [c decodeObjectForKey: @"NSEntityIndexes"];
    if ([ix isKindOfClass: [NSDictionary class]]) ix = [ix allValues];
    _indexes = [ix retain];
    _compound = [[c decodeObjectForKey: @"NSCompoundIndexes"] retain];
    _renaming = [[c decodeObjectForKey: @"NSRenamingIdentifier"] copy];
    _hashModifier = [[c decodeObjectForKey: @"NSVersionHashModifier"] copy];
    _abstract = [c decodeBoolForKey: @"NSIsAbstract"];
    return self;
}
- (void) encodeWithCoder: (NSCoder *) c {
    KEYED(c);
    [c encodeObject: _name forKey: @"NSEntityName"]; [c encodeObject: _class forKey: @"NSClassNameForEntity"];
    [c encodeConditionalObject: _model forKey: @"NSManagedObjectModel"]; [c encodeConditionalObject: _super forKey: @"NSSuperentity"];
    [c encodeObject: _own forKey: @"NSProperties"]; [c encodeObject: _subs forKey: @"NSSubentities"]; [c encodeObject: _userInfo forKey: @"NSUserInfo"];
    [c encodeObject: _unique forKey: @"NSUniqueTuples"]; [c encodeObject: _indexes forKey: @"NSFetchIndexDescriptions"];
    [c encodeObject: _renaming forKey: @"NSRenamingIdentifier"]; [c encodeObject: _hashModifier forKey: @"NSVersionHashModifier"]; [c encodeBool: _abstract forKey: @"NSIsAbstract"];
}
- (id) copyWithZone: (NSZone *) z { // ohne Verwandtschaft; das Modell verdrahtet Kopien über die Namen neu
    NSEntityDescription *e = [[NSEntityDescription alloc] init];
    e->_name = [_name copy]; e->_class = [_class copy]; e->_renaming = [_renaming copy]; e->_hashModifier = [_hashModifier copy];
    e->_unique = [_unique copy]; e->_indexes = [_indexes copy]; e->_userInfo = [_userInfo copy]; e->_abstract = _abstract;
    for (NSString *k in _own) { NSPropertyDescription *p = [[_own objectForKey: k] copy]; p->_ent = e; [e->_own setObject: p forKey: k]; [p release]; }
    return e;
}
- (void) cdThaw { for (int i = 0; i < _n; i++) { [_p[i].name release]; [_p[i].inv release]; } free(_p); _p = NULL; _n = 0; if (_idx) CFRelease(_idx); _idx = NULL; [_all release]; [_attrs release]; [_rels release]; _all = _attrs = _rels = nil; }
- (void) dealloc { [self cdThaw]; [_name release]; [_class release]; [_renaming release]; [_hashModifier release]; [_own release]; [_subs release]; [_unique release]; [_indexes release]; [_compound release]; [_userInfo release]; [super dealloc]; }
- (NSString *) name { return _name; }
- (void) setName: (NSString *) n { SWAPC(_name, n); }
- (NSString *) managedObjectClassName { return _class ?: @"NSManagedObject"; }
- (void) setManagedObjectClassName: (NSString *) n { SWAPC(_class, n); _cls = Nil; }
- (NSManagedObjectModel *) managedObjectModel { return _model; }
- (NSEntityDescription *) superentity { return _super; }
- (NSArray *) subentities { return [_subs allValues]; }
- (NSDictionary *) subentitiesByName { return _subs; }
- (void) setSubentities: (NSArray *) a { [_subs removeAllObjects]; for (NSEntityDescription *e in a) { e->_super = self; [_subs setObject: e forKey: [e name]]; [e cdThaw]; } }
- (BOOL) isAbstract { return _abstract; }
- (void) setAbstract: (BOOL) b { _abstract = b; }
- (NSArray *) properties { CDFreeze(self); return [_all allValues]; }
- (void) setProperties: (NSArray *) a { [self cdThaw]; [_own removeAllObjects]; for (NSPropertyDescription *p in a) { p->_ent = self; [_own setObject: p forKey: [p name]]; } }
- (NSDictionary *) propertiesByName { CDFreeze(self); return _all; }
- (NSDictionary *) attributesByName { CDFreeze(self); return _attrs; }
- (NSDictionary *) relationshipsByName { CDFreeze(self); return _rels; }
- (NSArray *) attributeKeys { CDFreeze(self); return [_attrs allKeys]; }
- (NSArray *) toOneRelationshipKeys { NSMutableArray *a = [NSMutableArray array]; CDFreeze(self); for (NSString *k in _rels) if (![[_rels objectForKey: k] isToMany]) [a addObject: k]; return a; }
- (NSArray *) toManyRelationshipKeys { NSMutableArray *a = [NSMutableArray array]; CDFreeze(self); for (NSString *k in _rels) if ([[_rels objectForKey: k] isToMany]) [a addObject: k]; return a; }
- (NSArray *) relationshipsWithDestinationEntity: (NSEntityDescription *) d { NSMutableArray *a = [NSMutableArray array]; CDFreeze(self); for (NSRelationshipDescription *r in [_rels allValues]) if ([r destinationEntity] == d) [a addObject: r]; return a; }
- (BOOL) isKindOfEntity: (NSEntityDescription *) o { for (NSEntityDescription *e = self; e; e = e->_super) if (e == o || [e->_name isEqualToString: o->_name]) return YES; return NO; }
- (NSArray *) uniquenessConstraints { return _unique ?: [NSArray array]; }
- (void) setUniquenessConstraints: (NSArray *) a { SWAPC(_unique, a); }
- (NSArray *) indexes { return _indexes ?: [NSArray array]; }
- (void) setIndexes: (NSArray *) a { SWAPC(_indexes, a); }
- (NSArray *) compoundIndexes { return _compound ?: [NSArray array]; }
- (void) setCompoundIndexes: (NSArray *) a { SWAPC(_compound, a); }
- (NSDictionary *) userInfo { return _userInfo ?: [NSDictionary dictionary]; }
- (void) setUserInfo: (NSDictionary *) d { SWAPC(_userInfo, d); }
- (NSString *) versionHashModifier { return _hashModifier; }
- (void) setVersionHashModifier: (NSString *) s { SWAPC(_hashModifier, s); }
- (NSString *) renamingIdentifier { return _renaming ?: _name; }
- (void) setRenamingIdentifier: (NSString *) s { SWAPC(_renaming, s); }
- (NSString *) coreSpotlightDisplayNameExpression { return nil; }
- (NSData *) versionHash {
    CDFreeze(self);
    NSMutableString *s = [NSMutableString stringWithFormat: @"%@|%@|%d|%@", _name, _hashModifier, _abstract, [_super name]];
    for (NSString *k in [[_all allKeys] sortedArrayUsingSelector: @selector(compare:)]) [s appendFormat: @"\n%@", [[_all objectForKey: k] performSelector: @selector(cdSig)]];
    unsigned char h[CC_SHA256_DIGEST_LENGTH]; const char *u = [s UTF8String];
    CC_SHA256(u, (CC_LONG) strlen(u), h);
    return [NSData dataWithBytes: h length: sizeof h];
}
- (NSUInteger) countByEnumeratingWithState: (NSFastEnumerationState *) st objects: (id *) b count: (NSUInteger) n { CDFreeze(self); return [_all countByEnumeratingWithState: st objects: b count: n]; }
- (NSString *) description { return [NSString stringWithFormat: @"(<%@: %p>) name %@, managedObjectClassName %@, properties %@", [self class], self, _name, [self managedObjectClassName], [[self propertiesByName] allKeys]]; }
@end

void CDFreeze(NSEntityDescription *e) {
    if (e->_p) return;
    @synchronized ([NSEntityDescription class]) {
        if (e->_p) return;
        NSMutableDictionary *all = [NSMutableDictionary dictionary], *at = [NSMutableDictionary dictionary], *re = [NSMutableDictionary dictionary];
        if (e->_super) { CDFreeze(e->_super); [all addEntriesFromDictionary: e->_super->_all]; }
        [all addEntriesFromDictionary: e->_own];
        NSArray *ks = [[all allKeys] sortedArrayUsingSelector: @selector(compare:)];
        CDProp *p = calloc([ks count] + 1, sizeof *p); int n = 0;
        e->_idx = CFDictionaryCreateMutable(NULL, 0, &kCFCopyStringDictionaryKeyCallBacks, NULL);
        for (NSString *k in ks) {
            NSPropertyDescription *d = [all objectForKey: k]; CDProp *q = &p[n++];
            q->d = d; q->name = [k copy]; q->transient = d->_transient;
            if ([d isKindOfClass: [NSAttributeDescription class]]) { q->kind = CDAttr; q->type = (int) ((NSAttributeDescription *) d)->_type; if (q->type == 0) q->transient = YES; [at setObject: d forKey: k]; }
            else if ([d isKindOfClass: [NSRelationshipDescription class]]) {
                NSRelationshipDescription *r = (id) d; q->kind = [r isToMany] ? CDToMany : CDToOne; q->ordered = r->_ordered; q->inv = [(r->_inv ? [r->_inv name] : r->_invName) copy]; [re setObject: d forKey: k];
            } else { q->kind = CDFetched; q->transient = YES; }
            CFDictionarySetValue(e->_idx, k, (void *) (long) n);
        }
        e->_all = [all copy]; e->_attrs = [at copy]; e->_rels = [re copy];
        Class c = NSClassFromString([e managedObjectClassName]);
        if (!c || ![c isSubclassOfClass: [NSManagedObject class]]) c = [NSManagedObject class];
        e->_cls = c; e->_n = n;
        __sync_synchronize();
        e->_p = p;
    }
}
int CDIndex(NSEntityDescription *e, NSString *name) { if (!e->_p) CDFreeze(e); return name ? (int) (long) CFDictionaryGetValue(e->_idx, name) - 1 : -1; }
NSEntityDescription *CDRoot(NSEntityDescription *e) { while (e->_super) e = e->_super; return e; }
NSArray *CDWithSubs(NSEntityDescription *e) { NSMutableArray *a = [NSMutableArray arrayWithObject: e]; for (NSEntityDescription *s in [e->_subs allValues]) [a addObjectsFromArray: CDWithSubs(s)]; return a; }

static NSMutableArray *models;
void CDRegisterModel(NSManagedObjectModel *m) { @synchronized ([NSManagedObjectModel class]) { if (!models) models = [NSMutableArray new]; if (m && [models indexOfObjectIdenticalTo: m] == NSNotFound) [models addObject: m]; } }
NSEntityDescription *CDEntityForClass(Class c) {
    @synchronized ([NSManagedObjectModel class]) {
        for (Class k = c; k && k != [NSManagedObject class]; k = class_getSuperclass(k)) {
            NSString *n = NSStringFromClass(k);
            for (NSManagedObjectModel *m in [models reverseObjectEnumerator]) for (NSEntityDescription *e in [m->_ents allValues]) if ([[e managedObjectClassName] isEqualToString: n]) return e;
        }
    }
    return nil;
}

@implementation NSManagedObjectModel
+ (BOOL) supportsSecureCoding { return YES; }
- (void) cdWire { // Verwandtschaft über die Namen herstellen (Kopien, von Hand gebaute und ältere Modelle)
    for (NSEntityDescription *e in [_ents allValues]) {
        e->_model = self;
        for (NSString *k in [e->_subs allKeys]) { NSEntityDescription *s = [_ents objectForKey: k]; if (s) { s->_super = e; [e->_subs setObject: s forKey: k]; } }
    }
    for (NSEntityDescription *e in [_ents allValues]) for (NSPropertyDescription *p in [e->_own allValues]) {
        if (!p->_ent) p->_ent = e;
        if (![p isKindOfClass: [NSRelationshipDescription class]]) continue;
        NSRelationshipDescription *r = (id) p; NSEntityDescription *d = [_ents objectForKey: r->_dest ? [r->_dest name] : r->_destName];
        if (d) r->_dest = d;
        NSString *in = r->_inv ? [r->_inv name] : r->_invName;
        for (NSEntityDescription *x = r->_dest; x && in; x = x->_super) { NSRelationshipDescription *i = [x->_own objectForKey: in]; if (i) { r->_inv = i; break; } }
    }
}
- (id) init { if ((self = [super init])) { _ents = [NSMutableDictionary new]; _configs = [NSMutableDictionary new]; _templates = [NSMutableDictionary new]; } return self; }
- (id) initWithCoder: (NSCoder *) c {
    KEYED(c);
    if (!(self = [self init])) return nil;
    [_ents addEntriesFromDictionary: [c decodeObjectForKey: @"NSEntities"] ?: [NSDictionary dictionary]];
    id t = [c decodeObjectForKey: @"NSFetchRequestTemplates"]; if ([t isKindOfClass: [NSDictionary class]]) [_templates addEntriesFromDictionary: t];
    id g = [c decodeObjectForKey: @"NSConfigurations"]; if ([g isKindOfClass: [NSDictionary class]]) [_configs addEntriesFromDictionary: g];
    _versions = [[c decodeObjectForKey: @"NSVersionIdentifiers"] retain];
    [self cdWire];
    return self;
}
- (void) encodeWithCoder: (NSCoder *) c { [c encodeObject: _ents forKey: @"NSEntities"]; [c encodeObject: _templates forKey: @"NSFetchRequestTemplates"]; [c encodeObject: _configs forKey: @"NSConfigurations"]; [c encodeObject: _versions forKey: @"NSVersionIdentifiers"]; }
- (id) initWithContentsOfURL: (NSURL *) u {
    NSString *p = [u path]; BOOL dir = NO; NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath: p isDirectory: &dir]) { [self release]; return nil; }
    if (dir) {
        NSDictionary *vi = [NSDictionary dictionaryWithContentsOfFile: [p stringByAppendingPathComponent: @"VersionInfo.plist"]];
        NSString *cur = [vi objectForKey: @"NSManagedObjectModel_CurrentVersionName"];
        if (!cur) for (NSString *f in [fm contentsOfDirectoryAtPath: p error: NULL]) if ([[f pathExtension] isEqualToString: @"mom"]) { cur = [f stringByDeletingPathExtension]; break; }
        p = [p stringByAppendingPathComponent: [cur stringByAppendingPathExtension: @"mom"]];
    }
    NSData *d = [NSData dataWithContentsOfFile: p]; NSManagedObjectModel *m = nil;
    @try { if (d) { NSKeyedUnarchiver *k = [[[NSKeyedUnarchiver alloc] initForReadingWithData: d] autorelease]; if ([k respondsToSelector: @selector(setRequiresSecureCoding:)]) [(id) k setRequiresSecureCoding: NO]; Class cs[] = { [NSManagedObjectModel class], [NSAttributeDescription class], [NSDerivedAttributeDescription class], [NSEntityDescription class], [NSExpressionDescription class], [NSFetchIndexDescription class], [NSFetchIndexElementDescription class], [NSFetchedPropertyDescription class], [NSPropertyDescription class], [NSRelationshipDescription class], [NSFetchRequest class] }; for (int i = 0; i < sizeof cs / sizeof *cs; i++) [k setClass: cs[i] forClassName: NSStringFromClass(cs[i])]; m = [[k decodeObjectForKey: @"root"] retain]; [k finishDecoding]; } }
    @catch (NSException *x) { NSLog(@"CoreData: Modell %@ nicht lesbar: %@", p, x); }
    [self release];
    if (![m isKindOfClass: [NSManagedObjectModel class]]) { [m release]; return nil; }
    return m;
}
- (id) copyWithZone: (NSZone *) z {
    NSManagedObjectModel *m = [[NSManagedObjectModel alloc] init];
    for (NSString *k in _ents) { NSEntityDescription *e = [[_ents objectForKey: k] copy]; [m->_ents setObject: e forKey: k]; [e release]; }
    for (NSString *k in _ents) for (NSString *s in ((NSEntityDescription *) [_ents objectForKey: k])->_subs) [((NSEntityDescription *) [m->_ents objectForKey: k])->_subs setObject: [m->_ents objectForKey: s] forKey: s];
    for (NSString *k in _configs) { NSMutableArray *a = [NSMutableArray array]; for (id e in [_configs objectForKey: k]) [a addObject: [m->_ents objectForKey: [e isKindOfClass: [NSString class]] ? e : [e name]]]; [m->_configs setObject: a forKey: k]; }
    [m->_templates addEntriesFromDictionary: _templates]; m->_versions = [_versions copy];
    [m cdWire];
    return m;
}
- (void) dealloc { for (NSEntityDescription *e in [_ents allValues]) e->_model = nil; [_ents release]; [_configs release]; [_templates release]; [_versions release]; [_loc release]; [super dealloc]; }
+ (NSManagedObjectModel *) modelByMergingModels: (NSArray *) a {
    if ([a count] == 0) return nil;
    NSManagedObjectModel *m = [[NSManagedObjectModel new] autorelease]; NSMutableSet *v = [NSMutableSet set];
    for (NSManagedObjectModel *x in a) { NSManagedObjectModel *c = [[x copy] autorelease]; [m->_ents addEntriesFromDictionary: c->_ents]; [m->_templates addEntriesFromDictionary: c->_templates]; [m->_configs addEntriesFromDictionary: c->_configs]; if (x->_versions) [v unionSet: x->_versions]; }
    [m setVersionIdentifiers: v]; [m cdWire];
    return m;
}
+ (NSManagedObjectModel *) modelByMergingModels: (NSArray *) a forStoreMetadata: (NSDictionary *) md {
    for (NSManagedObjectModel *m in a) if ([m isConfiguration: nil compatibleWithStoreMetadata: md]) return m;
    return nil;
}
+ (NSArray *) cdModelsIn: (NSArray *) b {
    NSMutableArray *a = [NSMutableArray array];
    for (NSBundle *x in b ?: [NSArray arrayWithObject: [NSBundle mainBundle]]) for (NSString *t in [NSArray arrayWithObjects: @"momd", @"mom", nil]) for (NSString *p in [x pathsForResourcesOfType: t inDirectory: nil]) {
        NSManagedObjectModel *m = [[self alloc] initWithContentsOfURL: [NSURL fileURLWithPath: p]]; if (m) [a addObject: m]; [m release];
    }
    return a;
}
+ (NSManagedObjectModel *) mergedModelFromBundles: (NSArray *) b { NSArray *a = [self cdModelsIn: b]; return [a count] == 1 ? [a objectAtIndex: 0] : [self modelByMergingModels: a]; }
+ (NSManagedObjectModel *) mergedModelFromBundles: (NSArray *) b forStoreMetadata: (NSDictionary *) md { return [self modelByMergingModels: [self cdModelsIn: b] forStoreMetadata: md]; }
- (NSArray *) entities { return [_ents allValues]; }
- (void) setEntities: (NSArray *) a {
    [_ents removeAllObjects];
    for (NSEntityDescription *e in a) { [_ents setObject: e forKey: [e name]]; [e performSelector: @selector(cdThaw)]; }
    [self cdWire];
}
- (NSDictionary *) entitiesByName { return _ents; }
- (NSArray *) configurations { return [_configs allKeys]; }
- (NSArray *) entitiesForConfiguration: (NSString *) c {
    if (!c || [c isEqualToString: @"PF_DEFAULT_CONFIGURATION_NAME"] || ![_configs objectForKey: c]) return c && [_configs count] && ![c hasPrefix: @"PF_"] ? nil : [_ents allValues];
    NSMutableArray *a = [NSMutableArray array];
    for (id e in [_configs objectForKey: c]) { id x = [e isKindOfClass: [NSString class]] ? [_ents objectForKey: e] : e; if (x) [a addObject: x]; }
    return a;
}
- (void) setEntities: (NSArray *) a forConfiguration: (NSString *) c { [_configs setObject: a forKey: c]; }
- (NSDictionary *) fetchRequestTemplatesByName { return _templates; }
- (void) setFetchRequestTemplate: (NSFetchRequest *) r forName: (NSString *) n { if (r) [_templates setObject: r forKey: n]; else [_templates removeObjectForKey: n]; }
- (NSFetchRequest *) fetchRequestTemplateForName: (NSString *) n { return [_templates objectForKey: n]; }
- (NSFetchRequest *) fetchRequestFromTemplateWithName: (NSString *) n substitutionVariables: (NSDictionary *) v {
    NSFetchRequest *r = [[[_templates objectForKey: n] copy] autorelease]; if (r) [r setPredicate: [r->_pred predicateWithSubstitutionVariables: v]]; return r;
}
- (NSDictionary *) localizationDictionary { return _loc; }
- (void) setLocalizationDictionary: (NSDictionary *) d { SWAPC(_loc, d); }
- (NSSet *) versionIdentifiers { return _versions ?: [NSSet set]; }
- (void) setVersionIdentifiers: (NSSet *) s { SWAPC(_versions, s); }
- (NSString *) versionChecksum { return [[[self entityVersionHashesByName] description] lowercaseString]; }
- (BOOL) isEditable { return YES; }
- (NSDictionary *) entityVersionHashesByName { NSMutableDictionary *d = [NSMutableDictionary dictionary]; for (NSString *k in _ents) [d setObject: [[_ents objectForKey: k] versionHash] forKey: k]; return d; }
// Apples Prüfsummen rechnen wir nicht nach: In Dateien vom Mac zählen die Namen der Entitäten, in eigenen (Schlüssel ClokeOSHashes) die Summen
- (BOOL) isConfiguration: (NSString *) c compatibleWithStoreMetadata: (NSDictionary *) m {
    NSDictionary *h = [m objectForKey: @"NSStoreModelVersionHashes"]; if (!h) return NO;
    NSArray *es = [self entitiesForConfiguration: c];
    if ([h count] != [es count]) return NO;
    BOOL own = [m objectForKey: @"ClokeOSHashes"] != nil;
    for (NSEntityDescription *e in es) { NSData *x = [h objectForKey: [e name]]; if (!x || (own && ![x isEqual: [e versionHash]])) return NO; }
    return YES;
}
- (NSUInteger) countByEnumeratingWithState: (NSFastEnumerationState *) st objects: (id *) b count: (NSUInteger) n { return [_ents countByEnumeratingWithState: st objects: b count: n]; }
- (NSString *) description { return [NSString stringWithFormat: @"(<%@: %p>) entities %@", [self class], self, [_ents allKeys]]; }
@end

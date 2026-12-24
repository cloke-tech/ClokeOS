/* Neuere Archiv-Methoden, die Darlings Foundation fehlen:
 *   NSKeyedUnarchiver: unarchivedObjectOfClass(es):fromData:error:, unarchivedArrayOf…, unarchivedDictionary…, unarchiveTopLevelObjectWithData:error:
 *   NSCoder: decodeTopLevelObject…, decodeArrayOfObjectsOfClass(es):forKey:, decodeDictionaryWithKeysOfClass(es):…, decodingFailurePolicy,
 *     error, failWithError:
 * Fehler beim Laden kommen wie bei Apple als NSError zurück, nicht als Ausnahme. Kategorien in Foundation, ohne ARC. */
#import <Foundation/Foundation.h>
#import <objc/runtime.h>

@interface NSKeyedUnarchiver (ClokeSecure)
- (void) setRequiresSecureCoding: (BOOL) on;
@end
static char kError, kPolicy;

static NSError *archive_error(NSString *why) {
    return [NSError errorWithDomain: NSCocoaErrorDomain code: 4864 userInfo:   /* NSCoderReadCorruptError */
        [NSDictionary dictionaryWithObject: why ?: @"" forKey: @"NSDebugDescription"]];
}
/* führt b aus; eine Ausnahme wird zum Fehler */
static id guarded(NSCoder *c, NSError **out, id (^b)(void)) {
    id r = nil; NSError *e = nil;
    @try { r = b(); }
    @catch (NSException *x) { e = archive_error([x reason]); r = nil; }
    if (!r && !e) e = objc_getAssociatedObject(c, &kError);
    if (!r && out) *out = e ?: archive_error(@"kein Objekt");
    return r;
}
static NSSet *with(NSSet *classes, Class c) { return [(classes ?: [NSSet set]) setByAddingObject: c]; }

@implementation NSCoder (ClokeArchive)
- (NSInteger) decodingFailurePolicy { return [objc_getAssociatedObject(self, &kPolicy) integerValue]; }
- (void) setDecodingFailurePolicy: (NSInteger) p { objc_setAssociatedObject(self, &kPolicy, [NSNumber numberWithInteger: p], OBJC_ASSOCIATION_RETAIN); }
- (NSError *) error { return objc_getAssociatedObject(self, &kError); }
- (void) failWithError: (NSError *) e {
    if (!objc_getAssociatedObject(self, &kError)) objc_setAssociatedObject(self, &kError, e, OBJC_ASSOCIATION_RETAIN);
    if ([self decodingFailurePolicy] == 0) [NSException raise: NSInvalidUnarchiveOperationException format: @"%@", e];
}
- (id) decodeTopLevelObjectAndReturnError: (NSError **) e { return guarded(self, e, ^id { return [self decodeObject]; }); }
- (id) decodeTopLevelObjectForKey: (NSString *) k error: (NSError **) e { return guarded(self, e, ^id { return [self decodeObjectForKey: k]; }); }
- (id) decodeTopLevelObjectOfClass: (Class) c forKey: (NSString *) k error: (NSError **) e {
    return guarded(self, e, ^id { return [self decodeObjectOfClass: c forKey: k]; });
}
- (id) decodeTopLevelObjectOfClasses: (NSSet *) c forKey: (NSString *) k error: (NSError **) e {
    return guarded(self, e, ^id { return [self decodeObjectOfClasses: c forKey: k]; });
}
- (NSArray *) decodeArrayOfObjectsOfClasses: (NSSet *) classes forKey: (NSString *) k {
    id r = [self decodeObjectOfClasses: with(classes, [NSArray class]) forKey: k];
    return [r isKindOfClass: [NSArray class]] ? r : nil;
}
- (NSArray *) decodeArrayOfObjectsOfClass: (Class) c forKey: (NSString *) k { return [self decodeArrayOfObjectsOfClasses: [NSSet setWithObject: c] forKey: k]; }
- (NSDictionary *) decodeDictionaryWithKeysOfClasses: (NSSet *) ks objectsOfClasses: (NSSet *) os forKey: (NSString *) k {
    id r = [self decodeObjectOfClasses: with([ks setByAddingObjectsFromSet: os], [NSDictionary class]) forKey: k];
    return [r isKindOfClass: [NSDictionary class]] ? r : nil;
}
- (NSDictionary *) decodeDictionaryWithKeysOfClass: (Class) kc objectsOfClass: (Class) oc forKey: (NSString *) k {
    return [self decodeDictionaryWithKeysOfClasses: [NSSet setWithObject: kc] objectsOfClasses: [NSSet setWithObject: oc] forKey: k];
}
@end

@implementation NSKeyedUnarchiver (ClokeArchive)
+ (id) unarchivedObjectOfClasses: (NSSet *) classes fromData: (NSData *) data error: (NSError **) error {
    if (![data length]) { if (error) *error = archive_error(@"leere Daten"); return nil; }
    __block NSKeyedUnarchiver *u = nil;
    id r = guarded(nil, error, ^id {
        u = [[self alloc] initForReadingWithData: data];
        [u setRequiresSecureCoding: YES];
        id o = [[u decodeObjectOfClasses: classes forKey: NSKeyedArchiveRootObjectKey] retain];
        [u finishDecoding];
        return [o autorelease];
    });
    [u release];
    if (!r) return nil;
    for (Class c in classes) if ([r isKindOfClass: c]) return r;
    if (error) *error = archive_error([NSString stringWithFormat: @"%@ ist nicht erlaubt (%@)", [r class], classes]);
    return nil;
}
+ (id) unarchivedObjectOfClass: (Class) c fromData: (NSData *) data error: (NSError **) error {
    return [self unarchivedObjectOfClasses: [NSSet setWithObject: c] fromData: data error: error];
}
+ (NSArray *) unarchivedArrayOfObjectsOfClasses: (NSSet *) classes fromData: (NSData *) data error: (NSError **) error {
    id r = [self unarchivedObjectOfClasses: with(classes, [NSArray class]) fromData: data error: error];
    return [r isKindOfClass: [NSArray class]] ? r : nil;
}
+ (NSArray *) unarchivedArrayOfObjectsOfClass: (Class) c fromData: (NSData *) data error: (NSError **) error {
    return [self unarchivedArrayOfObjectsOfClasses: [NSSet setWithObject: c] fromData: data error: error];
}
+ (NSDictionary *) unarchivedDictionaryWithKeysOfClasses: (NSSet *) ks objectsOfClasses: (NSSet *) os fromData: (NSData *) data error: (NSError **) error {
    id r = [self unarchivedObjectOfClasses: with([ks setByAddingObjectsFromSet: os], [NSDictionary class]) fromData: data error: error];
    return [r isKindOfClass: [NSDictionary class]] ? r : nil;
}
+ (NSDictionary *) unarchivedDictionaryWithKeysOfClass: (Class) k objectsOfClass: (Class) o fromData: (NSData *) data error: (NSError **) error {
    return [self unarchivedDictionaryWithKeysOfClasses: [NSSet setWithObject: k] objectsOfClasses: [NSSet setWithObject: o] fromData: data error: error];
}
+ (id) unarchiveTopLevelObjectWithData: (NSData *) data error: (NSError **) error {
    return guarded(nil, error, ^id { return [self unarchiveObjectWithData: data]; });
}
@end

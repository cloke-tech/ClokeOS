// SQLite-Ablage im Dateiformat des Mac: eine Tabelle je Wurzelentität (ZNAME mit Z_PK, Z_ENT, Z_OPT und Z-Spalten), n:m in Z_<n>NAME,
// Zähler in Z_PRIMARYKEY, Metadaten als plist in Z_METADATA. Tabellen- und Spaltennamen werden aus der Datei gelesen, nicht ausgerechnet.
#import "CD.h"

@interface CDTable : NSObject { @public NSString *name, *cols; NSArray *names; NSMutableDictionary *pos; NSMutableDictionary *maps; } @end
@implementation CDTable - (void) dealloc { [name release]; [cols release]; [names release]; [pos release]; [maps release]; [super dealloc]; } @end
@interface CDJoin : NSObject { @public NSString *tab, *own, *dst, *ord; } @end // own: Spalte dieser Seite, dst: Spalte der Gegenseite
@implementation CDJoin - (void) dealloc { [tab release]; [own release]; [dst release]; [ord release]; [super dealloc]; } @end

static NSError *sqlError(sqlite3 *d, const char *what) {
    NSString *m = [NSString stringWithFormat: @"%s: %s", what, d ? sqlite3_errmsg(d) : "keine Verbindung"]; int c = d ? sqlite3_extended_errcode(d) : 0;
    NSLog(@"CoreData: error: %@ (%d)", m, c);
    return CDError(c == SQLITE_BUSY || c == SQLITE_LOCKED ? 134050 : CDErrOpen, m, [NSDictionary dictionaryWithObjectsAndKeys: [NSNumber numberWithInt: c], @"NSSQLiteErrorDomain", nil]);
}
static BOOL run(sqlite3 *d, NSString *s) { char *m = NULL; int r = sqlite3_exec(d, [s UTF8String], NULL, NULL, &m); if (r) NSLog(@"CoreData: error: %s bei %@", m, [s length] > 300 ? [s substringToIndex: 300] : s); sqlite3_free(m); return r == SQLITE_OK; }
static sqlite3_stmt *prep(sqlite3 *d, NSString *s) { sqlite3_stmt *t = NULL; const char *u = [s UTF8String]; if (sqlite3_prepare_v2(d, u, (int) strlen(u) + 1, &t, NULL)) { NSLog(@"CoreData: error: %s bei %@", sqlite3_errmsg(d), [s length] > 400 ? [s substringToIndex: 400] : s); return NULL; } return t; }
static NSArray *rows(sqlite3 *d, NSString *s) { // Textergebnisse für Schemaabfragen
    NSMutableArray *a = [NSMutableArray array]; sqlite3_stmt *t = prep(d, s); if (!t) return a;
    while (sqlite3_step(t) == SQLITE_ROW) { NSMutableArray *r = [NSMutableArray array]; for (int i = 0; i < sqlite3_column_count(t); i++) { const char *c = (const char *) sqlite3_column_text(t, i); [r addObject: c ? [NSString stringWithUTF8String: c] : (id) @""]; } [a addObject: r]; }
    sqlite3_finalize(t); return a;
}
static NSString *q(NSString *s) { return [NSString stringWithFormat: @"'%@'", [s stringByReplacingOccurrencesOfString: @"'" withString: @"''"]]; }

// --- Funktionen und Sortierungen in SQLite ------------------------------------------------------
static BOOL asciiOnly(const unsigned char *p, int n) { while (n--) if (*p++ & 0x80) return NO; return YES; }
static void cdstr(sqlite3_context *c, int n, sqlite3_value **v) { // CDSTR(links, rechts, Operator, Optionen)
    const unsigned char *a = sqlite3_value_text(v[0]), *b = sqlite3_value_text(v[1]); if (!a || !b) { sqlite3_result_int(c, 0); return; }
    int op = sqlite3_value_int(v[2]), opt = sqlite3_value_int(v[3]), la = sqlite3_value_bytes(v[0]), lb = sqlite3_value_bytes(v[1]);
    if ((op == NSContainsPredicateOperatorType || op == NSBeginsWithPredicateOperatorType || op == NSEndsWithPredicateOperatorType) && asciiOnly(a, la) && asciiOnly(b, lb)) {
        BOOL ci = (opt & NSCaseInsensitivePredicateOption) != 0; int r = 0; if (lb == 0) { sqlite3_result_int(c, 0); return; }
        #define SAME(p) (ci ? !strncasecmp((const char *) (p), (const char *) b, lb) : !memcmp(p, b, lb))
        if (lb <= la) { if (op == NSBeginsWithPredicateOperatorType) r = SAME(a); else if (op == NSEndsWithPredicateOperatorType) r = SAME(a + la - lb); else for (int i = 0; i + lb <= la && !r; i++) r = SAME(a + i); }
        sqlite3_result_int(c, r); return;
    }
    NSAutoreleasePool *p = [NSAutoreleasePool new];
    NSPredicate *t = [NSComparisonPredicate predicateWithLeftExpression: [NSExpression expressionForConstantValue: [NSString stringWithUTF8String: (const char *) a]] rightExpression: [NSExpression expressionForConstantValue: [NSString stringWithUTF8String: (const char *) b]] modifier: 0 type: op options: opt];
    BOOL r = NO; @try { r = [t evaluateWithObject: nil]; } @catch (NSException *x) {}
    [p release]; sqlite3_result_int(c, r);
}
static int coll(void *u, int la, const void *a, int lb, const void *b) {
    NSAutoreleasePool *p = [NSAutoreleasePool new];
    NSString *x = [[[NSString alloc] initWithBytes: a length: la encoding: NSUTF8StringEncoding] autorelease], *y = [[[NSString alloc] initWithBytes: b length: lb encoding: NSUTF8StringEncoding] autorelease];
    int r = 0; switch ((long) u) { case 1: r = (int) [x caseInsensitiveCompare: y]; break; case 2: r = (int) [x localizedCompare: y]; break; case 3: r = (int) [x localizedCaseInsensitiveCompare: y]; break; case 4: r = (int) [x localizedStandardCompare: y]; break; }
    [p release]; return r;
}
static void setup(sqlite3 *d) {
    sqlite3_busy_timeout(d, 20000);
    sqlite3_create_function(d, "CDSTR", 4, SQLITE_UTF8 | SQLITE_DETERMINISTIC, NULL, cdstr, NULL, NULL);
    const char *n[] = { "CDCI", "CDLOC", "CDLOCCI", "CDSTD" }; for (long i = 0; i < 4; i++) sqlite3_create_collation(d, n[i], SQLITE_UTF8, (void *) (i + 1), coll);
}

// --- Werte -------------------------------------------------------------------------------------
static NSValueTransformer *trans(CDProp *p) { NSString *n = ((NSAttributeDescription *) p->d)->_transformer; return n ? [NSValueTransformer valueTransformerForName: n] : nil; }
static NSData *toData(CDProp *p, id v) {
    if (p->type == CDBinary) return v;
    NSValueTransformer *t = trans(p);
    if (!t) return [NSKeyedArchiver archivedDataWithRootObject: v];
    return [[t class] transformedValueClass] == [NSData class] ? [t transformedValue: v] : [t reverseTransformedValue: v];
}
static id fromData(CDProp *p, NSData *d) {
    if (p->type == CDBinary) return d;
    NSValueTransformer *t = trans(p);
    @try { if (!t) return [NSKeyedUnarchiver unarchiveObjectWithData: d]; return [[t class] transformedValueClass] == [NSData class] ? [t reverseTransformedValue: d] : [t transformedValue: d]; } @catch (NSException *x) { return nil; }
}
static void bind(sqlite3_stmt *s, int i, CDProp *p, id v) {
    if (!v || v == [NSNull null]) { sqlite3_bind_null(s, i); return; }
    switch (p->type) {
    case CDInt16: case CDInt32: case CDInt64: sqlite3_bind_int64(s, i, [v longLongValue]); return;
    case CDBool: sqlite3_bind_int(s, i, [v boolValue]); return;
    case CDDouble: case CDFloat: case CDDecimal: sqlite3_bind_double(s, i, [v doubleValue]); return;
    case CDDate: sqlite3_bind_double(s, i, [v timeIntervalSinceReferenceDate]); return;
    case CDUUID: { unsigned char u[16]; [v getUUIDBytes: u]; sqlite3_bind_blob(s, i, u, 16, SQLITE_TRANSIENT); return; }
    case CDURI: v = [v isKindOfClass: [NSURL class]] ? [v absoluteString] : v; // weiter
    case CDString: { const char *u = [[v description] UTF8String]; sqlite3_bind_text(s, i, u, -1, SQLITE_TRANSIENT); return; }
    default: {
        NSData *d = toData(p, v); if (!d) { sqlite3_bind_null(s, i); return; }
        if (((NSAttributeDescription *) p->d)->_external) { NSMutableData *m = [NSMutableData dataWithBytes: "\1" length: 1]; [m appendData: d]; d = m; }
        sqlite3_bind_blob(s, i, [d length] ? [d bytes] : "", (int) [d length], SQLITE_TRANSIENT);
    } }
}
static id newColumn(CDSQLStore *st, sqlite3_stmt *s, int i, CDProp *p) { // retained
    int t = sqlite3_column_type(s, i); if (t == SQLITE_NULL) return nil;
    switch (p->type) {
    case CDInt16: return [[NSNumber alloc] initWithShort: (short) sqlite3_column_int(s, i)];
    case CDInt32: return [[NSNumber alloc] initWithInt: sqlite3_column_int(s, i)];
    case CDInt64: return [[NSNumber alloc] initWithLongLong: sqlite3_column_int64(s, i)];
    case CDBool: return [[NSNumber alloc] initWithBool: sqlite3_column_int(s, i) != 0];
    case CDFloat: return [[NSNumber alloc] initWithFloat: (float) sqlite3_column_double(s, i)];
    case CDDouble: return [[NSNumber alloc] initWithDouble: sqlite3_column_double(s, i)];
    case CDDecimal: return [[NSDecimalNumber alloc] initWithString: [NSString stringWithUTF8String: (const char *) sqlite3_column_text(s, i)]];
    case CDDate: return [[NSDate alloc] initWithTimeIntervalSinceReferenceDate: sqlite3_column_double(s, i)];
    case CDUUID: return sqlite3_column_bytes(s, i) == 16 ? [[NSUUID alloc] initWithUUIDBytes: sqlite3_column_blob(s, i)] : nil;
    case CDURI: return [[NSURL alloc] initWithString: [NSString stringWithUTF8String: (const char *) sqlite3_column_text(s, i)]];
    case CDString: return [[NSString alloc] initWithBytes: sqlite3_column_text(s, i) length: sqlite3_column_bytes(s, i) encoding: NSUTF8StringEncoding];
    default: {
        const unsigned char *b = sqlite3_column_blob(s, i); int n = sqlite3_column_bytes(s, i); NSData *d;
        if (((NSAttributeDescription *) p->d)->_external && n > 0) {
            if (b[0] == 2) { NSString *f = [[NSString alloc] initWithBytes: b + 1 length: strnlen((const char *) b + 1, n - 1) encoding: NSUTF8StringEncoding], *path = [st->_url path]; d = [NSData dataWithContentsOfFile: [[path stringByDeletingLastPathComponent] stringByAppendingPathComponent: [NSString stringWithFormat: @".%@_SUPPORT/_EXTERNAL_DATA/%@", [[path lastPathComponent] stringByDeletingPathExtension], f]]]; [f release]; }
            else d = [NSData dataWithBytes: b + 1 length: n - 1];
        } else d = [NSData dataWithBytes: b length: n];
        return d ? [fromData(p, d) retain] : nil;
    } }
}

// --- Prädikat -> SQL ---------------------------------------------------------------------------
@interface CDSQLStore (Intern)
- (CDTable *) cdTab: (NSEntityDescription *) e;
- (NSString *) cdCol: (NSString *) prop of: (NSEntityDescription *) e;
- (CDJoin *) cdJoin: (NSEntityDescription *) e rel: (NSRelationshipDescription *) r;
- (int) cdNum: (NSEntityDescription *) e;
- (int *) cdMap: (NSEntityDescription *) e;
- (NSEntityDescription *) cdEnt: (int) num;
- (BOOL) cdSchema: (NSError **) e;
- (void) cdForget;
@end
@interface CDQuery : NSObject { @public CDSQLStore *st; NSMutableDictionary *vars; int alias; BOOL bad; } @end
typedef NSString *(^CDThen)(NSString *);
@implementation CDQuery
- (id) init { if ((self = [super init])) vars = [NSMutableDictionary new]; return self; }
- (void) dealloc { [vars release]; [super dealloc]; }
- (NSString *) fail: (NSString *) why { if (!bad) NSLog(@"CoreData: Prädikat nicht als SQL ausdrückbar (%@), wird im Speicher ausgewertet", why); bad = YES; return @"1"; }
- (NSString *) entFilter: (NSEntityDescription *) e alias: (NSString *) a sub: (BOOL) sub {
    if (!e->_super && (sub || ![e->_subs count])) return nil;
    NSMutableArray *n = [NSMutableArray array]; for (NSEntityDescription *x in sub ? CDWithSubs(e) : [NSArray arrayWithObject: e]) [n addObject: [NSString stringWithFormat: @"%d", [st cdNum: x]]];
    return [NSString stringWithFormat: @"%@.Z_ENT IN (%@)", a, [n componentsJoinedByString: @","]];
}
// FROM … WHERE für die Ziele einer Beziehung von a
- (NSString *) link: (NSRelationshipDescription *) r of: (NSEntityDescription *) e alias: (NSString *) a to: (NSString *) n {
    NSEntityDescription *d = r->_dest; NSString *f = [self entFilter: d alias: n sub: YES], *t = [st cdTab: d]->name, *w;
    if (![r isToMany]) w = [NSString stringWithFormat: @"%@ %@ WHERE %@.Z_PK = %@.%@", t, n, n, a, [st cdCol: r->_name of: e]];
    else if (r->_inv && ![r->_inv isToMany]) w = [NSString stringWithFormat: @"%@ %@ WHERE %@.%@ = %@.Z_PK", t, n, n, [st cdCol: r->_inv->_name of: d], a];
    else { CDJoin *j = [st cdJoin: e rel: r]; if (!j) return [self fail: @"Verknüpfung"]; w = [NSString stringWithFormat: @"%@ j%@, %@ %@ WHERE j%@.%@ = %@.Z_PK AND %@.Z_PK = j%@.%@", j->tab, n, t, n, n, j->own, a, n, n, j->dst]; }
    return f ? [w stringByAppendingFormat: @" AND %@", f] : w;
}
- (NSString *) lit: (id) v {
    if (!v || v == [NSNull null]) return @"NULL";
    if ([v isKindOfClass: [NSManagedObject class]]) v = ((NSManagedObject *) v)->_oid;
    if ([v isKindOfClass: [NSManagedObjectID class]]) { NSManagedObjectID *i = v; return i->_temp ? @"-1" : [NSString stringWithFormat: @"%lld", i->_pk]; }
    if ([v isKindOfClass: [NSString class]]) return q(v);
    if ([v isKindOfClass: [NSNumber class]]) { const char *t = [v objCType]; return *t == 'd' || *t == 'f' ? [NSString stringWithFormat: @"%.17g", [v doubleValue]] : [NSString stringWithFormat: @"%lld", [v longLongValue]]; }
    if ([v isKindOfClass: [NSDate class]]) return [NSString stringWithFormat: @"%.17g", [v timeIntervalSinceReferenceDate]];
    if ([v isKindOfClass: [NSURL class]]) return q([v absoluteString]);
    unsigned char u[16]; NSData *d = nil; if ([v isKindOfClass: [NSUUID class]]) { [v getUUIDBytes: u]; d = [NSData dataWithBytes: u length: 16]; } else if ([v isKindOfClass: [NSData class]]) d = v;
    if (d) { NSMutableString *m = [NSMutableString stringWithString: @"X'"]; const unsigned char *b = [d bytes]; for (NSUInteger i = 0; i < [d length]; i++) [m appendFormat: @"%02X", b[i]]; [m appendString: @"'"]; return m; }
    return [self fail: NSStringFromClass([v class])];
}
static BOOL hasMany(NSArray *c, NSEntityDescription *e) {
    for (NSUInteger i = 0; i < [c count]; i++) { NSString *k = [c objectAtIndex: i]; int x = CDIndex(e, k); if (x < 0) continue; CDProp *p = &e->_p[x]; if (p->kind == CDAttr || p->kind == CDFetched) return NO; if (p->kind == CDToMany && !(i + 1 < [c count] && [[c objectAtIndex: i + 1] hasPrefix: @"@"])) return YES; e = ((NSRelationshipDescription *) p->d)->_dest; }
    return NO;
}
// Schlüsselpfad ab Entität e (Alias a); then bekommt den SQL-Wert. Zu-n unterwegs heißt "mindestens eins" (all: "alle")
- (NSString *) path: (NSArray *) c ent: (NSEntityDescription *) e alias: (NSString *) a all: (BOOL) all then: (CDThen) then {
    if ([c count] == 0) return then([a stringByAppendingString: @".Z_PK"]);
    NSString *k = [c objectAtIndex: 0]; NSArray *rest = [c subarrayWithRange: NSMakeRange(1, [c count] - 1)];
    if ([k isEqualToString: @"self"] || [k isEqualToString: @"SELF"] || [k isEqualToString: @"objectID"]) return [self path: rest ent: e alias: a all: all then: then];
    if ([k isEqualToString: @"entity"]) return [self fail: k];
    int x = CDIndex(e, k); if (x < 0) return [self fail: k]; CDProp *p = &e->_p[x];
    if (p->transient || p->kind == CDFetched) return [self fail: k];
    if (p->kind == CDAttr) { NSString *col = [st cdCol: k of: e]; if ([rest count] || !col) return [self fail: k]; return then([NSString stringWithFormat: @"%@.%@", a, col]); }
    NSRelationshipDescription *r = (id) p->d;
    if (p->kind == CDToOne && ![rest count]) return then([NSString stringWithFormat: @"%@.%@", a, [st cdCol: k of: e]]);
    NSString *n = [NSString stringWithFormat: @"t%d", ++alias];
    if (p->kind == CDToOne && !hasMany(rest, r->_dest)) { // Wert: NULL, wenn es das Ziel nicht gibt
        __block NSString *inner = nil; [self path: rest ent: r->_dest alias: n all: all then: ^(NSString *s) { inner = s; return s; }]; if (bad || !inner) return @"1";
        return then([NSString stringWithFormat: @"(SELECT %@ FROM %@)", inner, [self link: r of: e alias: a to: n]]);
    }
    if (p->kind == CDToMany && [rest count] && [[rest objectAtIndex: 0] hasPrefix: @"@"]) {
        NSString *f = [rest objectAtIndex: 0];
        if ([f isEqualToString: @"@count"]) return then([NSString stringWithFormat: @"(SELECT COUNT(*) FROM %@)", [self link: r of: e alias: a to: n]]);
        NSDictionary *fn = [NSDictionary dictionaryWithObjectsAndKeys: @"SUM", @"@sum", @"MIN", @"@min", @"MAX", @"@max", @"AVG", @"@avg", nil]; NSString *g = [fn objectForKey: f]; if (!g) return [self fail: f];
        __block NSString *inner = nil; [self path: [rest subarrayWithRange: NSMakeRange(1, [rest count] - 1)] ent: r->_dest alias: n all: NO then: ^(NSString *s) { inner = s; return s; }];
        return then([NSString stringWithFormat: @"(SELECT %@(%@) FROM %@)", g, inner, [self link: r of: e alias: a to: n]]);
    }
    NSString *l = [self link: r of: e alias: a to: n], *in = [self path: rest ent: r->_dest alias: n all: all then: then];
    return all ? [NSString stringWithFormat: @"NOT EXISTS (SELECT 1 FROM %@ AND NOT (%@))", l, in] : [NSString stringWithFormat: @"EXISTS (SELECT 1 FROM %@ AND (%@))", l, in];
}
static NSString *argPath(NSExpression *x) { @try { NSString *s = [x keyPath]; if (s) return s; } @catch (NSException *e) {} @try { return [[x constantValue] description]; } @catch (NSException *e) {} return [x description]; }
- (BOOL) isConst: (NSExpression *) x { NSUInteger t = [x expressionType]; if (t == NSConstantValueExpressionType) return YES; if (t == NSAggregateExpressionType) { for (id y in [x collection]) if ([y isKindOfClass: [NSExpression class]] && ![self isConst: y]) return NO; return YES; } return NO; }
static id constOf(NSExpression *x) {
    if ([x expressionType] == NSConstantValueExpressionType) return [x constantValue];
    NSMutableArray *a = [NSMutableArray array]; for (id y in [x collection]) { id v = [y isKindOfClass: [NSExpression class]] ? constOf(y) : y; [a addObject: v ?: [NSNull null]]; } return a;
}
- (NSString *) value: (NSExpression *) x ent: (NSEntityDescription *) e alias: (NSString *) a all: (BOOL) all then: (CDThen) then {
    if (bad) return @"1";
    NSUInteger t = [x expressionType];
    if (t == NSConstantValueExpressionType) { id v = [x constantValue]; if ([v isKindOfClass: [NSArray class]] || [v isKindOfClass: [NSSet class]]) return [self fail: @"Sammlung"]; return then([self lit: v]); }
    if (t == NSEvaluatedObjectExpressionType) return then([a stringByAppendingString: @".Z_PK"]);
    if (t == NSVariableExpressionType) { NSArray *v = [vars objectForKey: [x variable]]; return v ? then([[v objectAtIndex: 1] stringByAppendingString: @".Z_PK"]) : [self fail: @"Variable"]; }
    NSString *kp = nil; NSExpression *base = nil;
    if (t == NSKeyPathExpressionType) { kp = [x keyPath]; @try { base = [x operand]; } @catch (NSException *ex) {} }
    else if (t == NSFunctionExpressionType) {
        NSString *f = [x function];
        if ([f isEqualToString: @"valueForKeyPath:"] || [f isEqualToString: @"valueForKey:"]) { base = [x operand]; kp = argPath([[x arguments] objectAtIndex: 0]); }
        else {
            NSDictionary *one = [NSDictionary dictionaryWithObjectsAndKeys: @"LOWER(%@)", @"lowercase:", @"UPPER(%@)", @"uppercase:", @"ABS(%@)", @"abs:", nil], *two = [NSDictionary dictionaryWithObjectsAndKeys: @"+", @"add:to:", @"-", @"from:subtract:", @"*", @"multiply:by:", @"/", @"divide:by:", @"%", @"modulus:by:", nil];
            NSString *o = [one objectForKey: f], *w = [two objectForKey: f]; NSArray *g = [x arguments];
            if (o) return [self value: [g objectAtIndex: 0] ent: e alias: a all: all then: ^(NSString *s) { return then([NSString stringWithFormat: o, s]); }];
            if (w) return [self value: [g objectAtIndex: 0] ent: e alias: a all: all then: ^(NSString *l) { return [self value: [g objectAtIndex: 1] ent: e alias: a all: all then: ^(NSString *r) { return then([NSString stringWithFormat: @"(%@ %@ %@)", l, w, r]); }]; }];
            if ([f isEqualToString: @"now"]) return then([self lit: [NSDate date]]);
            return [self fail: f];
        }
    } else return [self fail: [NSString stringWithFormat: @"Ausdruck %lu", (unsigned long) t]];
    NSArray *c = [kp componentsSeparatedByString: @"."];
    if (base && [base expressionType] == NSVariableExpressionType) { NSArray *v = [vars objectForKey: [base variable]]; if (!v) return [self fail: @"Variable"]; return [self path: c ent: [v objectAtIndex: 0] alias: [v objectAtIndex: 1] all: all then: then]; }
    if (base && [base expressionType] == NSSubqueryExpressionType) {
        if (![kp isEqualToString: @"@count"]) return [self fail: kp];
        NSExpression *co = [base collection]; NSString *ck = nil; NSEntityDescription *be = e; NSString *ba = a; NSExpression *cb = nil;
        if ([co expressionType] == NSKeyPathExpressionType) { ck = [co keyPath]; @try { cb = [co operand]; } @catch (NSException *ex) {} } else if ([co expressionType] == NSFunctionExpressionType) { cb = [co operand]; ck = argPath([[co arguments] objectAtIndex: 0]); } else return [self fail: @"SUBQUERY"];
        if (cb && [cb expressionType] == NSVariableExpressionType) { NSArray *v = [vars objectForKey: [cb variable]]; if (!v) return [self fail: @"Variable"]; be = [v objectAtIndex: 0]; ba = [v objectAtIndex: 1]; }
        int i = CDIndex(be, ck); if (i < 0 || be->_p[i].kind != CDToMany) return [self fail: ck];
        NSRelationshipDescription *r = (id) be->_p[i].d; NSString *n = [NSString stringWithFormat: @"t%d", ++alias], *var = [base variable]; id old = [[[vars objectForKey: var] retain] autorelease];
        [vars setObject: [NSArray arrayWithObjects: r->_dest, n, nil] forKey: var];
        NSString *w = [self pred: [base predicate] ent: r->_dest alias: n];
        if (old) [vars setObject: old forKey: var]; else [vars removeObjectForKey: var];
        return then([NSString stringWithFormat: @"(SELECT COUNT(*) FROM %@ AND (%@))", [self link: r of: be alias: ba to: n], w]);
    }
    return [self path: c ent: e alias: a all: all then: then];
}
- (NSString *) list: (id) c { NSMutableString *m = [NSMutableString stringWithString: @"("]; BOOL f = YES; for (id v in c) { if (v == [NSNull null]) continue; if (!f) [m appendString: @","]; f = NO; [m appendString: [self lit: v]]; } [m appendString: @")"]; return m; }
static NSString *cmp(NSString *l, NSString *r, NSUInteger op, NSUInteger opt) {
    static NSString *const o[] = { @"<", @"<=", @">", @">=", @"=", @"<>" };
    BOOL ln = [l isEqualToString: @"NULL"], rn = [r isEqualToString: @"NULL"];
    if (op == NSEqualToPredicateOperatorType || op == NSNotEqualToPredicateOperatorType) {
        BOOL ne = op == NSNotEqualToPredicateOperatorType;
        if (ln || rn) return [NSString stringWithFormat: @"%@ IS %@NULL", ln ? r : l, ne ? @"NOT " : @""];
        if ((opt & 3) && ([r hasPrefix: @"'"] || [l hasPrefix: @"'"])) return [NSString stringWithFormat: @"%@CDSTR(%@,%@,%d,%lu)", ne ? @"NOT " : @"", l, r, (int) NSEqualToPredicateOperatorType, (unsigned long) opt];
        if ([l hasPrefix: @"(SELECT COUNT(*) FROM "] && [r isEqualToString: @"0"]) return [NSString stringWithFormat: @"%@EXISTS (SELECT 1 FROM %@", ne ? @"" : @"NOT ", [l substringFromIndex: 22]];
        return ne ? [NSString stringWithFormat: @"(%@ <> %@ OR %@ IS NULL)", l, r, l] : [NSString stringWithFormat: @"%@ = %@", l, r];
    }
    if (op == NSGreaterThanPredicateOperatorType && [l hasPrefix: @"(SELECT COUNT(*) FROM "] && [r isEqualToString: @"0"]) return [NSString stringWithFormat: @"EXISTS (SELECT 1 FROM %@", [l substringFromIndex: 22]];
    if (op < 4) return ln || rn ? @"0" : [NSString stringWithFormat: @"%@ %@ %@", l, o[op], r];
    return [NSString stringWithFormat: @"CDSTR(%@,%@,%lu,%lu)", l, r, (unsigned long) op, (unsigned long) opt];
}
- (NSString *) compare: (NSComparisonPredicate *) p ent: (NSEntityDescription *) e alias: (NSString *) a {
    NSExpression *l = [p leftExpression], *r = [p rightExpression]; NSUInteger op = [p predicateOperatorType], opt = [p options]; BOOL all = [p comparisonPredicateModifier] == NSAllPredicateModifier;
    if (op == NSCustomSelectorPredicateOperatorType) return [self fail: @"eigener Vergleich"];
    if (op == NSBetweenPredicateOperatorType) {
        if (![self isConst: r]) return [self fail: @"BETWEEN"]; NSArray *b = constOf(r);
        return [self value: l ent: e alias: a all: all then: ^(NSString *s) { return [NSString stringWithFormat: @"%@ BETWEEN %@ AND %@", s, [self lit: [b objectAtIndex: 0]], [self lit: [b objectAtIndex: 1]]]; }];
    }
    if (op == NSContainsPredicateOperatorType && [self isConst: l]) { id c = constOf(l); if (![c isKindOfClass: [NSString class]]) { NSExpression *t = l; l = r; r = t; op = NSInPredicateOperatorType; } }
    else if (op == NSContainsPredicateOperatorType && [l expressionType] == NSKeyPathExpressionType) { // Beziehung CONTAINS Objekt
        NSEntityDescription *x = e; int kind = CDAttr; for (NSString *k in [[l keyPath] componentsSeparatedByString: @"."]) { int i = CDIndex(x, k); if (i < 0) break; kind = x->_p[i].kind; if (kind == CDAttr) break; x = ((NSRelationshipDescription *) x->_p[i].d)->_dest; }
        if (kind != CDAttr || hasMany([[l keyPath] componentsSeparatedByString: @"."], e)) op = NSEqualToPredicateOperatorType;
    }
    if (op == NSInPredicateOperatorType) {
        if ([self isConst: r]) {
            id c = constOf(r);
            if ([c isKindOfClass: [NSString class]]) return [self value: l ent: e alias: a all: all then: ^(NSString *s) { return cmp([self lit: c], s, NSContainsPredicateOperatorType, opt); }];
            if ([c isKindOfClass: [NSDictionary class]]) c = [c allValues];
            if (![c conformsToProtocol: @protocol(NSFastEnumeration)]) return @"0";
            if (opt & 3) return [self value: l ent: e alias: a all: all then: ^(NSString *s) { NSMutableArray *m = [NSMutableArray array]; for (id v in c) [m addObject: cmp(s, [self lit: v], NSEqualToPredicateOperatorType, opt)]; return [m count] ? [NSString stringWithFormat: @"(%@)", [m componentsJoinedByString: @" OR "]] : @"0"; }];
            NSString *li = [self list: c]; return [self value: l ent: e alias: a all: all then: ^(NSString *s) { return [NSString stringWithFormat: @"%@ IN %@", s, li]; }];
        }
        NSUInteger rt = [r expressionType];
        if (rt == NSKeyPathExpressionType && !hasMany([[r keyPath] componentsSeparatedByString: @"."], e)) return [self value: l ent: e alias: a all: all then: ^(NSString *s) { return [self value: r ent: e alias: a all: all then: ^(NSString *t) { return cmp(t, s, NSContainsPredicateOperatorType, opt); }]; }];
        op = NSEqualToPredicateOperatorType; // Wert IN Beziehung
    }
    return [self value: l ent: e alias: a all: all then: ^(NSString *s) { return [self value: r ent: e alias: a all: all then: ^(NSString *t) { return cmp(s, t, op, opt); }]; }];
}
- (NSString *) pred: (NSPredicate *) p ent: (NSEntityDescription *) e alias: (NSString *) a {
    if (bad) return @"1";
    if ([p isKindOfClass: [NSCompoundPredicate class]]) {
        NSCompoundPredicate *c = (id) p; NSMutableArray *m = [NSMutableArray array]; for (NSPredicate *x in [c subpredicates]) [m addObject: [NSString stringWithFormat: @"(%@)", [self pred: x ent: e alias: a]]];
        if ([c compoundPredicateType] == NSNotPredicateType) return [NSString stringWithFormat: @"NOT IFNULL(%@,0)", [m objectAtIndex: 0]];
        if (![m count]) return [c compoundPredicateType] == NSAndPredicateType ? @"1" : @"0";
        return [m componentsJoinedByString: [c compoundPredicateType] == NSAndPredicateType ? @" AND " : @" OR "];
    }
    if ([p isKindOfClass: [NSComparisonPredicate class]]) return [self compare: (id) p ent: e alias: a];
    NSString *f = [p predicateFormat]; if ([f isEqualToString: @"TRUEPREDICATE"]) return @"1"; if ([f isEqualToString: @"FALSEPREDICATE"]) return @"0";
    return [self fail: NSStringFromClass([p class])];
}
- (NSString *) order: (NSArray *) sd ent: (NSEntityDescription *) e alias: (NSString *) a {
    NSMutableArray *m = [NSMutableArray array];
    for (NSSortDescriptor *d in sd) {
        if (![d key]) { [self fail: @"Sortierung"]; return nil; }
        SEL s = [d selector]; NSString *n = s ? NSStringFromSelector(s) : @"compare:";
        NSString *co = [n isEqualToString: @"caseInsensitiveCompare:"] ? @" COLLATE CDCI" : [n isEqualToString: @"localizedCompare:"] ? @" COLLATE CDLOC" : [n isEqualToString: @"localizedCaseInsensitiveCompare:"] ? @" COLLATE CDLOCCI" : [n isEqualToString: @"localizedStandardCompare:"] ? @" COLLATE CDSTD" : [n isEqualToString: @"compare:"] ? @"" : nil;
        if (!co) { [self fail: n]; return nil; }
        NSArray *c = [[d key] componentsSeparatedByString: @"."]; if (hasMany(c, e)) { [self fail: [d key]]; return nil; }
        NSString *x = [self path: c ent: e alias: a all: NO then: ^(NSString *t) { return t; }];
        [m addObject: [NSString stringWithFormat: @"%@%@ %@", x, co, [d ascending] ? @"ASC" : @"DESC"]];
    }
    return bad || ![m count] ? nil : [m componentsJoinedByString: @", "];
}
@end

@implementation CDSQLStore
- (NSString *) type { return NSSQLiteStoreType; }
- (id) initWithPersistentStoreCoordinator: (NSPersistentStoreCoordinator *) c configurationName: (NSString *) n URL: (NSURL *) u options: (NSDictionary *) o {
    if ((self = [super initWithPersistentStoreCoordinator: c configurationName: n URL: u options: o])) { pthread_mutexattr_t a; pthread_mutexattr_init(&a); pthread_mutexattr_settype(&a, PTHREAD_MUTEX_RECURSIVE); pthread_mutex_init(&_mw, &a); pthread_mutex_init(&_mr, &a); _stmts = [NSMutableDictionary new]; _nums = [NSMutableDictionary new]; _ents = [NSMutableDictionary new]; _tabs = [NSMutableDictionary new]; }
    return self;
}
- (void) dealloc { [self cdClose]; [_tabs release]; [_nums release]; [_ents release]; [_stmts release]; _tabs = _nums = _ents = _stmts = nil; [super dealloc]; }
- (void) cdForget { for (NSValue *v in [_stmts allValues]) sqlite3_finalize([v pointerValue]); [_stmts removeAllObjects]; }
- (void) cdClose { pthread_mutex_lock(&_mr); pthread_mutex_lock(&_mw); [self cdForget]; if (_r && _r != _w) sqlite3_close_v2(_r); if (_w) sqlite3_close_v2(_w); _r = _w = NULL; pthread_mutex_unlock(&_mw); pthread_mutex_unlock(&_mr); }

- (CDTable *) cdTab: (NSEntityDescription *) e { return [_tabs objectForKey: CDRoot(e)->_name]; }
- (int) cdNum: (NSEntityDescription *) e { return [[_nums objectForKey: e->_name] intValue]; }
- (NSEntityDescription *) cdEnt: (int) n { return [_ents objectForKey: [NSNumber numberWithInt: n]]; }
- (NSString *) cdCol: (NSString *) p of: (NSEntityDescription *) e { NSString *c = [@"Z" stringByAppendingString: [p uppercaseString]]; return [[self cdTab: e]->pos objectForKey: c] ? c : nil; }
// Spaltennummer je Eigenschaft (ab 3; 0-2 sind Z_PK, Z_ENT, Z_OPT)
- (int *) cdMap: (NSEntityDescription *) e {
    CDTable *t = [self cdTab: e]; 
    @synchronized (t) {
        NSMutableData *d = [t->maps objectForKey: e->_name];
        if (!d) { d = [NSMutableData dataWithLength: (e->_n + 1) * sizeof(int)]; int *m = [d mutableBytes]; for (int i = 0; i < e->_n; i++) { CDProp *p = &e->_p[i]; NSString *c = p->transient || p->kind == CDToMany || p->kind == CDFetched ? nil : [self cdCol: p->name of: e]; m[i] = c ? [[t->pos objectForKey: c] intValue] : -1; } [t->maps setObject: d forKey: e->_name]; }
        return [d mutableBytes];
    }
}
static BOOL startsUp(NSString *s, NSString *p) { return [s hasPrefix: p] && [[[s substringFromIndex: [p length]] stringByTrimmingCharactersInSet: [NSCharacterSet decimalDigitCharacterSet]] length] == 0; }
static NSRelationshipDescription *ownRel(NSRelationshipDescription *r) { NSEntityDescription *e = r->_ent; while (e->_super && [e->_super->_all objectForKey: r->_name]) e = e->_super; return [e->_own objectForKey: r->_name] ?: r; }
- (CDJoin *) cdJoin: (NSEntityDescription *) x rel: (NSRelationshipDescription *) r {
    r = ownRel(r); NSString *key = [NSString stringWithFormat: @"%@.%@", r->_ent->_name, r->_name]; id j;
    @synchronized (_tabs) { j = [[[_tabs objectForKey: key] retain] autorelease]; } if (j) return j == [NSNull null] ? nil : j;
    NSRelationshipDescription *i = r->_inv ? ownRel(r->_inv) : nil; int a = [self cdNum: r->_ent], b = [self cdNum: r->_dest]; NSString *R = [r->_name uppercaseString], *I = [i->_name uppercaseString]; CDJoin *res = nil;
    for (int side = 0; side < 2 && !res; side++) {
        NSString *t = side ? (i ? [NSString stringWithFormat: @"Z_%d%@", b, I] : nil) : [NSString stringWithFormat: @"Z_%d%@", a, R]; if (!t) continue;
        NSArray *ti = rows(_w, [NSString stringWithFormat: @"PRAGMA table_info(%@)", t]); if ([ti count] < 2) continue;
        NSString *dc = [NSString stringWithFormat: @"Z_%d%@", b, R], *oc = i ? [NSString stringWithFormat: @"Z_%d%@", a, I] : nil, *dst = nil, *own = nil, *ord = nil;
        for (NSArray *c in ti) { NSString *n = [c objectAtIndex: 1]; if ([n hasPrefix: @"Z_FOK"]) { ord = n; continue; } if (!dst && startsUp(n, dc)) dst = n; else if (!own && (!oc || startsUp(n, oc))) own = n; }
        if (!dst || !own) for (NSArray *c in ti) { NSString *n = [c objectAtIndex: 1]; if ([n hasPrefix: @"Z_FOK"] || [n isEqualToString: dst] || [n isEqualToString: own]) continue; if (!own) own = n; else if (!dst) dst = n; }
        if (dst && own) { res = [[CDJoin new] autorelease]; res->tab = [t copy]; res->own = [own copy]; res->dst = [dst copy]; res->ord = [ord copy]; }
    }
    @synchronized (_tabs) { [_tabs setObject: res ?: (id) [NSNull null] forKey: key]; } return res;
}

// --- Öffnen, Schema -----------------------------------------------------------------------------
static NSString *colType(CDProp *p) {
    if (p->kind == CDToOne) return @"INTEGER";
    switch (p->type) { case CDInt16: case CDInt32: case CDInt64: case CDBool: return @"INTEGER"; case CDDouble: case CDFloat: return @"FLOAT"; case CDDecimal: return @"DECIMAL"; case CDDate: return @"TIMESTAMP"; case CDString: case CDURI: return @"VARCHAR"; } return @"BLOB";
}
- (NSArray *) cdRoots { NSMutableArray *a = [NSMutableArray array]; for (NSEntityDescription *e in [[_psc managedObjectModel] entitiesForConfiguration: _config]) if (!e->_super) [a addObject: e]; [a sortUsingComparator: ^(NSEntityDescription *x, NSEntityDescription *y) { return [x->_name compare: y->_name]; }]; return a; }
- (void) cdReadTables {
    for (NSEntityDescription *e in [self cdRoots]) {
        NSString *n = [@"Z" stringByAppendingString: [e->_name uppercaseString]]; NSArray *ti = rows(_w, [NSString stringWithFormat: @"PRAGMA table_info(%@)", n]); if (![ti count]) continue;
        CDTable *t = [[CDTable new] autorelease]; t->name = [n copy]; t->pos = [NSMutableDictionary new]; t->maps = [NSMutableDictionary new]; NSMutableArray *c = [NSMutableArray arrayWithObjects: @"t0.Z_PK", @"t0.Z_ENT", @"t0.Z_OPT", nil]; int i = 3;
        for (NSArray *r in ti) { NSString *k = [r objectAtIndex: 1]; if ([k hasPrefix: @"Z_"]) continue; [t->pos setObject: [NSNumber numberWithInt: i++] forKey: k]; [c addObject: [@"t0." stringByAppendingString: k]]; }
        t->cols = [[c componentsJoinedByString: @","] copy]; [_tabs setObject: t forKey: e->_name];
    }
    NSDictionary *es = [[_psc managedObjectModel] entitiesByName];
    for (NSArray *r in rows(_w, @"SELECT Z_ENT, Z_NAME FROM Z_PRIMARYKEY")) { NSNumber *n = [NSNumber numberWithInt: [[r objectAtIndex: 0] intValue]]; NSEntityDescription *e = [es objectForKey: [r objectAtIndex: 1]]; if (e) { [_nums setObject: n forKey: e->_name]; [_ents setObject: e forKey: n]; } }
}
- (BOOL) cdSchema: (NSError **) err { // fehlende Tabellen, Spalten und Indizes anlegen (neue Datei oder automatische Anpassung)
    if (!run(_w, @"BEGIN IMMEDIATE") ) { if (err) *err = sqlError(_w, "BEGIN"); return NO; }
    run(_w, @"CREATE TABLE IF NOT EXISTS Z_PRIMARYKEY (Z_ENT INTEGER PRIMARY KEY, Z_NAME VARCHAR, Z_SUPER INTEGER, Z_MAX INTEGER)"); run(_w, @"CREATE TABLE IF NOT EXISTS Z_METADATA (Z_VERSION INTEGER PRIMARY KEY, Z_UUID VARCHAR(255), Z_PLIST BLOB)"); run(_w, @"CREATE TABLE IF NOT EXISTS Z_MODELCACHE (Z_CONTENT BLOB)");
    int max = 0; for (NSArray *r in rows(_w, @"SELECT MAX(Z_ENT) FROM Z_PRIMARYKEY")) max = [[r objectAtIndex: 0] intValue];
    NSMutableDictionary *have = [NSMutableDictionary dictionary]; for (NSArray *r in rows(_w, @"SELECT Z_NAME, Z_ENT FROM Z_PRIMARYKEY")) [have setObject: [r objectAtIndex: 1] forKey: [r objectAtIndex: 0]];
    NSArray *roots = [self cdRoots]; NSMutableArray *order = [NSMutableArray array];
    void (^__block visit)(NSEntityDescription *) = ^(NSEntityDescription *e) { [order addObject: e]; for (NSEntityDescription *s in [[e->_subs allValues] sortedArrayUsingComparator: ^(NSEntityDescription *x, NSEntityDescription *y) { return [x->_name compare: y->_name]; }]) visit(s); };
    for (NSEntityDescription *e in roots) visit(e);
    for (NSEntityDescription *e in order) {
        CDFreeze(e); NSString *old = [have objectForKey: e->_name]; if (!old && ![[e renamingIdentifier] isEqualToString: e->_name] && (old = [have objectForKey: [e renamingIdentifier]])) { run(_w, [NSString stringWithFormat: @"UPDATE Z_PRIMARYKEY SET Z_NAME=%@ WHERE Z_ENT=%@", q(e->_name), old]); if (!e->_super) run(_w, [NSString stringWithFormat: @"ALTER TABLE Z%@ RENAME TO Z%@", [[e renamingIdentifier] uppercaseString], [e->_name uppercaseString]]); [have setObject: old forKey: e->_name]; }
        if (!old) { int sup = e->_super ? [[have objectForKey: e->_super->_name] intValue] : 0; [have setObject: [NSString stringWithFormat: @"%d", ++max] forKey: e->_name]; run(_w, [NSString stringWithFormat: @"INSERT INTO Z_PRIMARYKEY VALUES(%d,%@,%d,0)", max, q(e->_name), sup]); }
    }
    BOOL ok = YES;
    for (NSEntityDescription *e in order) {
        NSString *t = [@"Z" stringByAppendingString: [CDRoot(e)->_name uppercaseString]]; ok &= run(_w, [NSString stringWithFormat: @"CREATE TABLE IF NOT EXISTS %@ ( Z_PK INTEGER PRIMARY KEY, Z_ENT INTEGER, Z_OPT INTEGER )", t]);
        NSMutableSet *cs = [NSMutableSet set]; for (NSArray *r in rows(_w, [NSString stringWithFormat: @"PRAGMA table_info(%@)", t])) [cs addObject: [r objectAtIndex: 1]];
        NSMutableArray *ps = [NSMutableArray array]; for (int i = 0; i < e->_n; i++) [ps addObject: [NSNumber numberWithInt: i]];
        [ps sortUsingComparator: ^(NSNumber *a, NSNumber *b) { CDProp *x = &e->_p[[a intValue]], *y = &e->_p[[b intValue]]; int tx = x->kind == CDToOne ? 850 : x->type, ty = y->kind == CDToOne ? 850 : y->type; if (tx == CDBool) tx = CDInt16; if (ty == CDBool) ty = CDInt16; return tx < ty ? NSOrderedAscending : tx > ty ? NSOrderedDescending : [x->name compare: y->name]; }];
        for (NSNumber *n in ps) {
            CDProp *p = &e->_p[[n intValue]]; if (p->transient || p->kind == CDToMany || p->kind == CDFetched) continue; NSString *c = [@"Z" stringByAppendingString: [p->name uppercaseString]]; if ([cs containsObject: c]) continue; [cs addObject: c];
            NSString *ren = [@"Z" stringByAppendingString: [[p->d renamingIdentifier] uppercaseString]]; if ([cs containsObject: ren] && ![ren isEqualToString: c]) { ok &= run(_w, [NSString stringWithFormat: @"ALTER TABLE %@ RENAME COLUMN %@ TO %@", t, ren, c]); continue; }
            ok &= run(_w, [NSString stringWithFormat: @"ALTER TABLE %@ ADD COLUMN %@ %@", t, c, colType(p)]);
            id df = p->kind == CDAttr ? ((NSAttributeDescription *) p->d)->_default : nil;
            if (df && !p->d->_optional) { sqlite3_stmt *s = prep(_w, [NSString stringWithFormat: @"UPDATE %@ SET %@=?1 WHERE %@ IS NULL", t, c, c]); if (s) { bind(s, 1, p, df); sqlite3_step(s); sqlite3_finalize(s); } }
            if (p->kind == CDToOne) run(_w, [NSString stringWithFormat: @"CREATE INDEX IF NOT EXISTS %@_%@_INDEX ON %@ (%@)", t, c, t, c]);
        }
        for (id u in e->_unique) { NSMutableArray *k = [NSMutableArray array], *l = [NSMutableArray array]; for (id y in [u isKindOfClass: [NSArray class]] ? u : [NSArray arrayWithObject: u]) { NSString *n = [y isKindOfClass: [NSString class]] ? y : [y name]; [l addObject: n]; [k addObject: [NSString stringWithFormat: @"Z%@ COLLATE BINARY ASC", [n uppercaseString]]]; } run(_w, [NSString stringWithFormat: @"CREATE UNIQUE INDEX IF NOT EXISTS Z_%@_UNIQUE_%@ ON %@ (%@)", e->_name, [l componentsJoinedByString: @"_"], t, [k componentsJoinedByString: @","]]); }
        for (id x in e->_indexes) { NSMutableArray *k = [NSMutableArray array]; for (id y in [x elements]) { NSString *n = [y propertyName]; int i = CDIndex(e, n); if (i < 0 || e->_p[i].kind == CDToMany || e->_p[i].transient) { [k removeAllObjects]; break; } [k addObject: [NSString stringWithFormat: @"Z%@ %@", [n uppercaseString], [y isAscending] ? @"ASC" : @"DESC"]]; } if ([k count]) run(_w, [NSString stringWithFormat: @"CREATE INDEX IF NOT EXISTS Z_%@_%@ ON %@ (%@)", e->_name, [x name], t, [k componentsJoinedByString: @","]]); }
        for (int i = 0; i < e->_n; i++) { // n:m-Tabelle; Eigner ist die Entität mit der kleineren Nummer, sonst der alphabetisch erste Name
            CDProp *p = &e->_p[i]; if (p->kind != CDToMany || p->transient) continue; NSRelationshipDescription *r = ownRel((id) p->d), *v = r->_inv ? ownRel(r->_inv) : nil; if (r->_ent != e || !r->_dest || (v && ![v isToMany])) continue;
            int a = [[have objectForKey: e->_name] intValue], b = [[have objectForKey: r->_dest->_name] intValue]; if (v && (b < a || (a == b && [v->_name compare: r->_name] == NSOrderedAscending))) continue;
            NSString *R = [r->_name uppercaseString], *I = v ? [v->_name uppercaseString] : [e->_name uppercaseString], *j = [NSString stringWithFormat: @"Z_%d%@", a, R], *own = [NSString stringWithFormat: @"Z_%d%@", a, I], *dst = [NSString stringWithFormat: @"Z_%d%@", b, R]; if ([own isEqualToString: dst]) dst = [dst stringByAppendingString: @"1"];
            NSString *fok = r->_ordered || v->_ordered ? [NSString stringWithFormat: @", Z_FOK_%@ INTEGER", R] : @"";
            ok &= run(_w, [NSString stringWithFormat: @"CREATE TABLE IF NOT EXISTS %@ ( %@ INTEGER, %@ INTEGER%@, PRIMARY KEY (%@, %@) )", j, own, dst, fok, own, dst]);
            run(_w, [NSString stringWithFormat: @"CREATE INDEX IF NOT EXISTS %@_%@_INDEX ON %@ (%@, %@)", j, dst, j, dst, own]);
        }
    }
    if (ok) ok = [self cdStoreMeta];
    run(_w, ok ? @"COMMIT" : @"ROLLBACK"); if (!ok && err) *err = CDError(CDErrMigration, @"The database schema could not be created.", nil);
    return ok;
}
- (BOOL) cdStoreMeta {
    NSMutableDictionary *m = [NSMutableDictionary dictionaryWithDictionary: _meta]; [m removeObjectForKey: NSStoreUUIDKey]; [m removeObjectForKey: NSStoreTypeKey];
    NSData *d = [NSPropertyListSerialization dataWithPropertyList: m format: NSPropertyListBinaryFormat_v1_0 options: 0 error: NULL]; if (!d) return NO;
    sqlite3_stmt *s = prep(_w, @"INSERT OR REPLACE INTO Z_METADATA VALUES(1,?1,?2)"); if (!s) return NO; sqlite3_bind_text(s, 1, [_uuid UTF8String], -1, SQLITE_TRANSIENT); sqlite3_bind_blob(s, 2, [d bytes], (int) [d length], SQLITE_TRANSIENT); int r = sqlite3_step(s); sqlite3_finalize(s); return r == SQLITE_DONE;
}
- (void) setMetadata: (NSDictionary *) m { [super setMetadata: m]; if (_w && !_ro) { pthread_mutex_lock(&_mw); [self cdStoreMeta]; pthread_mutex_unlock(&_mw); } }
- (BOOL) cdMissing { // passt das Schema zum Modell?
    for (NSEntityDescription *e in [[_psc managedObjectModel] entitiesForConfiguration: _config]) { CDFreeze(e); if (![_nums objectForKey: e->_name] || ![self cdTab: e]) return YES; for (int i = 0; i < e->_n; i++) { CDProp *p = &e->_p[i]; if (p->transient || p->kind == CDFetched) continue; if (p->kind != CDToMany) { if (![self cdCol: p->name of: e]) return YES; } else { NSRelationshipDescription *r = (id) p->d; if (r->_dest && (!r->_inv || [r->_inv isToMany]) && ![self cdJoin: e rel: r]) return YES; } } }
    return NO;
}
static sqlite3 *openAt(NSURL *u, BOOL ro, NSError **e) {
    sqlite3 *d = NULL; NSString *p = [u path]; BOOL frozen = ro && access([[p stringByDeletingLastPathComponent] fileSystemRepresentation], W_OK) && access([[p stringByAppendingString: @"-wal"] fileSystemRepresentation], F_OK);
    NSString *uri = [NSString stringWithFormat: @"file:%@%@", [[[p stringByReplacingOccurrencesOfString: @"%" withString: @"%25"] stringByReplacingOccurrencesOfString: @"?" withString: @"%3f"] stringByReplacingOccurrencesOfString: @"#" withString: @"%23"], frozen ? @"?immutable=1" : @""];
    int r = sqlite3_open_v2([uri UTF8String], &d, (ro ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE) | SQLITE_OPEN_URI | SQLITE_OPEN_FULLMUTEX, NULL);
    if (r) { if (e) *e = sqlError(d, "Öffnen"); sqlite3_close(d); return NULL; } setup(d); return d;
}
- (BOOL) cdOpen: (NSError **) e {
    BOOL there = [[NSFileManager defaultManager] fileExistsAtPath: [_url path]], null = [[_url path] isEqualToString: @"/dev/null"];
    if (!there && _ro) { if (e) *e = CDError(260, @"The file couldn’t be opened because there is no such file.", nil); return NO; }
    if (null) { if (sqlite3_open_v2(":memory:", &_w, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, NULL)) return NO; setup(_w); }
    else if (!(_w = openAt(_url, _ro, e))) return NO;
    if (!_ro) { NSMutableDictionary *pr = [NSMutableDictionary dictionaryWithObjectsAndKeys: @"WAL", @"journal_mode", @"NORMAL", @"synchronous", nil]; NSDictionary *u = [_opts objectForKey: NSSQLitePragmasOption]; if ([u isKindOfClass: [NSDictionary class]]) [pr addEntriesFromDictionary: u]; for (NSString *k in pr) rows(_w, [NSString stringWithFormat: @"PRAGMA %@=%@", k, [pr objectForKey: k]]); }
    NSArray *md = rows(_w, @"SELECT name FROM sqlite_master WHERE name='Z_METADATA'");
    if ([md count]) {
        sqlite3_stmt *s = prep(_w, @"SELECT Z_UUID, Z_PLIST FROM Z_METADATA"); if (s && sqlite3_step(s) == SQLITE_ROW) {
            NSData *d = [NSData dataWithBytes: sqlite3_column_blob(s, 1) length: sqlite3_column_bytes(s, 1)]; NSDictionary *m = [NSPropertyListSerialization propertyListWithData: d options: 0 format: NULL error: NULL];
            NSDictionary *want = [[_meta copy] autorelease]; [_meta removeAllObjects]; if (m) [_meta addEntriesFromDictionary: m]; [_meta setObject: NSSQLiteStoreType forKey: NSStoreTypeKey]; [self setIdentifier: [NSString stringWithUTF8String: (const char *) sqlite3_column_text(s, 0)]];
            sqlite3_finalize(s); [self cdReadTables];
            NSString *cfg = _config && ![_config hasPrefix: @"PF_"] ? _config : nil; BOOL same = [[_psc managedObjectModel] isConfiguration: cfg compatibleWithStoreMetadata: _meta] && ![self cdMissing];
            if (!same) {
                if ([[_opts objectForKey: @"NSIgnorePersistentStoreVersioningOption"] boolValue] && ![self cdMissing]) {}
                else if (_ro || ![[_opts objectForKey: NSMigratePersistentStoresAutomaticallyOption] boolValue]) { if (e) *e = CDError(CDErrIncompatible, @"The managed object model version used to open the persistent store is incompatible with the one that was used to create the persistent store.", [NSDictionary dictionaryWithObjectsAndKeys: [self metadata], @"metadata", nil]); [self cdClose]; return NO; }
                else { for (NSString *k in [NSArray arrayWithObjects: NSStoreModelVersionHashesKey, NSStoreModelVersionIdentifiersKey, @"ClokeOSHashes", nil]) if ([want objectForKey: k]) [_meta setObject: [want objectForKey: k] forKey: k]; [_tabs removeAllObjects]; if (![self cdSchema: e]) { [self cdClose]; return NO; } [self cdReadTables]; }
            }
        } else { if (s) sqlite3_finalize(s); if (e) *e = CDError(CDErrOpen, @"The store has no metadata.", nil); return NO; }
    } else { if (_ro) { if (e) *e = CDError(CDErrOpen, @"The store is empty.", nil); return NO; } if (![self cdSchema: e]) return NO; [self cdReadTables]; }
    _r = null ? _w : openAt(_url, YES, NULL) ?: _w; // Leser hängen nicht an langen Schreibvorgängen
    return YES;
}
#define READ pthread_mutex_t *mx = _r == _w ? &_mw : &_mr; pthread_mutex_lock(mx)
#define DONE pthread_mutex_unlock(mx)
- (sqlite3_stmt *) cdStmt: (NSString *) sql { NSValue *v = [_stmts objectForKey: sql]; if (v) { sqlite3_stmt *s = [v pointerValue]; sqlite3_reset(s); return s; } sqlite3_stmt *s = prep(_r, sql); if (s) [_stmts setObject: [NSValue valueWithPointer: s] forKey: sql]; return s; }

// --- Lesen --------------------------------------------------------------------------------------
- (NSManagedObjectID *) cdRef: (NSEntityDescription *) d pk: (int64_t) pk { // Ziel einer zu-1-Beziehung; bei Unterentitäten die wirkliche nachsehen
    if ([d->_subs count]) { sqlite3_stmt *s = [self cdStmt: [NSString stringWithFormat: @"SELECT Z_ENT FROM %@ WHERE Z_PK=?1", [self cdTab: d]->name]]; if (s) { sqlite3_bind_int64(s, 1, pk); if (sqlite3_step(s) == SQLITE_ROW) d = [self cdEnt: sqlite3_column_int(s, 0)] ?: d; sqlite3_reset(s); } }
    return CDMakeID(self, d, pk);
}
- (void) cdFill: (NSManagedObject *) o from: (sqlite3_stmt *) s {
    NSEntityDescription *e = o->_e; int *m = [self cdMap: e]; o->_opt = sqlite3_column_int64(s, 2);
    for (int i = 0; i < e->_n; i++) { if (m[i] < 0) continue; CDProp *p = &e->_p[i]; if (p->kind == CDAttr) { id v = newColumn(self, s, m[i], p); [o->_v[i] release]; o->_v[i] = v; } else if (sqlite3_column_type(s, m[i]) != SQLITE_NULL) CDPut(o, i, [self cdRef: ((NSRelationshipDescription *) p->d)->_dest pk: sqlite3_column_int64(s, m[i])]); else CDPut(o, i, nil); }
}
- (BOOL) cdLoad: (NSManagedObject *) o {
    READ; CDTable *t = [self cdTab: o->_e]; BOOL ok = NO; sqlite3_stmt *s = t ? [self cdStmt: [NSString stringWithFormat: @"SELECT %@ FROM %@ t0 WHERE t0.Z_PK=?1", t->cols, t->name]] : NULL;
    if (s) { sqlite3_bind_int64(s, 1, o->_oid->_pk); if (sqlite3_step(s) == SQLITE_ROW) { [self cdFill: o from: s]; ok = YES; } sqlite3_reset(s); } DONE; return ok;
}
- (NSArray *) cdIDs: (NSManagedObject *) o rel: (int) i {
    NSRelationshipDescription *r = (id) o->_e->_p[i].d; NSEntityDescription *d = r->_dest; NSString *t = [self cdTab: d]->name, *sql;
    if (r->_inv && ![r->_inv isToMany]) sql = [NSString stringWithFormat: @"SELECT Z_PK, Z_ENT FROM %@ WHERE %@=?1 ORDER BY Z_PK", t, [self cdCol: r->_inv->_name of: d]];
    else { CDJoin *j = [self cdJoin: o->_e rel: r]; if (!j) return nil; sql = [NSString stringWithFormat: @"SELECT t.Z_PK, t.Z_ENT FROM %@ j JOIN %@ t ON t.Z_PK=j.%@ WHERE j.%@=?1 ORDER BY %@", j->tab, t, j->dst, j->own, j->ord ? [@"j." stringByAppendingString: j->ord] : @"t.Z_PK"]; }
    NSMutableArray *a = [NSMutableArray array]; READ; sqlite3_stmt *s = [self cdStmt: sql];
    if (s) { sqlite3_bind_int64(s, 1, o->_oid->_pk); while (sqlite3_step(s) == SQLITE_ROW) { NSEntityDescription *x = [self cdEnt: sqlite3_column_int(s, 1)] ?: d; [a addObject: CDMakeID(self, x, sqlite3_column_int64(s, 0))]; } sqlite3_reset(s); } DONE; return a;
}
- (NSString *) cdWhere: (NSFetchRequest *) r query: (CDQuery *) k { // " WHERE …" oder ""
    NSString *f = [k entFilter: r->_ent alias: @"t0" sub: r->_sub], *w = r->_pred ? [k pred: r->_pred ent: r->_ent alias: @"t0"] : nil; if (k->bad) w = nil;
    if (f && w) return [NSString stringWithFormat: @" WHERE %@ AND (%@)", f, w]; if (f || w) return [@" WHERE " stringByAppendingString: f ?: w]; return @"";
}
- (NSNumber *) cdCount: (NSFetchRequest *) r {
    if (![self cdTab: r->_ent]) return [NSNumber numberWithInt: 0]; CDQuery *k = [[CDQuery new] autorelease]; k->st = self; NSString *w = [self cdWhere: r query: k]; if (k->bad) return nil;
    NSNumber *n = nil; READ; sqlite3_stmt *s = prep(_r, [NSString stringWithFormat: @"SELECT COUNT(*) FROM %@ t0%@", [self cdTab: r->_ent]->name, w]); if (s && sqlite3_step(s) == SQLITE_ROW) n = [NSNumber numberWithLongLong: sqlite3_column_int64(s, 0)]; sqlite3_finalize(s); DONE; return n;
}
static id anyColumn(sqlite3_stmt *s, int i) { switch (sqlite3_column_type(s, i)) { case SQLITE_INTEGER: return [NSNumber numberWithLongLong: sqlite3_column_int64(s, i)]; case SQLITE_FLOAT: return [NSNumber numberWithDouble: sqlite3_column_double(s, i)]; case SQLITE_TEXT: return [NSString stringWithUTF8String: (const char *) sqlite3_column_text(s, i)]; case SQLITE_BLOB: return [NSData dataWithBytes: sqlite3_column_blob(s, i) length: sqlite3_column_bytes(s, i)]; } return nil; }
- (NSArray *) cdDicts: (NSFetchRequest *) r query: (CDQuery *) k where: (NSString *) w order: (NSString *) ord tail: (NSString *) tail {
    NSEntityDescription *e = r->_ent; NSMutableArray *cols = [NSMutableArray array], *keys = [NSMutableArray array], *props = [NSMutableArray array]; NSArray *want = r->_props; if (![want count]) want = [[e attributesByName] allKeys];
    for (id p in want) {
        NSString *n = [p isKindOfClass: [NSString class]] ? p : [p name]; __block NSString *c = nil; CDProp *cp = NULL;
        if ([p isKindOfClass: [NSExpressionDescription class]]) {
            NSExpression *x = ((NSExpressionDescription *) p)->_expr; NSString *f = [x expressionType] == NSFunctionExpressionType ? [x function] : nil, *g = [[NSDictionary dictionaryWithObjectsAndKeys: @"COUNT", @"count:", @"SUM", @"sum:", @"MIN", @"min:", @"MAX", @"max:", @"AVG", @"average:", nil] objectForKey: f ?: @""];
            if (g) { [k value: [[x arguments] objectAtIndex: 0] ent: e alias: @"t0" all: NO then: ^(NSString *s) { c = [NSString stringWithFormat: @"%@(%@)", g, s]; return s; }]; } else [k value: x ent: e alias: @"t0" all: NO then: ^(NSString *s) { c = s; return s; }];
        } else { NSArray *pc = [n componentsSeparatedByString: @"."]; if (hasMany(pc, e)) return nil; [k path: pc ent: e alias: @"t0" all: NO then: ^(NSString *s) { c = s; return s; }]; NSEntityDescription *x = e; for (NSString *y in pc) { int i = CDIndex(x, y); if (i < 0) break; cp = &x->_p[i]; if (cp->kind == CDAttr) break; x = ((NSRelationshipDescription *) cp->d)->_dest; } }
        if (k->bad || !c) return nil; [cols addObject: c]; [keys addObject: n]; [props addObject: [NSValue valueWithPointer: cp]];
    }
    NSMutableArray *g = [NSMutableArray array]; for (id p in r->_group) { [k path: [[p isKindOfClass: [NSString class]] ? p : [p name] componentsSeparatedByString: @"."] ent: e alias: @"t0" all: NO then: ^(NSString *s) { [g addObject: s]; return s; }]; } if (k->bad) return nil;
    NSString *sql = [NSString stringWithFormat: @"SELECT %@%@ FROM %@ t0%@%@%@%@", r->_distinct ? @"DISTINCT " : @"", [cols componentsJoinedByString: @","], [self cdTab: e]->name, w, [g count] ? [@" GROUP BY " stringByAppendingString: [g componentsJoinedByString: @","]] : @"", ord, tail];
    NSMutableArray *a = [NSMutableArray array]; READ; sqlite3_stmt *s = prep(_r, sql);
    while (s && sqlite3_step(s) == SQLITE_ROW) { NSMutableDictionary *d = [NSMutableDictionary dictionary]; for (int i = 0; i < (int) [keys count]; i++) { CDProp *p = [[props objectAtIndex: i] pointerValue]; id v = !p ? anyColumn(s, i) : p->kind == CDAttr ? [newColumn(self, s, i, p) autorelease] : sqlite3_column_type(s, i) == SQLITE_NULL ? nil : [self cdRef: ((NSRelationshipDescription *) p->d)->_dest pk: sqlite3_column_int64(s, i)]; if (v) [d setObject: v forKey: [keys objectAtIndex: i]]; } [a addObject: d]; }
    sqlite3_finalize(s); DONE; return a;
}
- (NSArray *) cdFetch: (NSFetchRequest *) r ctx: (NSManagedObjectContext *) c all: (BOOL) all exact: (BOOL *) exact error: (NSError **) e {
    CDTable *t = [self cdTab: r->_ent]; if (!t) return [NSArray array];
    CDQuery *k = [[CDQuery new] autorelease]; k->st = self; NSString *w = [self cdWhere: r query: k], *ord = [r->_sort count] ? [k order: r->_sort ent: r->_ent alias: @"t0"] : nil; if (k->bad) all = YES; *exact = !k->bad;
    NSString *o = ord ? [@" ORDER BY " stringByAppendingString: ord] : @"", *tail = all || (!r->_limit && !r->_offset) ? @"" : [NSString stringWithFormat: @" LIMIT %lld OFFSET %lu", r->_limit ? (long long) r->_limit : -1LL, (unsigned long) r->_offset];
    if (r->_rt == 2 && !all) { NSArray *a = [self cdDicts: r query: k where: w order: o tail: tail]; if (a) return a; k->bad = NO; *exact = NO; tail = @""; }
    BOOL slim = r->_rt == 1 || r->_batch > 0 || !r->_vals;
    NSString *sql = [NSString stringWithFormat: @"SELECT %@ FROM %@ t0%@%@%@", slim ? @"t0.Z_PK,t0.Z_ENT,t0.Z_OPT" : t->cols, t->name, w, o, tail];
    if (getenv("CLOKE_COREDATA_SQL")) NSLog(@"CoreData: sql: %@", [sql length] > 1500 ? [sql substringToIndex: 1500] : sql);
    NSMutableArray *a = [NSMutableArray array]; READ; sqlite3_stmt *s = prep(_r, sql); if (!s) { if (e) *e = sqlError(_r, "Holen"); DONE; return nil; }
    int rc; while ((rc = sqlite3_step(s)) == SQLITE_ROW) {
        NSEntityDescription *x = [self cdEnt: sqlite3_column_int(s, 1)] ?: r->_ent; NSManagedObjectID *i = CDMakeID(self, x, sqlite3_column_int64(s, 0)); NSManagedObject *m = [c objectWithID: i];
        if (m->_f & CDF_GONE) m->_f &= ~CDF_GONE;
        if (!slim && !(m->_f & (CDF_UPD | CDF_DEL | CDF_INS))) {
            if (!m->_v) { CDAlloc(m); m->_f |= CDF_FIRING; [self cdFill: m from: s]; m->_f &= ~CDF_FIRING; [m awakeFromFetch]; }
            else if (m->_opt != sqlite3_column_int64(s, 2)) { [self cdFill: m from: s]; for (int q = 0; q < x->_n; q++) if (x->_p[q].kind == CDToMany && !x->_p[q].transient) CDPut(m, q, CDUnloaded); }
        }
        [a addObject: m];
    }
    if (rc != SQLITE_DONE) { if (e) *e = sqlError(_r, "Holen"); a = nil; } sqlite3_finalize(s); DONE; return a;
}

// --- Schreiben ----------------------------------------------------------------------------------
- (int64_t) cdNextPK: (NSEntityDescription *) e {
    pthread_mutex_lock(&_mw); int n = [self cdNum: CDRoot(e)]; int64_t v = 0;
    sqlite3_stmt *s = prep(_w, [NSString stringWithFormat: @"UPDATE Z_PRIMARYKEY SET Z_MAX=Z_MAX+1 WHERE Z_ENT=%d RETURNING Z_MAX", n]); if (s && sqlite3_step(s) == SQLITE_ROW) { v = sqlite3_column_int64(s, 0); while (sqlite3_step(s) == SQLITE_ROW) {} } sqlite3_finalize(s); pthread_mutex_unlock(&_mw); return v;
}
static NSArray *constraints(NSEntityDescription *e) { NSMutableArray *a = [NSMutableArray array]; for (; e; e = e->_super) for (id u in e->_unique) { NSMutableArray *l = [NSMutableArray array]; for (id y in [u isKindOfClass: [NSArray class]] ? u : [NSArray arrayWithObject: u]) [l addObject: [y isKindOfClass: [NSString class]] ? y : [y name]]; if ([l count]) [a addObject: l]; } return a; }
- (BOOL) cdSave: (NSManagedObjectContext *) c ins: (NSSet *) ins upd: (NSSet *) upd del: (NSSet *) del error: (NSError **) err {
    pthread_mutex_lock(&_mw); NSUInteger policy = [c->_policy isKindOfClass: [NSMergePolicy class]] ? ((NSMergePolicy *) c->_policy)->_type : 0; BOOL ok = run(_w, @"BEGIN IMMEDIATE"); NSError *e = ok ? nil : sqlError(_w, "BEGIN");
    CFMutableDictionaryRef pk = CFDictionaryCreateMutable(NULL, 0, NULL, NULL); NSMutableDictionary *max = [NSMutableDictionary dictionary]; NSMutableSet *adopt = [NSMutableSet set], *skip = [NSMutableSet set]; NSMutableDictionary *st = [NSMutableDictionary dictionary]; NSMutableDictionary *seen = [NSMutableDictionary dictionary];
    #define PK(o) ((int64_t) (long) CFDictionaryGetValue(pk, o) ?: (o)->_oid->_pk)
    sqlite3_stmt *(^get)(NSString *) = ^(NSString *sql) { NSValue *v = [st objectForKey: sql]; sqlite3_stmt *s = [v pointerValue]; if (s) { sqlite3_reset(s); return s; } s = prep(_w, sql); if (s) [st setObject: [NSValue valueWithPointer: s] forKey: sql]; return s; };
    // gelöschte zuerst, damit ihre eindeutigen Werte frei werden
    for (NSManagedObject *o in ok ? del : nil) {
        sqlite3_stmt *s = get([NSString stringWithFormat: @"DELETE FROM %@ WHERE Z_PK=?1", [self cdTab: o->_e]->name]); sqlite3_bind_int64(s, 1, o->_oid->_pk); if (sqlite3_step(s) != SQLITE_DONE) { ok = NO; e = sqlError(_w, "DELETE"); break; }
        for (int i = 0; i < o->_e->_n; i++) { CDProp *p = &o->_e->_p[i]; if (p->kind != CDToMany || p->transient) continue; NSRelationshipDescription *r = (id) p->d; if (r->_inv && ![r->_inv isToMany]) continue; CDJoin *j = [self cdJoin: o->_e rel: r]; if (!j) continue; s = get([NSString stringWithFormat: @"DELETE FROM %@ WHERE %@=?1", j->tab, j->own]); sqlite3_bind_int64(s, 1, o->_oid->_pk); sqlite3_step(s); }
    }
    // Schlüssel vergeben, Eindeutigkeit prüfen
    for (NSSet *set in [NSArray arrayWithObjects: ins, upd, nil]) for (NSManagedObject *o in set) {
        if (!ok) break; int64_t found = 0; BOOL isNew = set == ins;
        for (NSArray *u in constraints(o->_e)) {
            BOOL ch = isNew, null = NO; NSMutableArray *vs = [NSMutableArray array]; for (NSString *n in u) { int i = CDIndex(o->_e, n); id v = CDGet(o, i); if (!v) null = YES; else [vs addObject: v]; if (!isNew && o->_snap && o->_snap[i] != v && ![o->_snap[i] isEqual: v]) ch = YES; } if (!ch || null) continue;
            NSString *sk = [NSString stringWithFormat: @"%@|%@|%@", CDRoot(o->_e)->_name, u, vs]; NSManagedObject *twin = [seen objectForKey: sk]; if (twin && policy) { [skip addObject: o]; CFDictionarySetValue(pk, o, (void *) (long) PK(twin)); found = -1; break; } if (isNew) [seen setObject: o forKey: sk];
            NSMutableArray *w = [NSMutableArray array]; for (NSUInteger i = 0; i < [u count]; i++) [w addObject: [NSString stringWithFormat: @"%@=?%lu", [self cdCol: [u objectAtIndex: i] of: o->_e], (unsigned long) i + 1]];
            sqlite3_stmt *s = get([NSString stringWithFormat: @"SELECT Z_PK FROM %@ WHERE %@", [self cdTab: o->_e]->name, [w componentsJoinedByString: @" AND "]]); if (!s) continue; for (NSUInteger i = 0; i < [u count]; i++) bind(s, (int) i + 1, &o->_e->_p[CDIndex(o->_e, [u objectAtIndex: i])], [vs objectAtIndex: i]);
            int64_t f = sqlite3_step(s) == SQLITE_ROW ? sqlite3_column_int64(s, 0) : 0; sqlite3_reset(s); if (!f || (!isNew && f == o->_oid->_pk)) continue;
            if (!policy || !isNew) { ok = NO; NSConstraintConflict *x = [[NSConstraintConflict new] autorelease]; x->_constraint = [u copy]; x->_objs = [[NSArray alloc] initWithObjects: o, nil]; x->_vals = [[NSDictionary alloc] initWithObjects: vs forKeys: u]; e = CDError(CDErrConstraint, @"Could not merge changes.", [NSDictionary dictionaryWithObject: [NSArray arrayWithObject: x] forKey: @"conflictList"]); break; }
            found = f; break;
        }
        if (!ok || found == -1) continue;
        if (found) { CFDictionarySetValue(pk, o, (void *) (long) found); [adopt addObject: o]; if (policy == 1 || policy == 4) [skip addObject: o]; continue; }
        if (!isNew || !o->_oid->_temp) continue;
        NSString *k = CDRoot(o->_e)->_name; int64_t n = [[max objectForKey: k] longLongValue];
        if (!n) for (NSArray *r in rows(_w, [NSString stringWithFormat: @"SELECT MAX(IFNULL((SELECT Z_MAX FROM Z_PRIMARYKEY WHERE Z_ENT=%d),0), IFNULL((SELECT MAX(Z_PK) FROM %@),0))", [self cdNum: CDRoot(o->_e)], [self cdTab: o->_e]->name])) n = [[r objectAtIndex: 0] longLongValue];
        [max setObject: [NSNumber numberWithLongLong: ++n] forKey: k]; CFDictionarySetValue(pk, o, (void *) (long) n);
    }
    for (NSSet *set in [NSArray arrayWithObjects: ins, upd, nil]) for (NSManagedObject *o in set) {
        if (!ok) break; if ([skip containsObject: o]) continue; NSAutoreleasePool *pool = [NSAutoreleasePool new]; NSEntityDescription *en = o->_e; CDTable *t = [self cdTab: en]; int *m = [self cdMap: en], idx[en->_n + 1], n = 0; BOOL isNew = set == ins, up = !isNew || [adopt containsObject: o];
        if (!o->_v) { [pool release]; continue; }
        for (int i = 0; i < en->_n; i++) { if (m[i] < 0) continue; id v = o->_v[i], s = o->_snap ? o->_snap[i] : nil; if (isNew ? v == nil : !o->_snap || v == s || (en->_p[i].kind == CDAttr && [v isEqual: s])) continue; if (!isNew && en->_p[i].kind == CDToOne) { NSManagedObjectID *a = [v isKindOfClass: [NSManagedObject class]] ? ((NSManagedObject *) v)->_oid : v, *b = [s isKindOfClass: [NSManagedObject class]] ? ((NSManagedObject *) s)->_oid : s; if (a && [a isEqual: b]) continue; } idx[n++] = i; }
        if (n || !up) {
            NSMutableString *q = [NSMutableString string];
            if (up) { [q appendFormat: @"UPDATE %@ SET Z_OPT=IFNULL(Z_OPT,0)+1", t->name]; for (int i = 0; i < n; i++) [q appendFormat: @",Z%@=?%d", [en->_p[idx[i]].name uppercaseString], i + 2]; [q appendString: @" WHERE Z_PK=?1"]; if (!isNew && !policy) [q appendFormat: @" AND Z_OPT=?%d", n + 2]; }
            else { NSMutableString *vs = [NSMutableString string]; [q appendFormat: @"INSERT INTO %@ (Z_PK,Z_ENT,Z_OPT", t->name]; for (int i = 0; i < n; i++) { [q appendFormat: @",Z%@", [en->_p[idx[i]].name uppercaseString]]; [vs appendFormat: @",?%d", i + 2]; } [q appendFormat: @") VALUES(?1,%d,1%@)", [self cdNum: en], vs]; }
            sqlite3_stmt *s = get(q); if (!s) { ok = NO; e = [sqlError(_w, "Sichern") retain]; [pool release]; [e autorelease]; break; }
            sqlite3_bind_int64(s, 1, PK(o)); for (int i = 0; i < n; i++) { CDProp *p = &en->_p[idx[i]]; id v = o->_v[idx[i]]; if (p->kind == CDAttr) bind(s, i + 2, p, v); else if (!v) sqlite3_bind_null(s, i + 2); else if ([v isKindOfClass: [NSManagedObjectID class]]) sqlite3_bind_int64(s, i + 2, ((NSManagedObjectID *) v)->_pk); else sqlite3_bind_int64(s, i + 2, PK((NSManagedObject *) v)); }
            if (up && !isNew && !policy) sqlite3_bind_int64(s, n + 2, o->_opt);
            int rc = sqlite3_step(s); sqlite3_reset(s);
            if (rc != SQLITE_DONE) { ok = NO; e = [sqlError(_w, "Sichern") retain]; } else if (up && !isNew && !policy && !sqlite3_changes(_w)) { ok = NO; NSMergeConflict *x = [[NSMergeConflict new] autorelease]; x->_obj = [o retain]; x->_old = (NSUInteger) o->_opt; e = [CDError(CDErrMerge, @"Could not merge changes.", [NSDictionary dictionaryWithObject: [NSArray arrayWithObject: x] forKey: @"conflictList"]) retain]; }
            if (!ok) { [pool release]; [e autorelease]; break; }
        }
        for (NSNumber *kn in o->_delta) { // n:m-Verknüpfungen; bei 1:n steht der Verweis in der Zeile der Gegenseite
            int i = [kn intValue]; NSRelationshipDescription *r = (id) en->_p[i].d; if (en->_p[i].transient || (r->_inv && ![r->_inv isToMany])) continue; CDJoin *j = [self cdJoin: en rel: r]; if (!j) continue; CDDelta *d = [o->_delta objectForKey: kn];
            sqlite3_stmt *s; for (NSManagedObject *x in d->rem) { s = get([NSString stringWithFormat: @"DELETE FROM %@ WHERE %@=?1 AND %@=?2", j->tab, j->own, j->dst]); sqlite3_bind_int64(s, 1, PK(o)); sqlite3_bind_int64(s, 2, PK(x)); sqlite3_step(s); }
            for (NSManagedObject *x in d->add) { s = get([NSString stringWithFormat: @"INSERT OR IGNORE INTO %@ (%@,%@) VALUES(?1,?2)", j->tab, j->own, j->dst]); sqlite3_bind_int64(s, 1, PK(o)); sqlite3_bind_int64(s, 2, PK(x)); if (sqlite3_step(s) != SQLITE_DONE) { ok = NO; e = sqlError(_w, "Verknüpfen"); break; } }
            if (j->ord && en->_p[i].ordered && o->_v[i] != CDUnloaded) { int n = 0; for (NSManagedObject *x in o->_v[i]) { s = get([NSString stringWithFormat: @"UPDATE %@ SET %@=?3 WHERE %@=?1 AND %@=?2", j->tab, j->ord, j->own, j->dst]); sqlite3_bind_int64(s, 1, PK(o)); sqlite3_bind_int64(s, 2, PK(x)); sqlite3_bind_int(s, 3, 1024 * ++n); sqlite3_step(s); } }
        }
        [e retain]; [pool release]; [e autorelease];
    }
    for (NSString *k in ok ? max : nil) run(_w, [NSString stringWithFormat: @"UPDATE Z_PRIMARYKEY SET Z_MAX=%lld WHERE Z_NAME=%@", [[max objectForKey: k] longLongValue], q(k)]);
    for (NSValue *v in [st allValues]) sqlite3_finalize([v pointerValue]);
    if (ok) { if (!run(_w, @"COMMIT")) { ok = NO; e = sqlError(_w, "COMMIT"); } } if (!ok) run(_w, @"ROLLBACK");
    if (ok) {
        for (NSManagedObject *o in ins) { int64_t n = (long) CFDictionaryGetValue(pk, o); if (n) { NSManagedObjectID *i = CDMakeID(self, o->_e, n); if (![skip containsObject: o]) [(id) c cdRekey: o to: i]; else { CFDictionaryRemoveValue(c->_reg, o->_oid); [i retain]; [o->_oid release]; o->_oid = i; } } o->_opt = 1; }
        for (NSManagedObject *o in upd) o->_opt++;
        for (NSManagedObject *o in adopt) { sqlite3_stmt *s = prep(_w, [NSString stringWithFormat: @"SELECT Z_OPT FROM %@ WHERE Z_PK=%lld", [self cdTab: o->_e]->name, o->_oid->_pk]); if (s && sqlite3_step(s) == SQLITE_ROW) o->_opt = sqlite3_column_int64(s, 0); sqlite3_finalize(s); }
    }
    CFRelease(pk); pthread_mutex_unlock(&_mw); if (!ok && err) *err = e ?: CDError(CDErrSave, @"An error occurred while saving.", nil); return ok;
}

// --- Stapel -------------------------------------------------------------------------------------
- (NSEntityDescription *) cdE: (NSString *) n { NSEntityDescription *e = [[[_psc managedObjectModel] entitiesByName] objectForKey: n]; if (e) CDFreeze(e); return e; }
- (id) cdBatch: (NSPersistentStoreRequest *) rq ctx: (NSManagedObjectContext *) c error: (NSError **) err {
    if (_ro) { if (err) *err = CDError(513, @"The persistent store is read-only.", nil); return nil; }
    NSUInteger policy = [c->_policy isKindOfClass: [NSMergePolicy class]] ? ((NSMergePolicy *) c->_policy)->_type : 0, type = [rq requestType]; NSMutableArray *ids = [NSMutableArray array]; long long cnt = 0; BOOL ok = YES; NSError *e = nil; NSPersistentStoreResult *res; NSUInteger rt;
    pthread_mutex_lock(&_mw); if (!run(_w, @"BEGIN IMMEDIATE")) { e = sqlError(_w, "BEGIN"); pthread_mutex_unlock(&_mw); if (err) *err = e; return nil; }
    if (type == 5) {
        NSBatchInsertRequest *b = (id) rq; rt = b->_rt; res = [[NSBatchInsertResult new] autorelease]; NSEntityDescription *en = [self cdE: b->_ent ? b->_ent->_name : b->_entName]; CDTable *t = [self cdTab: en]; NSMutableDictionary *st = [NSMutableDictionary dictionary]; int *m = [self cdMap: en]; NSArray *uq = constraints(en);
        int64_t pk = 0; for (NSArray *r in rows(_w, [NSString stringWithFormat: @"SELECT MAX(IFNULL((SELECT Z_MAX FROM Z_PRIMARYKEY WHERE Z_ENT=%d),0), IFNULL((SELECT MAX(Z_PK) FROM %@),0))", [self cdNum: CDRoot(en)], t->name])) pk = [[r objectAtIndex: 0] longLongValue];
        for (NSUInteger row = 0; ok; row++) {
            NSAutoreleasePool *pool = [NSAutoreleasePool new]; NSDictionary *d; BOOL stop = NO;
            if (b->_dict) { d = [NSMutableDictionary dictionary]; stop = b->_dict((id) d); } else if (b->_mo) { NSManagedObject *o = [[[en->_cls alloc] initWithEntity: en insertIntoManagedObjectContext: nil] autorelease]; stop = b->_mo(o); NSMutableDictionary *x = [NSMutableDictionary dictionary]; for (int i = 0; i < en->_n; i++) if (en->_p[i].kind == CDAttr && o->_v[i]) [x setObject: o->_v[i] forKey: en->_p[i].name]; d = x; } else { stop = row >= [b->_objs count]; d = stop ? nil : [b->_objs objectAtIndex: row]; }
            if (stop) { [pool release]; break; }
            int idx[en->_n + 1], n = 0; id vals[en->_n + 1]; NSMutableString *key = [NSMutableString string];
            for (int i = 0; i < en->_n; i++) { CDProp *p = &en->_p[i]; if (m[i] < 0) continue; id v = [d objectForKey: p->name], df = p->kind == CDAttr ? ((NSAttributeDescription *) p->d)->_default : nil; BOOL given = v != nil; if (!v) v = df; if (!v) continue; idx[n] = i; vals[n++] = v; [key appendFormat: @"%d%c", i, given ? ',' : ';']; }
            sqlite3_stmt *s = [[st objectForKey: key] pointerValue];
            if (!s) {
                NSMutableString *co = [NSMutableString string], *vs = [NSMutableString string], *up = [NSMutableString string]; for (int i = 0; i < n; i++) { NSString *cn = [@"Z" stringByAppendingString: [en->_p[idx[i]].name uppercaseString]]; [co appendFormat: @",%@", cn]; [vs appendFormat: @",?%d", i + 2]; if ([d objectForKey: en->_p[idx[i]].name]) [up appendFormat: @",%@=excluded.%@", cn, cn]; }
                NSMutableString *sql = [NSMutableString stringWithFormat: @"INSERT INTO %@ (Z_PK,Z_ENT,Z_OPT%@) VALUES(?1,%d,1%@)", t->name, co, [self cdNum: en], vs];
                for (NSArray *u in uq) { NSMutableArray *k = [NSMutableArray array]; for (NSString *x in u) [k addObject: [self cdCol: x of: en]]; if (policy == 2 || policy == 3) [sql appendFormat: @" ON CONFLICT(%@) DO UPDATE SET Z_OPT=Z_OPT+1%@", [k componentsJoinedByString: @","], up]; else if (policy) [sql appendFormat: @" ON CONFLICT(%@) DO NOTHING", [k componentsJoinedByString: @","]]; }
                [sql appendString: @" RETURNING Z_PK"]; s = prep(_w, sql); if (!s) { ok = NO; e = [sqlError(_w, "Einfügen") retain]; [pool release]; break; } [st setObject: [NSValue valueWithPointer: s] forKey: key];
            }
            sqlite3_bind_int64(s, 1, ++pk); for (int i = 0; i < n; i++) { CDProp *p = &en->_p[idx[i]]; if (p->kind == CDAttr) bind(s, i + 2, p, vals[i]); else sqlite3_bind_int64(s, i + 2, [vals[i] isKindOfClass: [NSManagedObject class]] ? ((NSManagedObject *) vals[i])->_oid->_pk : ((NSManagedObjectID *) vals[i])->_pk); }
            int rc; int64_t got = 0; while ((rc = sqlite3_step(s)) == SQLITE_ROW) got = sqlite3_column_int64(s, 0); sqlite3_reset(s);
            if (rc != SQLITE_DONE) { ok = NO; e = [CDError((rc & 0xff) == SQLITE_CONSTRAINT ? CDErrConstraint : CDErrSave, [NSString stringWithUTF8String: sqlite3_errmsg(_w)], nil) retain]; }
            else { if (got != pk) pk--; if (got) { cnt++; if (rt == 1) [ids addObject: [NSNumber numberWithLongLong: got]]; } }
            [pool release];
        }
        [e autorelease]; for (NSValue *v in [st allValues]) sqlite3_finalize([v pointerValue]); if (ok) run(_w, [NSString stringWithFormat: @"UPDATE Z_PRIMARYKEY SET Z_MAX=%lld WHERE Z_ENT=%d", pk, [self cdNum: CDRoot(en)]]);
        NSMutableArray *o = [NSMutableArray array]; for (NSNumber *n in ids) [o addObject: CDMakeID(self, en, [n longLongValue])]; ids = o;
        res->_res = [rt == 0 ? (id) [NSNumber numberWithBool: ok] : rt == 1 ? (id) ids : [NSNumber numberWithLongLong: cnt] retain]; res->_rt = rt;
    } else {
        NSFetchRequest *f; NSBatchUpdateRequest *u = nil;
        if (type == 6) { u = (id) rq; rt = u->_rt; res = [[NSBatchUpdateResult new] autorelease]; f = [[[NSFetchRequest alloc] initWithEntityName: u->_entName] autorelease]; f->_sub = u->_sub; [f setPredicate: u->_pred]; }
        else { NSBatchDeleteRequest *d = (id) rq; rt = d->_rt; res = [[NSBatchDeleteResult new] autorelease]; f = [[d->_req copy] autorelease]; }
        NSEntityDescription *en = [self cdE: f->_ent ? f->_ent->_name : f->_entName]; [f setEntity: en]; CDTable *t = [self cdTab: en]; CDQuery *k = [[CDQuery new] autorelease]; k->st = self; NSString *w = [self cdWhere: f query: k];
        if (k->bad) { run(_w, @"ROLLBACK"); pthread_mutex_unlock(&_mw); if (err) *err = CDError(134060, @"Unsupported predicate", nil); return nil; }
        if ((type == 6 && rt == 1) || (type == 7 && rt == 1)) { sqlite3_stmt *s = prep(_w, [NSString stringWithFormat: @"SELECT t0.Z_PK,t0.Z_ENT FROM %@ t0%@", t->name, w]); while (s && sqlite3_step(s) == SQLITE_ROW) [ids addObject: CDMakeID(self, [self cdEnt: sqlite3_column_int(s, 1)] ?: en, sqlite3_column_int64(s, 0))]; sqlite3_finalize(s); }
        if (type == 6) {
            NSMutableString *set = [NSMutableString string]; NSMutableArray *bv = [NSMutableArray array];
            for (id key in u->_props) { NSString *n = [key isKindOfClass: [NSString class]] ? key : [key name]; int i = CDIndex(en, n); if (i < 0) continue; id v = [u->_props objectForKey: key]; NSString *cn = [self cdCol: n of: en];
                if ([v isKindOfClass: [NSExpression class]] && ![k isConst: v]) { NSString *x = [k value: v ent: en alias: t->name all: NO then: ^(NSString *s) { return s; }]; [set appendFormat: @",%@=%@", cn, x]; continue; }
                if ([v isKindOfClass: [NSExpression class]]) v = [v constantValue]; if ([v isKindOfClass: [NSManagedObject class]] || [v isKindOfClass: [NSManagedObjectID class]]) { [set appendFormat: @",%@=%@", cn, [k lit: v]]; continue; } [bv addObject: [NSArray arrayWithObjects: [NSNumber numberWithInt: i], v ?: [NSNull null], nil]]; [set appendFormat: @",%@=?%lu", cn, (unsigned long) [bv count]]; }
            sqlite3_stmt *s = prep(_w, [w length] ? [NSString stringWithFormat: @"UPDATE %@ SET Z_OPT=IFNULL(Z_OPT,0)+1%@ WHERE Z_PK IN (SELECT t0.Z_PK FROM %@ t0%@)", t->name, set, t->name, w] : [NSString stringWithFormat: @"UPDATE %@ SET Z_OPT=IFNULL(Z_OPT,0)+1%@", t->name, set]); if (!s || k->bad) ok = NO; else { for (NSUInteger i = 0; i < [bv count]; i++) bind(s, (int) i + 1, &en->_p[[[[bv objectAtIndex: i] objectAtIndex: 0] intValue]], [[bv objectAtIndex: i] objectAtIndex: 1]); ok = sqlite3_step(s) == SQLITE_DONE; cnt = sqlite3_changes(_w); } if (!ok) e = sqlError(_w, "Stapel-Ändern"); sqlite3_finalize(s);
        } else {
            NSString *sel = [NSString stringWithFormat: @"(SELECT t0.Z_PK FROM %@ t0%@%@)", t->name, w, f->_limit ? [NSString stringWithFormat: @" LIMIT %lu", (unsigned long) f->_limit] : @""];
            run(_w, @"DROP TABLE IF EXISTS temp.CDDEL"); ok = run(_w, [@"CREATE TEMP TABLE CDDEL AS SELECT * FROM " stringByAppendingString: sel]);
            for (int i = 0; i < en->_n; i++) { CDProp *p = &en->_p[i]; if (p->kind == CDAttr || p->kind == CDFetched || p->transient) continue; NSRelationshipDescription *r = (id) p->d; if (!r->_dest) continue; if (r->_inv && ![r->_inv isToMany]) { NSString *ic = [self cdCol: r->_inv->_name of: r->_dest]; if (ic) run(_w, r->_rule == CDCascade ? [NSString stringWithFormat: @"DELETE FROM %@ WHERE %@ IN (SELECT Z_PK FROM temp.CDDEL)", [self cdTab: r->_dest]->name, ic] : [NSString stringWithFormat: @"UPDATE %@ SET %@=NULL WHERE %@ IN (SELECT Z_PK FROM temp.CDDEL)", [self cdTab: r->_dest]->name, ic, ic]); } else if (p->kind == CDToMany) { CDJoin *j = [self cdJoin: en rel: r]; if (j) run(_w, [NSString stringWithFormat: @"DELETE FROM %@ WHERE %@ IN (SELECT Z_PK FROM temp.CDDEL)", j->tab, j->own]); } }
            ok = ok && run(_w, [NSString stringWithFormat: @"DELETE FROM %@ WHERE Z_PK IN (SELECT Z_PK FROM temp.CDDEL)", t->name]); cnt = sqlite3_changes(_w); if (!ok) e = sqlError(_w, "Stapel-Löschen"); run(_w, @"DROP TABLE IF EXISTS temp.CDDEL");
        }
        res->_res = [rt == 0 ? (id) [NSNumber numberWithBool: ok] : rt == 1 ? (id) ids : [NSNumber numberWithLongLong: cnt] retain]; res->_rt = rt;
    }
    if (ok && !run(_w, @"COMMIT")) { ok = NO; e = sqlError(_w, "COMMIT"); } if (!ok) run(_w, @"ROLLBACK");
    pthread_mutex_unlock(&_mw); if (!ok) { if (err) *err = e; return nil; } return res;
}
@end

NSDictionary *CDSQLMetadata(NSURL *u, NSError **e) {
    sqlite3 *d = openAt(u, YES, e); if (!d) return nil; NSMutableDictionary *m = nil; sqlite3_stmt *s = prep(d, @"SELECT Z_UUID, Z_PLIST FROM Z_METADATA");
    if (s && sqlite3_step(s) == SQLITE_ROW) { m = [NSMutableDictionary dictionaryWithDictionary: [NSPropertyListSerialization propertyListWithData: [NSData dataWithBytes: sqlite3_column_blob(s, 1) length: sqlite3_column_bytes(s, 1)] options: 0 format: NULL error: NULL] ?: [NSDictionary dictionary]]; [m setObject: NSSQLiteStoreType forKey: NSStoreTypeKey]; [m setObject: [NSString stringWithUTF8String: (const char *) sqlite3_column_text(s, 0)] forKey: NSStoreUUIDKey]; }
    sqlite3_finalize(s); sqlite3_close(d); if (!m && e) *e = CDError(CDErrOpen, @"The file is not a Core Data store.", nil); return m;
}
BOOL CDSQLSetMetadata(NSURL *u, NSDictionary *m, NSError **e) {
    sqlite3 *d = openAt(u, NO, e); if (!d) return NO; NSMutableDictionary *x = [NSMutableDictionary dictionaryWithDictionary: m]; NSString *id_ = [m objectForKey: NSStoreUUIDKey]; [x removeObjectForKey: NSStoreUUIDKey]; [x removeObjectForKey: NSStoreTypeKey]; NSData *p = [NSPropertyListSerialization dataWithPropertyList: x format: NSPropertyListBinaryFormat_v1_0 options: 0 error: NULL];
    sqlite3_stmt *s = prep(d, @"UPDATE Z_METADATA SET Z_PLIST=?1, Z_UUID=IFNULL(?2,Z_UUID)"); BOOL ok = NO; if (s && p) { sqlite3_bind_blob(s, 1, [p bytes], (int) [p length], SQLITE_TRANSIENT); if (id_) sqlite3_bind_text(s, 2, [id_ UTF8String], -1, SQLITE_TRANSIENT); ok = sqlite3_step(s) == SQLITE_DONE; } sqlite3_finalize(s); sqlite3_close(d); return ok;
}
BOOL CDSQLCopy(NSURL *a, NSURL *b, NSError **e) {
    sqlite3 *s = openAt(a, YES, e), *d = s ? openAt(b, NO, e) : NULL; BOOL ok = NO; if (d) { sqlite3_backup *k = sqlite3_backup_init(d, "main", s, "main"); if (k) { ok = sqlite3_backup_step(k, -1) == SQLITE_DONE; sqlite3_backup_finish(k); } if (!ok && e) *e = sqlError(d, "Kopieren"); sqlite3_close(d); } if (s) sqlite3_close(s); return ok;
}

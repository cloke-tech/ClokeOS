/* NSCache wie auf dem Mac. Gehört zu CoreFoundation und ersetzt Darlings NSCache.m.
 * Darlings Fassung forderte bei jedem setObject: alle verwerfbaren Inhalte (NSDiscardableContent) zum Wegwerfen auf und kopierte dafür den ganzen
 * Bestand. In Logic Pro verlor der Mixer damit jedes gerade gezeichnete Teil sofort wieder und zeichnete ohne Ende.
 * Regeln (am Mac gemessen, compat-Test cch): ohne Grenze bleibt alles; über einer Grenze geht zuerst, was am längsten nicht benutzt wurde, wobei mehrfach
 * benutzte Einträge länger bleiben; der Delegate hört von jedem Hinauswurf (auch beim Ersetzen und beim Freigeben des Caches), danach
 * bekommt verwerfbarer Inhalt discardContentIfPossible. Speicherdruck gibt es hier nicht. */
#include <CoreFoundation/CoreFoundation.h>
#import <Foundation/Foundation.h>
#include <pthread.h>
#include <stdlib.h>

typedef struct Entry { struct Entry *prev, *next; id key, obj; NSUInteger cost; unsigned uses; BOOL discardable; } Entry;
typedef struct { pthread_mutex_t lock; Entry cold, hot; NSUInteger count, cost, countLimit, costLimit; } State;   // Listenköpfe: next = am längsten unbenutzt
#define ST ((State *) _discardableObjects)

static void unlink_(Entry *e) { e->prev->next = e->next; e->next->prev = e->prev; }
static void append(Entry *head, Entry *e) { e->prev = head->prev; e->next = head; head->prev->next = e; head->prev = e; }
// Eintrag aus Verzeichnis und Liste nehmen und an die Kette der Hinausgeworfenen hängen
static void take(CFMutableDictionaryRef d, State *s, Entry *e, Entry ***tail) { unlink_(e); CFDictionaryRemoveValue(d, e->key); s->count--; s->cost -= e->cost; e->next = NULL; **tail = e; *tail = &e->next; }
static void trim(CFMutableDictionaryRef d, State *s, Entry *keep, Entry ***tail) {
    while ((s->countLimit && s->count > s->countLimit) || (s->costLimit && s->cost > s->costLimit)) {
        Entry *e = s->cold.next; if (e == keep) e = e->next;
        if (e == &s->cold) { e = s->hot.next; if (e == keep) e = e->next; if (e == &s->hot) e = keep; }
        if (!e) break;
        if (e == keep) keep = NULL;
        take(d, s, e, tail);
    }
}

@implementation NSCache
- (id) init {
    if ((self = [super init])) {
        State *s = calloc(1, sizeof *s); pthread_mutexattr_t a; pthread_mutexattr_init(&a); pthread_mutexattr_settype(&a, PTHREAD_MUTEX_RECURSIVE); pthread_mutex_init(&s->lock, &a); pthread_mutexattr_destroy(&a);
        s->cold.prev = s->cold.next = &s->cold; s->hot.prev = s->hot.next = &s->hot; _discardableObjects = (id) s; _evictsContent = YES; _cacheName = [@"" copy];
        _objects = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks, NULL);
    }
    return self;
}
// ohne Sperre: Delegate und Freigaben dürfen den Cache wieder benutzen
- (void) clkEvict: (Entry *) e {
    for (Entry *n; e; e = n) {
        n = e->next; if (_delegateHas.willEvictObject) [_delegate cache: self willEvictObject: e->obj];
        if (e->discardable) [e->obj discardContentIfPossible];
        [e->obj release]; [e->key release]; free(e);
    }
}
- (void) dealloc {
    if (ST) { [self removeAllObjects]; CFRelease(_objects); pthread_mutex_destroy(&ST->lock); free(ST); _discardableObjects = nil; }
    [_cacheName release]; [super dealloc];
}
- (NSString *) name { return [[_cacheName retain] autorelease]; }
- (void) setName: (NSString *) n { NSString *o = _cacheName; _cacheName = n ? [n copy] : [@"" copy]; [o release]; }
- (BOOL) evictsObjectsWithDiscardedContent { return _evictsContent; }
- (void) setEvictsObjectsWithDiscardedContent: (BOOL) f { _evictsContent = f; }
- (id) delegate { return _delegate; }
- (void) setDelegate: (id) d { _delegate = d; _delegateHas.willEvictObject = [d respondsToSelector: @selector(cache:willEvictObject:)]; }
- (NSUInteger) countLimit { return ST->countLimit; }
- (NSUInteger) totalCostLimit { return ST->costLimit; }
- (void) clkLimit: (NSUInteger *) p to: (NSUInteger) n { Entry *out = NULL, **tail = &out; pthread_mutex_lock(&ST->lock); *p = n; trim(_objects, ST, NULL, &tail); pthread_mutex_unlock(&ST->lock); [self clkEvict: out]; }
- (void) setCountLimit: (NSUInteger) n { [self clkLimit: &ST->countLimit to: n]; }
- (void) setTotalCostLimit: (NSUInteger) n { [self clkLimit: &ST->costLimit to: n]; }

- (id) objectForKey: (id) key {
    if (!key) return nil;
    Entry *e = NULL, *out = NULL, **tail = &out; id o = nil; pthread_mutex_lock(&ST->lock);
    if (CFDictionaryGetValueIfPresent(_objects, key, (const void **) &e)) {
        if (e->discardable && _evictsContent && [e->obj isContentDiscarded]) take(_objects, ST, e, &tail);
        else { o = [e->obj retain]; unlink_(e); if (e->uses < 2) e->uses++; append(e->uses > 1 ? &ST->hot : &ST->cold, e); }
    }
    pthread_mutex_unlock(&ST->lock); if (out) [self clkEvict: out]; return [o autorelease];
}
- (void) setObject: (id) o forKey: (id) key { [self setObject: o forKey: key cost: 0]; }
- (void) setObject: (id) o forKey: (id) key cost: (NSUInteger) cost {
    if (!key) return;
    if (!o) [NSException raise: NSInvalidArgumentException format: @"*** -[NSCache setObject:forKey:cost:]: attempt to insert nil value (key: %@)", key];
    Entry *e = NULL, *out = NULL, **tail = &out; id same = nil; BOOL discardable = [o conformsToProtocol: @protocol(NSDiscardableContent)]; pthread_mutex_lock(&ST->lock);
    if (CFDictionaryGetValueIfPresent(_objects, key, (const void **) &e)) {
        if (e->obj == o) { ST->cost += cost - e->cost; e->cost = cost; same = o; } else { take(_objects, ST, e, &tail); e = NULL; }
    }
    if (!same) {
        e = calloc(1, sizeof *e); e->key = [key retain]; e->obj = [o retain]; e->cost = cost; e->discardable = discardable;
        CFDictionarySetValue(_objects, key, e); append(&ST->cold, e); ST->count++; ST->cost += cost;
    }
    trim(_objects, ST, e, &tail); pthread_mutex_unlock(&ST->lock); if (out) [self clkEvict: out];
}
- (void) removeObjectForKey: (id) key {
    if (!key) return;
    Entry *e = NULL, *out = NULL, **tail = &out; pthread_mutex_lock(&ST->lock);
    if (CFDictionaryGetValueIfPresent(_objects, key, (const void **) &e)) take(_objects, ST, e, &tail);
    pthread_mutex_unlock(&ST->lock); if (out) [self clkEvict: out];
}
- (void) removeAllObjects {
    Entry *out = NULL, **tail = &out; pthread_mutex_lock(&ST->lock);
    while (ST->cold.next != &ST->cold) take(_objects, ST, ST->cold.next, &tail);
    while (ST->hot.next != &ST->hot) take(_objects, ST, ST->hot.next, &tail);
    pthread_mutex_unlock(&ST->lock); [self clkEvict: out];
}
@end

# ClokeOS: NSNotificationCenter wie bei Apple (mit macapps-Test auf dem Mac verglichen):
# - Beobachter werden schwach gehalten. Bisher ging eine Meldung an freigegebene Beobachter ins Leere (Absturz in objc_msgSend, Logic Pro nach dem Schließen des Startfensters).
# - removeObserver:name:object: mit name nil entfernte nichts; nil steht für "alle".
# - Meldungen ohne Absender gingen auch an Beobachter, die auf ein bestimmtes Objekt warten.
# - Beobachter, die während einer Meldung entfernt werden, bekommen diese nicht mehr.
/^#import <pthread.h>$/a\
\
extern id objc_initWeakOrNil(id *location, id obj);\
extern id objc_loadWeakRetained(id *location);\
extern void objc_destroyWeak(id *location);
/^	void \(\^_block\)\(NSNotification \*note\);$/a\
	id _weak;       /* schwacher Verweis auf _observer; _observer selbst dient nur dem Vergleich */\
	BOOL _isWeak;   /* NO bei Klassen und Objekten, die keine schwachen Verweise erlauben */\
@public\
	volatile BOOL _gone;   /* abgemeldet oder Beobachter freigegeben */
/^        _observer = observer;$/a\
        _isWeak = observer != nil \&\& !object_isClass(observer) \&\& objc_initWeakOrNil(\&_weak, observer) != nil;
/^    \[_name release\];$/i\
    if (_isWeak)\
        objc_destroyWeak(\&_weak);
/^        \[_observer performSelector:_selector withObject:notif\];$/c\
        id target = _isWeak ? objc_loadWeakRetained(\&_weak) : _observer;\
        if (target == nil)\
            _gone = YES;\
        else\
            ((void (*)(id, SEL, NSNotification *))objc_msgSend)(target, _selector, notif);\
        if (_isWeak)\
            [target release];
/^#import <Foundation\/NSNotification.h>$/i\
#import <objc/runtime.h>\
#import <objc/message.h>
/^- \(void\)postNotification:\(NSNotification \*\)notification$/,/^\}$/c\
- (void)postNotification:(NSNotification *)notification\
{\
    NSString *name = [notification name];\
    id object = [notification object];\
    BOOL dead = NO;\
\
    pthread_mutex_lock(\&_observersLock);\
    NSArray *observers = [_observers copy];\
    pthread_mutex_unlock(\&_observersLock);\
\
    for (_NSNotificationObserver *observer in observers)\
    {\
        NSString *wanted = observer.name;\
        id obj = observer.object;\
        if (observer->_gone || (obj != nil \&\& obj != object) || (wanted != nil \&\& wanted != name \&\& ![wanted isEqualToString:name]))\
            continue;\
        [observer postNotification:notification];\
        if (observer->_gone)\
            dead = YES;\
    }\
    [observers release];\
    if (dead)\
    {\
        pthread_mutex_lock(\&_observersLock);\
        [_observers removeObjectsAtIndexes:[_observers indexesOfObjectsPassingTest:^BOOL(_NSNotificationObserver *o, NSUInteger idx, BOOL *stop) {\
            return o->_gone;\
        }]];\
        pthread_mutex_unlock(\&_observersLock);\
    }\
}
/^        return notifObserver == observer \|\| notifObserver.observer == observer;$/c\
        BOOL match = observer != nil \&\& (notifObserver == observer || notifObserver.observer == observer);\
        if (match)\
            notifObserver->_gone = YES;\
        return match;
/^        BOOL matchesObject = YES;$/,/^        return notifObserver.observer == observer && matchesObject/c\
        /* nil steht für alle; ein Beobachter ohne Namen bleibt, wenn ein Name genannt ist */\
        BOOL match = observer != nil \&\& (notifObserver == observer || notifObserver.observer == observer)\
            \&\& (anObject == nil || notifObserver.object == anObject) \&\& (aName == nil || [notifObserver.name isEqualToString:aName]);\
        if (match)\
            notifObserver->_gone = YES;\
        return match;

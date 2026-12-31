// Ruhige Hauptschleife für Programme ohne Menü (Dock, Menüleiste, Anmeldung, pddecor)
//
// PDs NSApplication versucht bei ihnen alle halbe Sekunde, ein Menü an die Menüleiste zu melden: _publishMainMenu kehrt bei LSUIElement
// sofort zurück, der Merker pdMenuNeedsPublish bleibt gesetzt und begrenzt jedes Warten auf 0,5 s. Fünf Programme wecken so zehnmal
// in der Sekunde einen Rechner, der nichts tut. Hier dieselbe Schleife ohne Menü. Fehlt PDs AppKit einmal eine der benutzten
// Methoden, bleibt es bei seiner eigenen.

#import <AppKit/AppKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#include <pthread.h>

void CLQuietAgent(void);
extern void _dispatch_main_queue_callback_4CF(void *);

@interface NSApplication (PDLoop)
- (void)_checkForReleasedWindows;
- (void)_checkForAppActivation;
- (void)_displayAllWindowsIfNeeded;
@end
@interface NSObject (PDDisplay)
+ (id)currentDisplay;
- (NSEvent *)nextEventMatchingMask:(NSUInteger)mask untilDate:(NSDate *)until inMode:(NSString *)mode dequeue:(BOOL)dequeue;
+ (NSEvent *)_runLocalMonitors:(NSEvent *)event;
@end

enum { PDSystemEvent = 62 };        // NSAppKitSystem in PDs NSEvent.h: weckt nur, ist für niemanden bestimmt
static Class displayClass;
static Ivar currentEvent;

static NSEvent *nextEvent(NSApplication *app, SEL cmd, NSUInteger mask, NSDate *until, NSString *mode, BOOL dequeue)
{
    NSEvent *event = nil;

    do {
        NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];

        event = nil;
        if (pthread_main_np())
            _dispatch_main_queue_callback_4CF(NULL);
        @try {
            [app _checkForReleasedWindows];
            [[app windows] makeObjectsPerformSelector:@selector(_makeSureIsOnAScreen)];
            [app _checkForAppActivation];
            [app _displayAllWindowsIfNeeded];
            event = [[displayClass currentDisplay] nextEventMatchingMask:mask untilDate:until inMode:mode dequeue:dequeue];
            if ([event type] == PDSystemEvent)
                event = nil;
            else if (dequeue && event != nil)
                event = [NSEvent _runLocalMonitors:event];
            [event retain];
        } @catch (NSException *e) {
            [app reportException:e];
        }
        [pool release];
    } while (event == nil && [until timeIntervalSinceNow] > 0);

    if (event != nil) {
        NSEvent *old = object_getIvar(app, currentEvent);

        object_setIvar(app, currentEvent, [event retain]);
        [old release];
    }
    return [event autorelease];
}

// AppKit gibt jedem Programm ein Menü mit "Beenden". Cmd+Q auf dem Sperrbildschirm beendete so die Anmeldung und mit ihr die
// gesperrte Sitzung samt offener Arbeit. Diese Programme beendet nur, wer sie gestartet hat, mit einem Signal
static void stay(NSApplication *app, SEL cmd, id sender)
{
}

void CLQuietAgent(void)
{
    SEL next = @selector(nextEventMatchingMask:untilDate:inMode:dequeue:);
    Method m = class_getInstanceMethod([NSApplication class], next);

    class_replaceMethod([NSApplication class], @selector(terminate:), (IMP)stay, "v@:@");
    displayClass = NSClassFromString(@"NSDisplay");
    currentEvent = class_getInstanceVariable([NSApplication class], "_currentEvent");
    if (m == NULL || currentEvent == NULL || ![displayClass respondsToSelector:@selector(currentDisplay)] ||
        ![displayClass instancesRespondToSelector:next] || ![NSEvent respondsToSelector:@selector(_runLocalMonitors:)] ||
        ![NSWindow instancesRespondToSelector:@selector(_makeSureIsOnAScreen)] ||
        ![NSApplication instancesRespondToSelector:@selector(_checkForReleasedWindows)] ||
        ![NSApplication instancesRespondToSelector:@selector(_checkForAppActivation)] ||
        ![NSApplication instancesRespondToSelector:@selector(_displayAllWindowsIfNeeded)])
        return;
    method_setImplementation(m, (IMP)nextEvent);
}

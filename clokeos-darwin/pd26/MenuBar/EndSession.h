// EndSession.h - Abmelden, Neustart und Ausschalten: nachfragen, Programme beenden (sie dürfen nach dem Sichern fragen), dann erst handeln
#import <Foundation/Foundation.h>

typedef enum { EndLogOut, EndRestart, EndShutDown, EndRecovery } EndKind;

@interface EndSession : NSObject
+ (EndSession *)shared;
// die laufenden Programme als { pid, name }
@property (nonatomic, copy) NSArray *(^programs)(void);
- (void)begin:(EndKind)kind ask:(BOOL)ask;
// Meldungen anderer Programme: org.clokeos.end.{logout,restart,shutdown,recovery}. Der Zustand 0 fragt nach; mit dem Schlüssel der
// Sitzung hat der Absender das schon getan
- (void)listen;
@end

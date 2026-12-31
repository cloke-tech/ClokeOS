// Was Programme aus anderen Bibliotheken erwarten und diese noch nicht liefern: clokeos-ipa lässt solche Symbole flach suchen, also auch hier
#import <Foundation/Foundation.h>
#define X __attribute__((visibility("default")))
X NSString *const NSItemProviderErrorDomain = @"NSItemProviderErrorDomain";
X void AudioServicesPlaySystemSound(unsigned int s) {}      // Systemtöne hat ClokeOS für iOS-Programme noch nicht
// CoreData führt keinen Änderungsverlauf: Programme bekommen eine leere Liste
@interface NSPersistentHistoryResult : NSObject @end
@implementation NSPersistentHistoryResult - (id)result { return @[]; } - (NSInteger)resultType { return 0; } @end
@interface NSPersistentHistoryTransaction : NSObject @end
@implementation NSPersistentHistoryTransaction @end

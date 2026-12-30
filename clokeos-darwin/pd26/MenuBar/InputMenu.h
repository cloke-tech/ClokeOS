// InputMenu.h - ClokeOS: Tastaturmenü der Menüleiste wie unter macOS, zu sehen ab zwei Tastaturen
#import <AppKit/AppKit.h>

@interface InputMenu : NSObject
+ (InputMenu *)shared;
- (void)toggleAtX:(CGFloat)x;       // öffnet unter dem Zeichen, dessen linke Kante bei x liegt, oder schließt
- (BOOL)isOpen;
- (void)close;
@end

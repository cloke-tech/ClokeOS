// private methods of PureDarwin's AppKit that its Dock and menu bar use
#import <AppKit/AppKit.h>
@interface NSAppearance (PDPrivate)
- (BOOL)_isDark;
@end
// PureDarwin's AppKit hat NSDesktopWindowLevel (INT32_MIN + 25), Apples SDK nicht
#ifndef NSDesktopWindowLevel
#define NSDesktopWindowLevel ((NSWindowLevel)(INT32_MIN + 25))   /* wie in PureDarwins NSWindow.h */
#endif
// PureDarwins AppKit zählt NSTextAlignment auf arm64 wie auf Intel (rechts 1, Mitte 2), Apples SDK dort umgekehrt
#ifdef __arm64__
#define NSTextAlignmentCenter ((NSTextAlignment)2)
#define NSTextAlignmentRight ((NSTextAlignment)1)
#endif

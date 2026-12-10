// private methods of PureDarwin's AppKit that its Dock and menu bar use
#import <AppKit/AppKit.h>
@interface NSAppearance (PDPrivate)
- (BOOL)_isDark;
@end
// PureDarwin's AppKit hat NSDesktopWindowLevel (INT32_MIN + 25), Apples SDK nicht
#ifndef NSDesktopWindowLevel
#define NSDesktopWindowLevel ((NSWindowLevel)(INT32_MIN + 25))   /* wie in PureDarwins NSWindow.h */
#endif

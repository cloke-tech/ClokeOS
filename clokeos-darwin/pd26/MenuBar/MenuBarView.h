/*
 * MenuBarView.h - draws the bar and pops up the menus.
 *
 * Copyright (c) 2026 The PureDarwin Project
 *
 * SPDX-License-Identifier: MPL-2.0 OR BSD-2-Clause
 */

#import <AppKit/AppKit.h>
#import "Battery.h"

#define MenuBarHeight 26

@class MenuBarView;

@protocol MenuBarViewDelegate
- (void)menuBarView:(MenuBarView *)view pickedPath:(NSArray *)path;
@end

void CKDrawKeyboardMark(NSString *mark, NSRect r, NSColor *color);

@interface MenuBarView : NSView <NSTextFieldDelegate> {
    id<MenuBarViewDelegate> _delegate;
    NSDictionary *_menuData;
    NSMutableArray *_titleRects;
    NSImage *_beak;
    NSArray *_status;       // Namen der Zeichen rechts, von links nach rechts
    CKBattery _battery;
    BOOL _percent;          // Akkustand auch als Zahl
    NSString *_clockNow, *_shown;   // der Uhrtext, und was Uhr und Akku zuletzt gezeigt haben
    NSTimer *_next;
    NSInteger _open;
    NSPanel *_lookoutWindow;
    NSTextField *_lookoutField;
    NSMutableArray *_lookoutResults;
    NSInteger _lookoutSelection;
    BOOL _ntStrip;   // ClokeOS NT-Modus: nur die Menüs des Programms, als Leiste am Fenster wie unter Windows 11
}

- (void)setDelegate:(id<MenuBarViewDelegate>)delegate;
- (void)setMenuData:(NSDictionary *)menuData;
- (void)tick:(NSTimer *)timer;
- (void)setNTStrip:(BOOL)on;
// Cmd+Leertaste: öffnet die Suche oder schließt sie wieder
- (void)toggleLookout;

@end

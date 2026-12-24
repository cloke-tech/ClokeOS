/*
 * SettingsView.h - the Settings window: sidebar with search, panes, their pages.
 *
 * Copyright (c) 2026 The PureDarwin Project
 *
 * SPDX-License-Identifier: MPL-2.0 OR BSD-2-Clause
 */

#import <AppKit/AppKit.h>

// eine Fläche, die auf Klick und Ziehen antwortet, bei jedem Zeichnen neu angelegt
@interface SettingsHit : NSObject {
@public
    NSRect rect;
    void (^block)(NSPoint, BOOL);
}
@end

@class CLField;

@interface SettingsView : NSView {
    NSString *_pane;
    NSMutableArray *_history, *_forward;
    BOOL _shown;                 // die erste Seite ist geöffnet
    NSMutableString *_search;
    CLField *_searchField;
    CGFloat _scroll, _sideScroll;
    CGFloat _contentHeight, _sideHeight;
    NSMutableArray *_hits;       // Fläche rechts, um SIDE_W verschoben
    NSMutableArray *_sideHits;   // Seitenleiste und Kopfzeile, in Fensterkoordinaten
    id _drag;
    NSString *_message;
    NSArray *_daemons;
    NSArray *_kexts;
    NSMutableArray *_bootArgs;
    NSArray *_savedBootArgs;
    NSArray *_displayModes;
    BOOL _wifiDetails;
    NSTimer *_wifiScan;
    NSArray *_accounts;
    NSArray *_groups;
    NSString *_authUser, *_authPassword;
}
- (void)showPane:(NSString *)pane;
- (IBAction)goBack:(id)sender;
- (IBAction)goForward:(id)sender;
- (IBAction)goHome:(id)sender;
- (IBAction)find:(id)sender;
@end

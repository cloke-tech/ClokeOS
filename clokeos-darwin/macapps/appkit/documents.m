/* NSDocument: Änderungsstand aus dem Rückgängig-Verlauf und die Speichern-Frage wie bei macOS (Tests und, cl). Cocotron zählte neue Schritte nicht mit
 * (der Code war auskommentiert), ein geändertes Dokument ging deshalb ohne Nachfrage zu. */
#import <AppKit/AppKit.h>
#import <objc/runtime.h>

@interface NSButton (ClkDestructive)
- (void) setHasDestructiveAction: (BOOL) f;
@end
@interface NSObject (ClkEditors)
- (void) discardEditing;
@end

static void answer(id delegate, SEL sel, NSDocument *d, BOOL ok, void *info) {
    if (delegate && sel && [delegate respondsToSelector: sel]) ((void (*)(id, SEL, id, BOOL, void *)) [delegate methodForSelector: sel])(delegate, sel, d, ok, info);
}

@implementation NSDocument (ClkDocuments)
- (void) updateChangeCount: (NSDocumentChangeType) t {
    switch ((int) t & 0xff) {   /* 256: verwerfbar, zählt trotzdem als Änderung */
    case NSChangeDone: case NSChangeRedone: _changeCount++; break;
    case NSChangeUndone: _changeCount--; break;
    case NSChangeCleared: _changeCount = 0; [self _updateFileModificationDate]; break;
    case NSChangeReadOtherContents: _changeCount++; break;
    }
    BOOL edited = [self isDocumentEdited];
    for (NSWindowController *c in _windowControllers) [c setDocumentEdited: edited];
}
- (BOOL) hasUnautosavedChanges { return [self isDocumentEdited]; }

- (void) _undoManagerDidRedoChange: (NSNotification *) note { [self updateChangeCount: NSChangeRedone]; }
- (void) _undoManagerDidCloseGroup: (NSNotification *) note {
    NSUndoManager *u = [note object];
    if ([u groupingLevel] == 0 && ![u isUndoing] && ![u isRedoing]) [self updateChangeCount: NSChangeDone];
}

/* die Frage läuft im Ablauf von canCloseDocumentWithDelegate:, nicht schon hier */
- (BOOL) windowShouldClose: (id) sender { return YES; }

- (void) canCloseDocumentWithDelegate: (id) delegate shouldCloseSelector: (SEL) sel contextInfo: (void *) info {
    if (![self isDocumentEdited]) { answer(delegate, sel, self, YES, info); return; }
    NSString *path = [[self fileURL] path], *name = path ? [path lastPathComponent] : [self displayName];
    NSAlert *a = [[NSAlert new] autorelease];
    if (path) {
        [a setMessageText: [NSString stringWithFormat: @"Do you want to save the changes made to the document “%@”?", name]];
        [a setInformativeText: @"Your changes will be lost if you don’t save them."];
    } else {
        [a setMessageText: [NSString stringWithFormat: @"Do you want to keep this new document “%@”?", name]];
        [a setInformativeText: @"You can choose to save your changes, or delete this document immediately. You can’t undo this action."];
    }
    [a addButtonWithTitle: @"Save"];
    NSButton *no = [a addButtonWithTitle: path ? @"Don’t Save" : @"Delete"];
    [no setHasDestructiveAction: YES];
    [no setKeyEquivalent: @"d"];
    [no setKeyEquivalentModifierMask: NSCommandKeyMask];
    [a addButtonWithTitle: @"Cancel"];
    [self retain];
    [delegate retain];
    void (^done)(NSInteger) = ^(NSInteger r) {
        if (r == NSAlertFirstButtonReturn) [self saveDocumentWithDelegate: delegate didSaveSelector: sel contextInfo: info];
        else if (r == NSAlertSecondButtonReturn) {
            for (id e in [[_activeEditors copy] autorelease]) if ([e respondsToSelector: @selector(discardEditing)]) [e discardEditing];
            answer(delegate, sel, self, YES, info);
        } else answer(delegate, sel, self, NO, info);
        [delegate release];
        [self release];
    };
    NSWindow *w = [_windowControllers count] ? [self windowForSheet] : nil;
    if (w && [w isVisible] && ![w isMiniaturized] && [w attachedSheet] == nil) [a beginSheetModalForWindow: w completionHandler: done];
    else done([a runModal]);
}
@end

# ClokeOS: schwache Verweise, die beim Freigeben des Ziels nil werden (appkit/weakrefs.m)
s/(^|\n)(@implementation NSTextField)$/\1void ClkWeakStore(id owner, id *slot, id value);\
\2/
s/(^|\n)( *)_(delegate|dataSource|target|windowController) = ([^;]+);/\1\2ClkWeakStore(self, (id *) \&_\3, \4);/
# ClokeOS: gerahmte Felder sind rundes, durchscheinendes Glas; darunter muss die Fläche dahinter neu gemalt werden
s/^    return \[_cell drawsBackground\] \|\| \[_cell isBezeled\];$/    return [_cell drawsBackground] \&\& ![_cell isBezeled] \&\& ![_cell isBordered] \&\& ((NSColor *) [_cell backgroundColor]).alphaComponent >= 1;/
/^#import <AppKit\/NSCursor.h>$/i\
#import <AppKit/NSColor.h>
s/^    NSLog\(@"NSTextField initWithCoder"\);$//
# Textfeld ohne eigene Aktion: Return geht wie auf dem Mac an das Fenster (Standardknopf)
/^- \(void\) textDidEndEditing: \(NSNotification \*\) note \{$/,/^\}$/{
s/^    if \(movement == NSReturnTextMovement \|\|$/    if (movement == NSReturnTextMovement \&\& [self action] == NULL) {\
        NSEvent *ev = [NSApp currentEvent];\
        if ([ev type] == NSKeyDown)\
            [[self window] performKeyEquivalent: ev];\
    } else if (movement == NSReturnTextMovement ||/
}

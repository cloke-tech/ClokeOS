1i\
#import "clkclusters.h"
# ClokeOS: schwache Verweise, die beim Freigeben des Ziels nil werden (appkit/weakrefs.m)
s/(^|\n)(@implementation NSTextView)$/\1void ClkWeakStore(id owner, id *slot, id value);\
\2/
s/(^|\n)( *)_(delegate|dataSource|target|windowController) = ([^;]+);/\1\2ClkWeakStore(self, (id *) \&_\3, \4);/
# ClokeOS: Ist Text markiert, gibt es keine Einfügemarke; der Zeitgeber zeichnete trotzdem alle halbe Sekunde ein leeres Rechteck und
# schickte das ganze Fenster neu.
s/^    if \(\[self shouldDrawInsertionPoint\]\)$/    if ([self shouldDrawInsertionPoint] \&\& [self selectedRange].length == 0)/
# ClokeOS: Einfügemarke, Auswahl und Löschen gehen über ganze Zeichen (Emoji, Buchstabe mit Vokalzeichen; appkit/clusters.m)
/^- \(void\) moveForward: sender \{$/,/^\}$/s/^        range\.location\+\+;$/        range.location = ClkStep([self string], range.location, YES);/
/^- \(void\) moveForwardAndModifySelection: sender \{$/,/^\}$/{
s/^            range\.length\+\+;$/            range.length = ClkStep(string, NSMaxRange(range), YES) - range.location;/
s/^        range\.location\+\+;$/        NSUInteger clk_end = NSMaxRange(range);\
        range.location = MIN(ClkStep(string, range.location, YES), clk_end);/
s/^        range\.length--;$/        range.length = clk_end - range.location;/
}
/^- \(void\) moveBackward: sender \{$/,/^\}$/s/^        range\.location--;$/        range.location = ClkStep([self string], range.location, NO);/
/^- \(void\) moveBackwardAndModifySelection: sender \{$/,/^\}$/{
s/^            range\.location--;$/            NSUInteger clk_end = NSMaxRange(range);\
            range.location = ClkStep([self string], range.location, NO);/
s/^            range\.length\+\+;$/            range.length = clk_end - range.location;/
s/^        range\.length--;$/        range.length = MAX(ClkStep([self string], NSMaxRange(range), NO), range.location) - range.location;/
}
/^- \(void\) deleteForward: sender \{$/,/^\}$/s/^        range\.length = 1;$/        range.length = MAX(ClkStep([self string], range.location, YES) - range.location, 1);/
/^- \(void\) deleteBackward: sender \{$/,/^\}$/{
s/^            range\.location--;$/            NSUInteger clk_end = range.location;\
            range.location = ClkDeleteStart([self string], clk_end);/
s/^( *)1\)$/\1clk_end - range.location)/
s/NSMakeRange\(range\.location, 1\)$/NSMakeRange(range.location, clk_end - range.location)/
}
/^- \(void\) setSelectedRange: \(NSRange\) range$/,/^\}$/s/^    NSArray \*ranges =$/    range = ClkSnapRange([self string], range);\
&/

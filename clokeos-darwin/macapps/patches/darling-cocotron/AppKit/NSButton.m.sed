# ClokeOS: wie bei Apple gespiegelt (compat-Test flipt); Zellen fremder Programme rechnen fest damit
/^#if 0$/,/^#endif$/d
s/^@implementation NSButton$/&\
\
- (BOOL) isFlipped {\
    return YES;\
}/
# Return und Enter (Ziffernblock) lösen beide den Standardknopf aus, versteckte Knöpfe reagieren nicht (am Mac geprüft, Test ret)
/^- \(BOOL\) performKeyEquivalent: \(NSEvent \*\) event \{$/,/^\}$/{
s/^    if \(!\[self isEnabled\]\)$/    if (![self isEnabled] || [self isHiddenOrHasHiddenAncestor])/
s/if \(\[key isEqualToString: characters\]\) \{/extern BOOL ClkKeyMatches(NSString *, NSUInteger, NSString *, NSUInteger);\
        if (ClkKeyMatches(key, [self keyEquivalentModifierMask], characters, modifiers) || ([key isEqualToString: @"\\r"] \&\& [characters isEqualToString: @"\\003"])) {/
}

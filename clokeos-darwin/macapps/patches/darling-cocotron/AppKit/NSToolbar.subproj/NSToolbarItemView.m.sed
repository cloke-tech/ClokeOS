# ClokeOS: Größenänderungen kommen wie bei Apple über setFrameSize: (siehe NSView.m.sed)
/^- \(void\) setFrame: \(NSRect\) frame \{$/,/^\}$/{
s/^- \(void\) setFrame: \(NSRect\) frame \{$/- (void) setFrameSize: (NSSize) size {/
s/^    \[super setFrame: frame\];$/    [super setFrameSize: size];/
}
# ClokeOS: die Auswahl zeichnet der Eintrag selbst (macapps/appkit/toolbar.m)
s/^@implementation NSToolbarItemView$/@interface NSToolbarItem (ClkToolbar)\
- (BOOL) clkPlain;\
@end\
@implementation NSToolbarItemView/
s/^    if \(\[\[_toolbarItem itemIdentifier\]$/    if (![_toolbarItem clkPlain] \&\& [[_toolbarItem itemIdentifier]/

# ClokeOS: Textfläche wie bei NSTextFieldCell (siehe dort)
s/^    NSRect titleRect = \[self titleRectForBounds: frame\];$/    NSRect titleRect = [self _clkTextRectForBounds: frame];/
s/^@implementation NSSecureTextFieldCell$/@interface NSTextFieldCell (ClkTextRect)\
- (NSRect) _clkTextRectForBounds: (NSRect) rect;\
@end\
\
&/

# ClokeOS: bestimmter Fortschritt als Kreis, vorher ein rotes Rechteck mit "FIXME" (appkit/glass.m)
s/^@implementation NSProgressIndicator$/@interface NSProgressIndicator (ClkRing)\
- (void) clkRing;\
@end\
&/
s/^            \[\[NSColor redColor\] set\];$/            [self clkRing];/
s/^            NSRectFill\(\[self bounds\]\);$//

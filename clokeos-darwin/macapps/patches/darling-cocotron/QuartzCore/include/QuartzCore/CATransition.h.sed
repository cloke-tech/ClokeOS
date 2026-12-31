# bei Apple float, siehe CAMediaTiming.h.sed
s/^    CGFloat _(start|end)Progress;$/    float _\1Progress;/
s/^@property CGFloat (start|end)Progress;$/@property float \1Progress;/

# ClokeOS: beide stehen mit Freigabe des Speichers in appkit/cgmore.m
/^COREGRAPHICS_EXPORT CGDataProviderRef$/,/^\}$/d
/^COREGRAPHICS_EXPORT CFDataRef CGDataProviderCopyData\(/,/^\}$/d

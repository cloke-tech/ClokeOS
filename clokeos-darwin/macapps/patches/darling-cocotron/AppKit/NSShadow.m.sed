# -set rief ein CGColorRef, das es nicht gibt, und gab die (geliehene) Farbe frei
s/\[_color CGColorRef\]/[_color CGColor]/
/^    CGColorRelease\(color\);$/d

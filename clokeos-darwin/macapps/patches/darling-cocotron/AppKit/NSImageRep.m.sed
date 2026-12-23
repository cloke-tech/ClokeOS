# ClokeOS: Dateien mit "@2x"/"@3x" im Namen: imageRepsWithContentsOfFile:/URL: liefern wie bei Apple Darstellungen in Punkten (Pixel / Faktor; Test
# repx). imageRepWithContentsOf… (Einzahl) und imageRepsWithData: lassen die Pixelgröße. Logic Pros Asset-Verwaltung lädt so ihre 1673 @2x-Bilder:
# Pegelanzeige, Drehknöpfe und Spursymbole waren doppelt so groß.
s/^@implementation NSImageRep$/NSArray *_clkScaledReps(NSArray *reps, NSString *path) {\
    NSString *base = [[path lastPathComponent] stringByDeletingPathExtension];\
    CGFloat f = [base hasSuffix: @"@2x"] ? 2 : [base hasSuffix: @"@3x"] ? 3 : 1;\
    if (f > 1)\
        for (NSImageRep *rep in reps) {\
            NSSize z = [rep size];\
            if ([rep pixelsWide] > 0 \&\& z.width == [rep pixelsWide] \&\& z.height == [rep pixelsHigh])\
                [rep setSize: NSMakeSize(z.width \/ f, z.height \/ f)];\
        }\
    return reps;\
}\
\
&/
/^\+ \(NSArray \*\) imageRepsWithContentsOfFile: \(NSString \*\) path \{$/,/^\}$/s/^( +)return (\[class imageRepsWith.*\]);$/\1return _clkScaledReps(\2, path);/
/^\+ \(NSArray \*\) imageRepsWithContentsOfURL: \(NSURL \*\) url \{$/,/^\}$/s/^( +)return (\[class imageRepsWith.*\]);$/\1return _clkScaledReps(\2, [url path]);/

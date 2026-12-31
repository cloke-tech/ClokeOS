# ClokeOS: drawInRect:fromRect:operation:fraction:respectFlipped:hints: (die übliche Zeichenmethode neuerer Programme) war ein STUB, der
# respectFlipped überging: in gekippten Ansichten standen Bilder auf dem Kopf. Jetzt wird bei respectFlipped in einem gekippten Kontext um
# das Zielrechteck gespiegelt; hints zählen nicht.
/^     respectFlipped: \(BOOL\) respectFlipped$/,/^\}$/{
s/^    printf\("STUB %s\\n", __PRETTY_FUNCTION__\);$/    NSGraphicsContext *clk_gc = [NSGraphicsContext currentContext];\n    CGContextRef clk_cg = [clk_gc graphicsPort];\n    BOOL clk_flip = respectFlipped \&\& clk_cg != NULL \&\& [clk_gc isFlipped];\n    if (clk_flip) {\n        CGContextSaveGState(clk_cg);\n        CGContextTranslateCTM(clk_cg, 0, NSMinY(rect) + NSMaxY(rect));\n        CGContextScaleCTM(clk_cg, 1, -1);\n    }/
s/^            fraction: fraction\];$/            fraction: fraction];\n    if (clk_flip)\n        CGContextRestoreGState(clk_cg);/
}
# … CLOKE_BUTTON_TRACE=1: die ersten 3000 Aufrufe mit Bildgröße, Zielrechteck, Operation, Deckkraft, CTM und Clip-Hülle (Fehlersuche)
/^     respectFlipped: \(BOOL\) respectFlipped$/,/^\}$/s/BOOL clk_flip = respectFlipped \&\& clk_cg != NULL \&\& \[clk_gc isFlipped\];\n/    BOOL clk_flip = respectFlipped \&\& clk_cg != NULL \&\& [clk_gc isFlipped];\n    {\n        static int clk_t = -1, clk_n;\n        if (clk_t < 0) clk_t = getenv("CLOKE_BUTTON_TRACE") != NULL;\n        if (clk_t \&\& clk_cg \&\& clk_n++ < 3000) {\n            CGAffineTransform m = CGContextGetCTM(clk_cg);\n            NSLog(@"[clokeos-image] %@ in %@ op=%ld frac=%.2f flip=%d ctx-flip=%d ctm=[%.0f %.0f %.0f %.0f %.0f %.0f] clip=%@", NSStringFromSize([self size]), NSStringFromRect(rect), (long) operation, fraction, (int) respectFlipped, (int) [clk_gc isFlipped], m.a, m.b, m.c, m.d, m.tx, m.ty, NSStringFromRect(NSRectFromCGRect(CGContextGetClipBoundingBox(clk_cg))));\n        }\n    }/
# … lockFocus auf ein NSCachedImageRep zeichnet in dessen eigenes Bitmap (NSCachedImageRep.m.sed), nicht in ein Fenster
/^                graphicsContextWithWindow: \[\(NSCachedImageRep \*\) representation$/,/^ +window\]\];$/c\
                graphicsContextWithGraphicsPort: (CGContextRef) [(id) representation performSelector: @selector(_clkGraphicsPort)]\
                                        flipped: NO];
# ClokeOS: lockFocus legte das Bild selbst auf den Fokusstapel statt der dafür gebauten Ersatzansicht: +[NSView focusView] lieferte ein NSImage, und
# jede Nachricht an die vermeintliche Ansicht (window, bounds, ...) war eine Ausnahme.
s/^    \[\[context focusStack\] addObject: self\];$/    [[context focusStack] addObject: view];/
# ClokeOS: Ausschnitt eines Bitmap-Bilds (fromRect:) direkt zeichnen: ganzes Bild so skaliert, dass der Ausschnitt auf das Ziel fällt, und
# auf das Ziel beschnitten. Der Umweg über ein Zwischenbild in Ausschnittgröße war ungenau und langsam (Logic Pros Pegelanzeige aus drei Teilen).
/^    BOOL canCache = drawFullImage && !_isFlipped;$/a\
\
    if (!drawFullImage && !_isFlipped && source.size.width > 0 && source.size.height > 0 &&\
        ([any isKindOfClass: [NSBitmapImageRep class]] || [any isKindOfClass: [NSCachedImageRep class]])) {\
        CGFloat sx = rect.size.width / source.size.width, sy = rect.size.height / source.size.height;\
        context = NSCurrentGraphicsPort();\
        CGContextSaveGState(context);\
        CGContextClipToRect(context, rect);\
        CGContextSetAlpha(context, fraction);\
        [[NSGraphicsContext currentContext] setCompositingOperation: operation];\
        [self drawRepresentation: any\
                          inRect: NSMakeRect(rect.origin.x - source.origin.x * sx, rect.origin.y - source.origin.y * sy,\
                                             fullRect.size.width * sx, fullRect.size.height * sy)];\
        CGContextRestoreGState(context);\
        [pool release];\
        return;\
    }
# ClokeOS: initWithContentsOfURL: beachtet bei Dateien ebenfalls "@2x" (Test repx)
/^- initWithContentsOfURL: \(NSURL \*\) url \{$/a\
    if ([url isFileURL])\
        return [self initWithContentsOfFile: [url path]];
# … und die Darstellung wird nach Pixeln statt Punkten gewählt: 1x- und 2x-Fassung sind gleich groß, auf einem 1x-Bildschirm passt die kleinere
/^        _bestUncachedFallbackCachedRepresentationForDevice:$/,/^\}$/{
s/^                NSSize checkSize = \[check size\];$/                NSSize checkSize = [check pixelsWide] > 0 ? NSMakeSize([check pixelsWide], [check pixelsHigh]) : [check size];/
s/^                NSSize bestSize = \[best size\];$/                NSSize bestSize = [best pixelsWide] > 0 ? NSMakeSize([best pixelsWide], [best pixelsHigh]) : [best size];/
}
# ClokeOS: nach lockFocus gilt nur noch das neu Gezeichnete; Cocotron behielt die alten Darstellungen und nahm bei passender Größe die
# alte Bitmap. Umgefärbte Symbole (lockFocus, SourceAtop füllen) blieben dadurch schwarz, z. B. in Logic Pros Kopfleiste.
/^- \(void\) lockFocusOnRepresentation: \(NSImageRep \*\) representation \{$/,/^\}$/s/^        _cacheIsValid = YES;$/&\
        for (NSImageRep *check in [NSArray arrayWithArray: _representations])\
            if (check != representation)\
                [_representations removeObjectIdenticalTo: check];/
# Ist nur noch der Zwischenspeicher da und die Größe geändert, wird sein Inhalt übernommen
/^- \(NSCachedImageRep \*\) _cachedImageRepCreateIfNeeded \{$/,/^\}$/{
s/^    int count = \[_representations count\];$/&\
    NSCachedImageRep *old = nil;/
s/^            \[_representations removeObjectAtIndex: count\];$/            old = [[check retain] autorelease];\
&/
s/^    \[cached release\];$/&\
    if (old != nil \&\& [_representations count] == 1) {\
        CGImageRef shot = CGBitmapContextCreateImage((CGContextRef) [(id) old performSelector: @selector(_clkGraphicsPort)]);\
        NSSize s = [self size];\
        if (shot)\
            CGContextDrawImage((CGContextRef) [(id) cached performSelector: @selector(_clkGraphicsPort)], CGRectMake(0, 0, s.width, s.height), shot);\
        CGImageRelease(shot);\
        _cacheIsValid = YES;\
    }/
}
# ClokeOS: TIFFRepresentation nimmt den Zwischenspeicher direkt (initWithFocusedViewRect: liest nur Fenster und lieferte ein leeres Bild)
/^- \(NSData \*\) TIFFRepresentationUsingCompression:/,/^\}$/{
/^            \[self lockFocus\];$/d
s/^            NSRect r = \{.*$/            CGImageRef shot = CGBitmapContextCreateImage((CGContextRef) [(id) check performSelector: @selector(_clkGraphicsPort)]);\
            if (shot == NULL)\
                continue;/
s/initWithFocusedViewRect: r\];$/initWithCGImage: shot];\
            CGImageRelease(shot);\
            if (image == nil)\
                continue;/
/initWithCGImage: shot/,/^            \[bitmaps addObject: image\];$/{
/^            \[self unlockFocus\];$/d
}
}
# ClokeOS: isValid war ein STUB (immer NO). Gemessen (iva): gültig ist ein Bild mit Darstellung oder mit Größe, auch leer; init allein nicht.
/^- \(BOOL\) isValid \{$/,/^\}$/{
s/^    NSUnimplementedMethod\(\);$/    if ([_representations count] > 0)\
        return YES;/
s/^    return 0;$/    return _size.width > 0 \&\& _size.height > 0;/
}
# … ein Verweis auf eine fehlende oder unlesbare Datei gibt am Mac ein leeres, ungültiges Bild statt nil; nur ein Verweis auf nil ist nil (imi)
/^- initByReferencingFile: \(NSString \*\) path \{$/,/^\}$/s/^    return \[self initWithContentsOfFile: path\];$/    if (path == nil) {\
        [self release];\
        return nil;\
    }\
    NSArray *reps = [NSImageRep imageRepsWithContentsOfFile: path];\
    if ((self = [self initWithSize: NSZeroSize]) != nil \&\& reps != nil)\
        [_representations addObjectsFromArray: reps];\
    return self;/
/^- initByReferencingURL: \(NSURL \*\) url \{$/,/^\}$/{
s/^    \/\/ Better than nothing$/    if ([url isFileURL])\
        return [self initByReferencingFile: [url path]];/
}

# ClokeOS: Rahmen wie das heutige macOS (auf dem Mac gemessen, hell und dunkel): NSLineBorder und NSBezelBorder sind eine 1 Punkt breite,
# halbdurchsichtige Linie statt Schwarz bzw. der hellen 3D-Kante (stand in Logics Projektdialog als weißer Strich um die Seitenleiste).
/^    case NSLineBorder:$/,/^        break;$/{
s/^        \[\[NSColor blackColor\] set\];$/        [[[NSColor labelColor] colorWithAlphaComponent: 0.22] set];/
s/^        NSFrameRect\(_bounds\);$/        NSFrameRectWithWidthUsingOperation(_bounds, 1, NSCompositeSourceOver);/
}
s/^        NSDrawGrayBezel\(_bounds, rect\);$/        [[NSColor separatorColor] set];\
        NSFrameRectWithWidthUsingOperation(_bounds, 1, NSCompositeSourceOver);/

/* symshapes.m - ClokeOS: SF-Symbole in den am Mac gemessenen Maßen (symmetrics.h).
 *
 * Logic Pro und andere Programme richten ihre Knöpfe nach Größe und Lage der Symbole; mit quadratischen Ersatzbildern saßen sie schief, und unbekannte
 * Namen blieben leer. Häufige Zeichen (Pfeile, Raster, Fenster, Schlösser …) sind hier als eigene einfache Formen gezeichnet, alle anderen kommen aus
 * dem ClokeOS-Satz (symbols.m) und werden in den gemessenen Tintenrahmen eingepasst. Test sym.
 *
 * Formsprache, Punkte im 32-pt-Bild von links oben:
 *   M x y  L x y  C x1 y1 x2 y2 x y  Z   Pfad       O x y r  Kreis    R x y b h r  Rechteck mit Ecken    A x y r von bis  Bogen (Grad, im Uhrzeigersinn)
 *   s Strich, f Füllung, b beides, x Strich ausgespart, k Füllung ausgespart; w n Strichstärke (2.8)
 *   T c x y g  Zeichen c, Mitte x y, Größe g; t dasselbe ausgespart */
#import <AppKit/AppKit.h>
#import <objc/runtime.h>
#include <ctype.h>

static const struct metric { const char *name; float w, h, w13, h13, ay, aw, x0, y0, x1, y1; } kMetrics[] = {
#include "symmetrics.h"
};
#define DISC "O19 19 16f"
#define RING "O19 19 14.6s"
#define SQ "R5.4 4.5 26.1 26.1 4.3s"
#define BAR "R5.4 4.5 34.2 26.1 4.6s"
#define TRAY "L39.6 33 C39.6 36 38 37.6 35 37.6 L10 37.6 C7 37.6 5.4 36 5.4 33 "
#define FOLDER "M5.4 9 C5.4 6 7 4.4 10 4.4 L14.5 4.4 C16 4.4 17 4.8 18 5.7 L19.4 6.9 C20.3 7.7 21.3 8.1 22.5 8.1 L34 8.1 C37 8.1 38.6 9.7 38.6 12.7 L38.6 26 C38.6 29 37 30.6 34 30.6 L10 30.6 C7 30.6 5.4 29 5.4 26 Z"
#define DOC2 "M7.9 15.3 L15.3 15.3 L23 23.2 L23 39.1 C23 40.8 22.2 41.6 20.5 41.6 L7.9 41.6 C6.2 41.6 5.4 40.8 5.4 39.1 L5.4 17.8 C5.4 16.1 6.2 15.3 7.9 15.3 Z"
static const struct { const char *name, *ops; } kShapes[] = {
    {"arrow.counterclockwise", "A17 23 12.6 -90 180s M17 10.4 L12.5 10.4s M18.4 4.4 L12 10.5 L18.4 16.6s"},
    {"arrow.clockwise", "A17 23 12.6 0 270s M17 10.4 L21.5 10.4s M15.6 4.4 L22 10.5 L15.6 16.6s"},
    {"arrow.forward.to.line", "M5.4 15 L29.5 15s M21.5 6.8 L29.8 15 L21.5 23.2s M35.6 4.4 L35.6 25.6s"},
    {"arrow.left.and.right.square", SQ "w2.4 M11 17.6 L26 17.6s M14.8 13.3 L10.5 17.6 L14.8 21.9s M22.2 13.3 L26.5 17.6 L22.2 21.9s"},
    {"arrow.up.and.down.square", SQ "w2.4 M18.5 10.1 L18.5 25.1s M14.2 13.9 L18.5 9.6 L22.8 13.9s M14.2 21.3 L18.5 25.6 L22.8 21.3s"},
    {"arrow.turn.left.up", "M5.4 13.2 L14 4.6 L22.6 13.2s M14 5.2 L14 24 C14 29.2 16.4 31.6 21.6 31.6 L27.5 31.6s"},
    {"arrow.turn.up.right", "M23.9 4.4 L32.6 13 L23.9 21.6s M32 13 L13 13 C7.8 13 5.4 15.4 5.4 20.6 L5.4 26.6s"},
    {"arrow.up.arrow.down", "M13.5 5.2 L13.5 32.4s M5.4 12.8 L13.5 4.6 L21.6 12.8s M31.4 4.5 L31.4 31.8s M23.3 24.2 L31.4 32.4 L39.5 24.2s"},
    {"arrow.up.forward.circle", RING "M13.4 24.6 L24 14s M15.6 13.4 L24.6 13.4 L24.6 22.4s"},
    {"arrow.up.right.circle", RING "M13.4 24.6 L24 14s M15.6 13.4 L24.6 13.4 L24.6 22.4s"},
    {"arrowtriangle.down.fill", "M4.8 4.9 L26.2 4.9 L15.5 26.9 Zb"}, {"arrowtriangle.up.fill", "M4.8 27.2 L26.2 27.2 L15.5 5.2 Zb"},
    {"checkmark", "M5.4 18.8 L13.6 28.4 L29.5 4.4s"}, {"checkmark.circle.fill", DISC "M12.2 20.2 L17 25.8 L25.8 12.6x"},
    {"checkmark.circle", RING "M12.4 20 L17 25.4 L25.4 12.8s"},
    {"chevron.backward", "M16.4 4.4 L3.6 17 L16.4 29.6s"}, {"chevron.left", "M16.4 4.4 L3.6 17 L16.4 29.6s"},
    {"chevron.forward", "M7.5 4.4 L20.3 17 L7.5 29.6s"}, {"chevron.right", "M7.5 4.4 L20.3 17 L7.5 29.6s"},
    {"chevron.compact.left", "M10.5 4.4 L5.5 17 L10.5 29.6s"}, {"chevron.compact.right", "M5.4 4.4 L10.4 17 L5.4 29.6s"},
    {"chevron.compact.up", "M5.4 9.6 L18 4.5 L30.6 9.6s"}, {"chevron.compact.down", "M5.4 4.4 L18 9.5 L30.6 4.4s"},
    {"chevron.down", "M5.4 4.6 L18 17.4 L30.6 4.6s"}, {"chevron.up", "M5.4 17.4 L18 4.6 L30.6 17.4s"},
    {"chevron.down.circle.fill", DISC "M11.6 16.3 L19 23.6 L26.4 16.3x"}, {"chevron.up.circle.fill", DISC "M11.6 21.7 L19 14.4 L26.4 21.7x"},
    {"chevron.right.circle.fill", DISC "M16.3 11.6 L23.6 19 L16.3 26.4x"}, {"chevron.left.circle.fill", DISC "M21.7 11.6 L14.4 19 L21.7 26.4x"},
    {"chevron.up.chevron.down", "M5.4 13 L14.5 4.5 L23.6 13s M5.4 24 L14.5 32.5 L23.6 24s"},
    {"circle", RING}, {"circle.fill", DISC},
    {"circle.grid.2x1.left.filled", "O12.5 12.5 9.5f O34.5 12.5 8.1s"}, {"circle.grid.2x1.right.filled", "O12.5 12.5 8.1s O34.5 12.5 9.5f"},
    {"circle.lefthalf.filled", RING "M19 3.4 C40 3.4 40 34.6 19 34.6 Zf"}, {"circle.righthalf.filled", RING "M19 3.4 C-2 3.4 -2 34.6 19 34.6 Zf"},
    {"delete.backward", "M13.6 4.5 L31 4.5 C34 4.5 35.6 6.1 35.6 9 L35.6 26.1 C35.6 29 34 30.6 31 30.6 L13.6 30.6 C12.2 30.6 11.1 30.1 10.2 29.1 L5.1 19.6 C4.2 18.2 4.2 16.9 5.1 15.5 L10.2 6 C11.1 5 12.2 4.5 13.6 4.5 Zs w2.4 M18 12.9 L27.2 22.2s M27.2 12.9 L18 22.2s"},
    {"die.face.5", SQ "O12.6 11.7 2.1f O24.4 11.7 2.1f O18.5 17.6 2.1f O12.6 23.5 2.1f O24.4 23.5 2.1f"},
    {"doc.on.doc", "M19.5 4.5 L27 4.5 L34.6 12.2 L34.6 28 C34.6 29.7 33.8 30.5 32.1 30.5 L19.5 30.5 C17.8 30.5 17 29.7 17 28 L17 7 C17 5.3 17.8 4.5 19.5 4.5 Zs M27 4.5 L27 10.2 C27 11.5 27.6 12.2 29 12.2 L34.6 12.2s w7 " DOC2 "x " DOC2 "k w2.8 " DOC2 "s M15.3 15.3 L15.3 21.2 C15.3 22.5 16 23.2 17.3 23.2 L23 23.2s"},
    {"doc.on.clipboard", "R15 3.1 21 29.5 4f w2.2 M22 8 L29 8x w7 " DOC2 "x " DOC2 "k w2.8 " DOC2 "s M15.3 15.3 L15.3 21.2 C15.3 22.5 16 23.2 17.3 23.2 L23 23.2s"},
    {"ellipsis", "O5.9 6 2.9f O18 6 2.9f O30 6 2.9f"}, {"ellipsis.circle", RING "O11.8 19 2.2f O19 19 2.2f O26.2 19 2.2f"},
    {"ellipsis.circle.fill", DISC "O11.8 19 2.2k O19 19 2.2k O26.2 19 2.2k"},
    {"exclamationmark.circle.fill", DISC "M19 11 L19 20.6x O19 26 2k"}, {"exclamationmark.triangle.fill", "w5.4 M19.5 6 L33 30 L6 30 Zb w2.6 M19.5 13.4 L19.5 21.6x O19.5 26.4 1.8k"},
    {"exclamationmark.triangle", "M19.5 4.8 C20.6 4.8 21.5 5.4 22 6.2 L34.2 27.6 C35.2 29.6 34 31.6 31.8 31.6 L7.2 31.6 C5 31.6 3.8 29.6 4.8 27.6 L17 6.2 C17.5 5.4 18.4 4.8 19.5 4.8 Zs M19.5 13.4 L19.5 21.2s O19.5 26 1.9f"},
    {"folder.fill", FOLDER "b w1.6 M6.4 12.2 L37.6 12.2x"}, {"folder", FOLDER "s M5.4 13.2 L38.6 13.2s"},
    {"forward.frame.fill", "R6 3.4 5.6 23.2 1.6f M17.4 5 L38 15 L17.4 25 Zb"},
    {"info", "w3 M6.2 14.2 L12.6 14.2 L12.6 32.5s M5.5 32.5 L18.5 32.5s O12 5.7 2.6f"},
    {"info.circle", RING "w2.4 M16 16.6 L19.6 16.6 L19.6 26s M15.4 26 L23.4 26s O19 11.7 1.9f"}, {"info.circle.fill", DISC "w2.4 M16 16.6 L19.6 16.6 L19.6 26x M15.4 26 L23.4 26x O19 11.7 1.9k"},
    {"keyboard.chevron.compact.left", "M10 9.4 L5.6 15.5 L10 21.6s R17.4 4.4 36.2 22.2 4s O23.3 10.4 1.4f O28.2 10.4 1.4f O33.1 10.4 1.4f O38 10.4 1.4f O42.9 10.4 1.4f O47.8 10.4 1.4f O23.3 15.4 1.4f O28.2 15.4 1.4f O33.1 15.4 1.4f O38 15.4 1.4f O42.9 15.4 1.4f O47.8 15.4 1.4f O23.3 20.4 1.4f O47.8 20.4 1.4f w2.6 M28.2 20.4 L42.9 20.4s"},
    {"line.3.horizontal", "M5.4 4.4 L34.6 4.4s M5.4 12.5 L34.6 12.5s M5.4 20.6 L34.6 20.6s"},
    {"line.3.horizontal.decrease", "M5.4 4.4 L34.6 4.4s M10.2 12.5 L29.8 12.5s M15 20.6 L25 20.6s"},
    {"line.3.horizontal.decrease.circle", RING "w2.4 M10.3 14.2 L27.7 14.2s M13.2 19.7 L24.8 19.7s M16 25.2 L22 25.2s"},
    {"line.3.horizontal.decrease.circle.fill", DISC "w2.4 M10.3 14.2 L27.7 14.2x M13.2 19.7 L24.8 19.7x M16 25.2 L22 25.2x"},
    {"list.bullet", "O6.2 5.2 2.2f O6.2 14.5 2.2f O6.2 23.8 2.2f M13.8 5.2 L34.6 5.2s M13.8 14.5 L34.6 14.5s M13.8 23.8 L34.6 23.8s"},
    {"lock.fill", "R4.1 16 22.7 18 3.6f w3 M8.8 17 L8.8 11.2 C8.8 6.9 11.4 4.5 15.45 4.5 C19.5 4.5 22.1 6.9 22.1 11.2 L22.1 17s"},
    {"lock.open.fill", "R4 16 22.7 18 3.6f w3 M21.8 17 L21.8 11.2 C21.8 6.9 24.5 4.5 28.6 4.5 C32.7 4.5 35.4 6.9 35.4 11.2 L35.4 15.4s"},
    {"menubar.arrow.down.rectangle", BAR "w2.4 M5.4 11 L39.6 11s M22.5 15.6 L22.5 25.6s M17.7 21.2 L22.5 26 L27.3 21.2s"},
    {"menubar.arrow.up.rectangle", BAR "w2.4 M5.4 11 L39.6 11s M22.5 16 L22.5 26s M17.7 20.4 L22.5 15.6 L27.3 20.4s"},
    {"menubar.rectangle", BAR "w2.4 M5.4 11 L39.6 11s"},
    {"minus", "M5.4 4.5 L28.5 4.5s"}, {"minus.circle.fill", DISC "M12 19 L26 19x"}, {"minus.circle", RING "M12 19 L26 19s"},
    {"music.quarternote.3", "O7.4 31.4 3.4f w2.2 M9.7 31 L9.7 12.4 L13.4 17s O19.6 24 3.4f M21.9 24 L21.9 4.2 L25.6 9s O32.2 31.4 3.4f M34.5 31 L34.5 12.4 L38.8 17s"},
    {"person.fill.checkmark", "O19.4 10.6 7.4f M4 28.4 C4 22.2 11 19.6 19.4 19.6 C27.8 19.6 34.6 22.2 34.6 28.4 C34.6 31 33.4 32 31 32 L7.6 32 C5.2 32 4 31 4 28.4 Zf M30.6 11.6 L34.2 15.8 L41.6 4.6s"},
    {"pianokeys", BAR "R12.2 4.5 4.4 16.4 .8f R20.3 4.5 4.4 16.4 .8f R28.4 4.5 4.4 16.4 .8f w1.8 M14.4 20 L14.4 30.6s M22.5 20 L22.5 30.6s M30.6 20 L30.6 30.6s"},
    {"pianokeys.inverse", BAR "R11.6 4.5 5.6 16.4 .8f R19.7 4.5 5.6 16.4 .8f R27.8 4.5 5.6 16.4 .8f w1.8 M14.4 20 L14.4 30.6s M22.5 20 L22.5 30.6s M30.6 20 L30.6 30.6s"},
    {"play", "M5.4 6.2 C5.4 4.7 6.6 4 8 4.8 L24.6 14.6 C26 15.5 26 17.4 24.6 18.3 L8 28.2 C6.6 29 5.4 28.3 5.4 26.8 Zs"}, {"play.fill", "M5.4 6.2 C5.4 4.7 6.6 4 8 4.8 L24.6 14.6 C26 15.5 26 17.4 24.6 18.3 L8 28.2 C6.6 29 5.4 28.3 5.4 26.8 Zb"},
    {"play.circle.fill", DISC "M15 12.6 L26 19 L15 25.4 Zk w1.6 M15 12.6 L26 19 L15 25.4 Zx"}, {"play.circle", RING "w1.6 M15 12.6 L26 19 L15 25.4 Zb"},
    {"plus", "M17 4.5 L17 27.6s M5.4 16 L28.5 16s"}, {"plus.circle.fill", DISC "M12 19 L26 19x M19 12 L19 26x"}, {"plus.circle", RING "M12 19 L26 19s M19 12 L19 26s"},
    {"plus.forwardslash.minus", "w2.4 M5.3 10 L15.3 10s M10.3 5 L10.3 15s M29.6 4.6 L8.4 31.6s M22.6 27.4 L32.6 27.4s"},
    {"plus.square.on.square", "R5.4 11 23.6 23.6 4s w6 R14.6 4.4 22 22 4x R14.6 4.4 22 22 4k w2.8 R14 4.4 22.6 22.6 4s w2.4 M19.4 15.7 L31.2 15.7s M25.3 9.8 L25.3 21.6s"},
    {"power.circle.fill", DISC "A19 20 7.6 -48 228x M19 10.4 L19 18.6x"}, {"power", ""},
    {"questionmark", "M5.4 11 C5.4 7 8.2 4.5 12.4 4.5 C16.8 4.5 19.6 7 19.6 10.8 C19.6 16.6 12.4 16.4 12.4 23s O12.4 30.8 2.2f"},
    {"rectangle.split.3x1", BAR "w2.4 M16.8 4.5 L16.8 30.6s M28.2 4.5 L28.2 30.6s"},
    {"rectangle.stack.fill", "R3.6 13.8 33.6 24.6 4.6f w2.4 M7.8 9.4 L33 9.4s M11.6 4.2 L29.2 4.2s"},
    {"repeat", "M5.4 16.6 C5.4 11.4 8 8.8 13.2 8.8 L27 8.8s M26 4.4 L31.6 8.8 L26 13.2 Zb M36.6 17.4 C36.6 22.6 34 25.2 28.8 25.2 L15 25.2s M16 20.8 L10.4 25.2 L16 29.6 Zb"},
    {"shuffle.circle.fill", DISC "w2 M10 14.8 L13 14.8 L21.4 23.2 L26.6 23.2x M10 23.2 L13 23.2 L21.4 14.8 L26.6 14.8x M24.6 11.8 L27.6 14.8 L24.6 17.8x M24.6 20.2 L27.6 23.2 L24.6 26.2x"},
    {"slider.horizontal.3", "w2.4 M5.4 6.8 L22.8 6.8s R22.8 4 8 5.6 2.8s M31 6.8 L34.8 6.8s M5.4 16.5 L10 16.5s R10 13.7 8 5.6 2.8s M18 16.5 L34.8 16.5s M5.4 26.2 L22.8 26.2s R22.8 23.4 8 5.6 2.8s M31 26.2 L34.8 26.2s"},
    {"snowflake.circle.fill", DISC "w1.8 M19 9.4 L19 28.6x M10.7 14.2 L27.3 23.8x M10.7 23.8 L27.3 14.2x M16.4 10.6 L19 13.2 L21.6 10.6x M16.4 27.4 L19 24.8 L21.6 27.4x M10.6 17.8 L14.1 16.8 L13.2 13.3x M27.4 20.2 L23.9 21.2 L24.8 24.7x M13.2 24.7 L14.1 21.2 L10.6 20.2x M24.8 13.3 L23.9 16.8 L27.4 17.8x"},
    {"square", SQ}, {"square.fill", "R4 3.1 28.9 28.9 5.6f"},
    {"square.3.stack.3d.top.filled", "w2.4 M20 4.4 L34.7 12.6 L20 20.8 L5.3 12.6 Zb M8 19 L5.3 20.6 L20 28.7 L34.7 20.6 L32 19s M8 27 L5.3 28.6 L20 36.7 L34.7 28.6 L32 27s"},
    {"square.and.pencil", "M24.4 8.8 L12.2 8.8 C9 8.8 7.3 10.5 7.3 13.7 L7.3 30.7 C7.3 33.9 9 35.6 12.2 35.6 L28.8 35.6 C32 35.6 33.7 33.9 33.7 30.7 L33.7 18.4s w1.4 M17.6 26.4 L18.8 22.7 L31.6 9.6 L34 12 L21.2 25 Zb M33.2 8 L34.3 6.9 L36 8.6 L34.9 9.9 Zb"},
    {"square.grid.3x3", "w2.3 R5.2 4.3 6.3 6.3 1.4s R16.3 4.3 6.3 6.3 1.4s R27.4 4.3 6.3 6.3 1.4s R5.2 15.4 6.3 6.3 1.4s R16.3 15.4 6.3 6.3 1.4s R27.4 15.4 6.3 6.3 1.4s R5.2 26.5 6.3 6.3 1.4s R16.3 26.5 6.3 6.3 1.4s R27.4 26.5 6.3 6.3 1.4s"},
    {"square.grid.4x3.fill", "R4 3 6.2 6.2 1.4f R13.27 3 6.2 6.2 1.4f R22.53 3 6.2 6.2 1.4f R31.8 3 6.2 6.2 1.4f R4 11.9 6.2 6.2 1.4f R13.27 11.9 6.2 6.2 1.4f R22.53 11.9 6.2 6.2 1.4f R31.8 11.9 6.2 6.2 1.4f R4 20.8 6.2 6.2 1.4f R13.27 20.8 6.2 6.2 1.4f R22.53 20.8 6.2 6.2 1.4f R31.8 20.8 6.2 6.2 1.4f"},
    {"star.square", SQ "w1.2 M18.5 10 L20.7 15.1 L26.1 15.6 L22 19.2 L23.2 24.6 L18.5 21.7 L13.8 24.6 L15 19.2 L10.9 15.6 L16.3 15.1 Zb"},
    {"stop", "R5.4 4.4 23.2 23.2 3.6s"}, {"stop.fill", "R4 3 26 26 4.8f"},
    {"tray.and.arrow.down", "M13.6 16.8 C11.6 16.8 10.4 17.4 9.6 19 L6.2 24.8 C5.6 25.9 5.4 26.6 5.4 27.8 L5.4 33 C5.4 36 7 37.6 10 37.6 L35 37.6 C38 37.6 39.6 36 39.6 33 L39.6 27.8 C39.6 26.6 39.4 25.9 38.8 24.8 L35.4 19 C34.6 17.4 33.4 16.8 31.4 16.8s M5.6 26.8 L15 26.8 C16.4 26.8 16.9 27.4 17.1 28.4 C17.7 31 19.6 32.4 22.5 32.4 C25.4 32.4 27.3 31 27.9 28.4 C28.1 27.4 28.6 26.8 30 26.8 L39.4 26.8s M22.5 4.4 L22.5 23s M16.8 17.6 L22.5 23.2 L28.2 17.6s"},
    {"tray.full", "M14 4.4 L31 4.4 C33 4.4 34.4 5 35.4 6.8 L38.8 14.4 C39.4 15.7 39.6 16.6 39.6 17.8 L39.6 24 C39.6 27 38 28.6 35 28.6 L10 28.6 C7 28.6 5.4 27 5.4 24 L5.4 17.8 C5.4 16.6 5.6 15.7 6.2 14.4 L9.6 6.8 C10.6 5 12 4.4 14 4.4 Zs M5.6 17.4 L15 17.4 C16.4 17.4 16.9 18 17.1 19 C17.7 21.6 19.6 23 22.5 23 C25.4 23 27.3 21.6 27.9 19 C28.1 18 28.6 17.4 30 17.4 L39.4 17.4s w1.8 M14.4 9 L30.6 9s M12.6 13 L32.4 13s"},
    {"wand.and.rays", "w3.4 M20.4 20.4 L35 35s w2.6 M18.4 4.3 L18.4 10s M8.2 8.2 L12 12s M28.6 8.2 L24.8 12s M4.3 18.4 L10 18.4s M26.8 18.4 L32.5 18.4s M8.2 28.6 L12 24.8s M18.4 26.8 L18.4 32.5s"},
    {"waveform.badge.magnifyingglass", "M5.4 16.4 L5.4 22.6s M10.8 11 L10.8 28s M16.2 4.4 L16.2 34.5s M21.6 9.8 L21.6 29.2s M27 14.4 L27 17s M32.4 11 L32.4 17s w2.4 O32 25.6 5.4s M36 29.8 L39.6 33.8s"},
    {"magnifyingglass", "O16.2 15.3 10.9s w3.2 M24.2 23.4 L32.3 32.3s"},
    {"xmark", "M5.5 4.6 L28.4 27.5s M28.4 4.6 L5.5 27.5s"}, {"xmark.circle.fill", DISC "M13.6 13.6 L24.4 24.4x M24.4 13.6 L13.6 24.4x"}, {"xmark.circle", RING "M13.6 13.6 L24.4 24.4s M24.4 13.6 L13.6 24.4s"},
    {"xmark.square", SQ "M13.5 12.6 L23.5 22.6s M23.5 12.6 L13.5 22.6s"},
};

static const struct metric *metric(const char *n) {
    int lo = 0, hi = sizeof kMetrics / sizeof *kMetrics - 1;
    while (lo <= hi) {
        int m = (lo + hi) / 2, c = strcmp(n, kMetrics[m].name);
        if (c == 0) return &kMetrics[m];
        if (c < 0) hi = m - 1; else lo = m + 1;
    }
    return NULL;
}
static const char *shape(const char *n) {
    if (strncmp(n, "document", 8) == 0) {   /* neuere Namen derselben Zeichen */
        static char b[64];
        snprintf(b, sizeof b, "doc%s", n + 8);
        char *d = strstr(b, ".document");
        if (d) memmove(d + 4, d + 9, strlen(d + 9) + 1);
        n = b;
    }
    for (size_t i = 0; i < sizeof kShapes / sizeof *kShapes; i++) if (strcmp(n, kShapes[i].name) == 0) return kShapes[i].ops[0] ? kShapes[i].ops : NULL;
    return NULL;
}

static double num(const char **p) { char *e; double v = strtod(*p, &e); *p = e; while (**p == ' ') (*p)++; return v; }
static void round_rect(CGMutablePathRef p, double x, double y, double w, double h, double r) {
    r = MIN(r, MIN(w, h) / 2);
    CGPathMoveToPoint(p, NULL, x + r, y);
    CGPathAddLineToPoint(p, NULL, x + w - r, y); CGPathAddCurveToPoint(p, NULL, x + w - r * .45, y, x + w, y + r * .45, x + w, y + r);
    CGPathAddLineToPoint(p, NULL, x + w, y + h - r); CGPathAddCurveToPoint(p, NULL, x + w, y + h - r * .45, x + w - r * .45, y + h, x + w - r, y + h);
    CGPathAddLineToPoint(p, NULL, x + r, y + h); CGPathAddCurveToPoint(p, NULL, x + r * .45, y + h, x, y + h - r * .45, x, y + h - r);
    CGPathAddLineToPoint(p, NULL, x, y + r); CGPathAddCurveToPoint(p, NULL, x, y + r * .45, x + r * .45, y, x + r, y);
    CGPathCloseSubpath(p);
}
static void draw_ops(CGContextRef c, const char *s, double weight) {
    double lw = 2.8;
    CGMutablePathRef p = CGPathCreateMutable();
    CGContextSetLineCap(c, kCGLineCapRound);
    CGContextSetLineJoin(c, kCGLineJoinRound);
    CGContextSetRGBFillColor(c, 0, 0, 0, 1);
    CGContextSetRGBStrokeColor(c, 0, 0, 0, 1);
    while (*s) {
        char o = *s++;
        double a[6];
        int n = o == 'M' || o == 'L' ? 2 : o == 'C' ? 6 : o == 'O' ? 3 : o == 'R' || o == 'A' ? 5 : o == 'w' ? 1 : 0;
        while (*s == ' ' && n) s++;
        for (int i = 0; i < n; i++) a[i] = num(&s);
        switch (o) {
            case 'M': CGPathMoveToPoint(p, NULL, a[0], a[1]); break;
            case 'L': CGPathAddLineToPoint(p, NULL, a[0], a[1]); break;
            case 'C': CGPathAddCurveToPoint(p, NULL, a[0], a[1], a[2], a[3], a[4], a[5]); break;
            case 'Z': CGPathCloseSubpath(p); break;
            case 'O': round_rect(p, a[0] - a[2], a[1] - a[2], 2 * a[2], 2 * a[2], a[2]); break;
            case 'R': round_rect(p, a[0], a[1], a[2], a[3], a[4]); break;
            case 'A': for (int i = 0; i <= 40; i++) {
                double w = (a[3] + (a[4] - a[3]) * i / 40) * M_PI / 180, x = a[0] + a[2] * cos(w), y = a[1] + a[2] * sin(w);
                if (i) CGPathAddLineToPoint(p, NULL, x, y); else CGPathMoveToPoint(p, NULL, x, y);
            } break;
            case 'w': lw = a[0]; break;
            case 's': case 'f': case 'b': case 'x': case 'k':
                CGContextSaveGState(c);
                if (o == 'x' || o == 'k') CGContextSetBlendMode(c, kCGBlendModeDestinationOut);
                CGContextSetLineWidth(c, lw * weight);
                CGContextAddPath(c, p);
                CGContextDrawPath(c, o == 's' || o == 'x' ? kCGPathStroke : o == 'b' ? kCGPathFillStroke : kCGPathFill);
                CGContextRestoreGState(c);
                CGPathRelease(p);
                p = CGPathCreateMutable();
                break;
        }
    }
    CGPathRelease(p);
}

/* Tintenrahmen eines Zeichens aus dem ClokeOS-Satz, in Anteilen der Kante, von links oben */
NSImage *ClkSymbolImage(NSString *name, CGFloat side);
static NSRect ink(NSString *name) {
    static NSMutableDictionary *kept;
    if (!kept) kept = [NSMutableDictionary new];
    NSValue *v = [kept objectForKey: name];
    if (v) return [v rectValue];
    enum { S = 96 };
    NSBitmapImageRep *r = [[[NSBitmapImageRep alloc] initWithBitmapDataPlanes: NULL pixelsWide: S pixelsHigh: S bitsPerSample: 8 samplesPerPixel: 4 hasAlpha: YES isPlanar: NO
                                                               colorSpaceName: NSDeviceRGBColorSpace bytesPerRow: S * 4 bitsPerPixel: 32] autorelease];
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext: [NSGraphicsContext graphicsContextWithBitmapImageRep: r]];
    [ClkSymbolImage(name, S) drawInRect: NSMakeRect(0, 0, S, S) fromRect: NSZeroRect operation: NSCompositeSourceOver fraction: 1];
    [NSGraphicsContext restoreGraphicsState];
    int x0 = S, y0 = S, x1 = 0, y1 = 0;
    const unsigned char *d = [r bitmapData];
    for (int y = 0; y < S; y++) for (int x = 0; x < S; x++) if (d[(y * S + x) * 4 + 3] > 100) { x0 = MIN(x0, x); x1 = MAX(x1, x + 1); y0 = MIN(y0, y); y1 = MAX(y1, y + 1); }
    NSRect b = x1 > x0 ? NSMakeRect(x0 / (CGFloat) S, y0 / (CGFloat) S, (x1 - x0) / (CGFloat) S, (y1 - y0) / (CGFloat) S) : NSMakeRect(0, 0, 1, 1);
    [kept setObject: [NSValue valueWithRect: b] forKey: name];
    return b;
}

static char k_align;
/* Vorlagenbild wie am Mac bei der Punktgröße; weight als Faktor der Strichstärke. nil, wenn der Name keine gemessenen Maße hat oder kein Zeichen passt */
NSImage *ClkSymbolPoint(NSString *name, CGFloat pt, CGFloat weight) {
    if (![name isKindOfClass: [NSString class]] || pt <= 0) return nil;
    static NSMutableDictionary *kept;
    NSString *key = [NSString stringWithFormat: @"%@|%.2f|%.2f", name, pt, weight];
    NSImage *hit = [kept objectForKey: key];
    if (hit) {
        id v = objc_getAssociatedObject(hit, &k_align);
        hit = [[hit copy] autorelease];
        objc_setAssociatedObject(hit, &k_align, v, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return hit;
    }
    const char *n = [name UTF8String];
    const struct metric *m = metric(n);
    struct metric own;
    size_t l = strlen(n);
    BOOL text = NO, disc = NO;
    BOOL mark = strncmp(n, "questionmark.", 13) == 0 || strncmp(n, "exclamationmark.", 16) == 0;
    if (mark || (l > 7 && l < 20 && (isalnum(n[0]) && (n[1] == '.' || (isdigit(n[0]) && isdigit(n[1]) && n[2] == '.'))))) {   /* 5.circle.fill, t.square … */
        const char *f = strchr(n, '.') + 1;
        BOOL circle = strcmp(f, "circle") == 0 || strcmp(f, "circle.fill") == 0;
        if (circle || strcmp(f, "square") == 0 || strcmp(f, "square.fill") == 0) {
            own = circle ? (struct metric){n, 38, 38, 15, 15, 3, 15, 3, 3, 35, 35} : (struct metric){n, 37, 35, 15, 14, 2.5, 15, 4, 3.1, 32.9, 32};
            m = &own; text = YES; disc = strstr(f, "fill") != NULL;
        }
    }
    if (!m) return nil;
    const char *ops = text ? NULL : shape(n);
    NSString *base = strncmp(n, "globe.", 6) == 0 && [name hasSuffix: @".fill"] ? [name substringToIndex: l - 5] : name;   /* gefüllt bliebe nur eine Scheibe */
    NSImage *foreign = nil;
    if (!ops && !text && !(foreign = ClkSymbolImage(base, 96))) return nil;
    NSSize z = fabs(pt - 13) < .01 ? NSMakeSize(m->w13, m->h13) : NSMakeSize(MAX(1, round(m->w * pt / 32)), MAX(1, round(m->h * pt / 32)));
    NSImage *img = [[[NSImage alloc] initWithSize: z] autorelease];
    [img lockFocus];
    CGContextRef c = [[NSGraphicsContext currentContext] graphicsPort];
    CGContextSaveGState(c);
    CGContextTranslateCTM(c, 0, z.height);
    CGContextScaleCTM(c, z.width / m->w, -z.height / m->h);
    if (ops) draw_ops(c, ops, weight);
    else if (text) {
        BOOL circle = m->w == 38;
        draw_ops(c, circle ? disc ? DISC : RING : disc ? "R4 3.1 28.9 28.9 5.6f" : SQ, weight);
    } else {
        /* fremdes Zeichen: Tinte auf den gemessenen Rahmen, höchstens ein Viertel verzerrt */
        NSRect b = ink(base);
        CGFloat sx = (m->x1 - m->x0) / b.size.width, sy = (m->y1 - m->y0) / b.size.height;
        if (sx > sy * 1.25) sx = sy * 1.25;
        if (sy > sx * 1.25) sy = sx * 1.25;
        CGFloat x = (m->x0 + m->x1) / 2 - (b.origin.x + b.size.width / 2) * sx, y = (m->y0 + m->y1) / 2 - (b.origin.y + b.size.height / 2) * sy;
        CGContextTranslateCTM(c, 0, m->h);
        CGContextScaleCTM(c, 1, -1);
        CGAffineTransform t = CGContextGetCTM(c);
        CGFloat px = MAX(8, ceil(MAX(sx * fabs(t.a), sy * fabs(t.d))));
        [(px < 80 ? ClkSymbolImage(base, px) : foreign) drawInRect: NSMakeRect(x, m->h - y - sy, sx, sy) fromRect: NSZeroRect operation: NSCompositeSourceOver fraction: 1];
    }
    CGContextRestoreGState(c);
    if (text) {
        CGFloat k = z.height / m->h;
        NSString *t = mark ? (n[0] == 'q' ? @"?" : @"!") : [[[name componentsSeparatedByString: @"."] objectAtIndex: 0] uppercaseString];
        NSDictionary *a = @{NSFontAttributeName: [NSFont systemFontOfSize: ([t length] > 1 ? 16 : 20) * k weight: NSFontWeightMedium], NSForegroundColorAttributeName: [NSColor blackColor]};
        NSSize s = [t sizeWithAttributes: a];
        NSImage *glyph = [[[NSImage alloc] initWithSize: z] autorelease];
        [glyph lockFocus];
        [t drawAtPoint: NSMakePoint((m->x0 + m->x1) / 2 * k - s.width / 2, z.height - (m->y0 + m->y1) / 2 * k - s.height / 2) withAttributes: a];
        [glyph unlockFocus];
        [glyph drawInRect: NSMakeRect(0, 0, z.width, z.height) fromRect: NSZeroRect operation: disc ? NSCompositeDestinationOut : NSCompositeSourceOver fraction: 1];
    }
    [img unlockFocus];
    [img setTemplate: YES];
    CGFloat f = pt / 13;
    objc_setAssociatedObject(img, &k_align, [NSValue valueWithRect: f == 1 ? NSMakeRect(0, m->ay, m->aw, 9) : NSMakeRect(0, m->ay * f, m->aw * f, 9 * f)], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!kept || [kept count] > 400) { [kept release]; kept = [NSMutableDictionary new]; }
    [kept setObject: img forKey: key];
    NSImage *out = [[img copy] autorelease];
    objc_setAssociatedObject(out, &k_align, objc_getAssociatedObject(img, &k_align), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return out;
}

/* Ausrichtungsrechteck: bei Symbolen die Schriftzeile, sonst das ganze Bild */
@implementation NSImage (ClkAlignment)
- (NSRect) alignmentRect {
    NSValue *v = objc_getAssociatedObject(self, &k_align);
    NSSize s = [self size];
    return v ? [v rectValue] : NSMakeRect(0, 0, s.width, s.height);
}
- (void) setAlignmentRect: (NSRect) r { objc_setAssociatedObject(self, &k_align, [NSValue valueWithRect: r], OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
@end

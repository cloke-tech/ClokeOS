/* Klassische Maße der Bedienelemente (vor dem Glas-Design von macOS 26), Werte und Regeln in classic.m */
#import <AppKit/AppKit.h>
BOOL ClkClassic(void);                    /* das Programm rechnet mit den alten Maßen */
typedef struct { short t, l, b, r; } ClkIn;
typedef enum { CLS_POPUP, CLS_COMBO, CLS_SLIDER, CLS_DIAL, CLS_STEPPER, CLS_WELL, CLS_SEGMENT, CLS_FIELD, CLS_SEARCH, CLS_CHECK, CLS_RADIO } ClkClassicKind;
CGFloat ClkClassicHeight(ClkClassicKind k, int size, int segmentStyle);
NSEdgeInsets ClkClassicInsets(ClkClassicKind k, int size, int segmentStyle);
CGFloat ClkClassicBaseline(ClkClassicKind k, int size);       /* von oben */
BOOL ClkClassicButton(NSButtonCell *c, NSSize *body, NSEdgeInsets *in);   /* Stile 1, 2, 7, 9, 12, 13, 14, 15 */
CGFloat ClkClassicSegmentPad(int style, int size);
NSRect ClkClassicBody(NSRect f, BOOL flipped, NSEdgeInsets in, CGFloat h);   /* der sichtbare Körper im Rahmen */

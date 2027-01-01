// FundusKit: Finder-Ansicht (Seitenleiste, Icons, Liste, Pfadleiste, Statuszeile) und Öffnen/Sichern-Panel.
// Nur AppKit-Grundbausteine, die Darlings AppKit kann: eigene NSViews mit drawRect:, NSScrollView, NSTextField,
// NSMenu. Dateisystem nur über FundusCore (fcore.h). Siehe docs/fundus.md.
#import <objc/runtime.h>
#import "FundusKit.h"
#import "CLGlass.h"
#import "CLIcons.h"
#import "CLSymbols.h"
#import "../../pd26/include/clokemacapp.h"
#import "../../pd26/include/clokepath.h"
#import "../../pd26/include/clokediscs.h"
#include "../../pd26/preview/clquick.h"
#include "../../pd26/preview/clthumb.h"
#include "fcore.h"
#include <objc/message.h>
#include <dlfcn.h>
#include <limits.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

// ------------------------------------------------------------------------------------------------ Hilfen
// Dateiprüfungen über FundusCore statt NSFileManager (Darlings fileExistsAtPath:isDirectory: hing in der VM)
BOOL fkExists(NSString *path, BOOL *isDir) {
	int d = 0;
	int r = path ? fc_exists([path UTF8String], &d) : 0;
	if (isDir) *isDir = d;
	return r;
}
static NSString *gResources;
static NSString *resources(void) {
	if (!gResources) {
		Dl_info d;
		if (dladdr((const void *)&resources, &d) && d.dli_fname) {
			// …/FundusKit.framework/Versions/A/FundusKit -> …/Versions/A/Resources
			NSString *bin = [NSString stringWithUTF8String:d.dli_fname];
			gResources = [[bin stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"Resources"];
		}
		if (!gResources) gResources = @"/Library/ClokeOS/MacFrameworks/FundusKit.framework/Resources";
	}
	return gResources;
}

NSString *FKLanguage(void) {
	static NSString *lang;
	if (lang) return lang;
	NSMutableArray *wanted = [NSMutableArray array];
	const char *e = getenv("CLOKE_LANG");
	char buf[16] = "";
	if (e && *e) [wanted addObject:[NSString stringWithUTF8String:e]];
	// ClokeOS 4: die Sprachen der Person; 3.0 kennt nur die Datei des Systems
	if (access("/System/Library/Themes/Default.theme/Languages", F_OK) == 0)
		[wanted addObjectsFromArray:[NSLocale preferredLanguages] ?: @[]];
	FILE *f = fopen("/etc/clokeos-language", "r");
	if (f) { if (fgets(buf, sizeof buf, f)) { buf[strcspn(buf, "\n")] = 0; [wanted addObject:[NSString stringWithUTF8String:buf]]; } fclose(f); }
	for (NSString *w in wanted)		// "pt-BR" wie es ist, "de-AT" und "de_DE" als "de"
		for (NSString *l in @[ w, [w length] > 2 ? [w substringToIndex:2] : w ])
			if (!lang && [[NSFileManager defaultManager] fileExistsAtPath:[resources() stringByAppendingPathComponent:[l stringByAppendingString:@".lproj/Localizable.strings"]]])
				lang = [l copy];
	if (!lang) lang = @"en";
	return lang;
}

NSString *FKLocalized(NSString *key) {
	static NSDictionary *tab, *en;
	if (!tab) {
		NSString *dir = resources();
		en = [NSDictionary dictionaryWithContentsOfFile:[dir stringByAppendingPathComponent:@"en.lproj/Localizable.strings"]];
		tab = [NSDictionary dictionaryWithContentsOfFile:[dir stringByAppendingPathComponent:
			[NSString stringWithFormat:@"%@.lproj/Localizable.strings", FKLanguage()]]];
		if (!tab) tab = en ? en : @{};
		if (!en) en = @{};
	}
	NSString *v = tab[key];
	if (!v) v = en[key];
	return v ? v : key;
}
#define L(k) FKLocalized(@k)
#define TR(...) do { if (getenv("FUNDUS_TRACE")) { fprintf(stderr, "fundus: " __VA_ARGS__); fputc(10, stderr); } } while (0)

static NSColor *rgb(int r, int g, int b, CGFloat a) {
	return [NSColor colorWithCalibratedRed:r / 255.0 green:g / 255.0 blue:b / 255.0 alpha:a];
}
static NSColor *accent(void) { return rgb(124, 92, 255, 1); }

// Hell/dunkel wie das Programm (unser AppKit: CLOKEOS_DARK von CloakServer bzw. AppleInterfaceStyle; macOS: Systemeinstellung).
// Farben nach Finder-Aufnahmen (macOS 27): Seitenleiste etwas dunkler als der Inhalt, Zebrastreifen, Kapseln in der Leiste.
static BOOL dark(void) {
	NSAppearance *a = [NSApp respondsToSelector:@selector(effectiveAppearance)] ? [NSApp effectiveAppearance] : nil;
	return a && [[a name] rangeOfString:@"Dark"].location != NSNotFound;
}
#define PAL(light, darkc) (dark() ? (darkc) : (light))
static NSColor *fkText(void) { return PAL(rgb(29, 29, 31, 1), rgb(255, 255, 255, 0.9)); }
static NSColor *fkSecondary(void) { return PAL(rgb(60, 60, 67, 0.62), rgb(235, 235, 245, 0.62)); }
static NSColor *fkTertiary(void) { return PAL(rgb(60, 60, 67, 0.42), rgb(235, 235, 245, 0.4)); }
static NSColor *fkContent(void) { return PAL(rgb(255, 255, 255, 1), rgb(31, 33, 32, 1)); }
static NSColor *fkSidebar(void) { return PAL(rgb(242, 242, 245, 1), rgb(38, 40, 39, 1)); }
static NSColor *fkAltRow(void) { return PAL(rgb(244, 244, 247, 1), rgb(42, 45, 43, 1)); }
static NSColor *fkPill(void) { return PAL(rgb(0, 0, 0, 0.055), rgb(255, 255, 255, 0.11)); }
static NSColor *fkPillSel(void) { return PAL(rgb(0, 0, 0, 0.1), rgb(255, 255, 255, 0.18)); }
static NSColor *fkSideSel(void) { return PAL(rgb(0, 0, 0, 0.085), rgb(255, 255, 255, 0.1)); }
static NSColor *fkIconSel(void) { return PAL(rgb(0, 0, 0, 0.08), rgb(255, 255, 255, 0.12)); }
static NSColor *fkGlyph(void) { return PAL(rgb(60, 60, 67, 0.85), rgb(235, 235, 245, 0.85)); }
static NSColor *fkLine(void) { return PAL(rgb(0, 0, 0, 0.08), rgb(255, 255, 255, 0.08)); }
static void pill(NSRect r, NSColor *c) {
	[c setFill];
	CGFloat rad = NSHeight(r) / 2;
	[[NSBezierPath bezierPathWithRoundedRect:r xRadius:rad yRadius:rad] fill];
}

// Farbige Symbole aus dem gemeinsamen Satz (pd26/glass/CLIcons): eigene Ordner, Programme, Dateiarten, Papierkorb
static NSImage *iconFor(NSString *path, fc_kind kind) {
	if ([path isEqualToString:[NSString stringWithUTF8String:fc_special_path(FC_TRASH)]])
		return CLNamedIcon(fc_trash_count() > 0 ? @"trash-full" : @"trash");
	if (kind == FC_EXECUTABLE) return CLNamedIcon(@"document-executable");
	// Dokumente eines Programms (Logic-Projekt …): dessen Symbol; für bekannte Arten bleiben die Symbole aus dem gemeinsamen Satz
	if (kind == FC_PACKAGE || kind == FC_FILE || kind == FC_DOCUMENT) {
		static NSImage *(*docIcon)(NSString *);
		static dispatch_once_t once;
		dispatch_once(&once, ^{ docIcon = (NSImage * (*)(NSString *)) dlsym(RTLD_DEFAULT, "ClkDocumentIcon"); });
		NSImage *d = docIcon ? docIcon([path pathExtension]) : nil;
		if (d) return d;
	}
	return CLPathIcon(path);
}

// PureDarwins AppKit zählt auf arm64 wie auf Intel (rechts 1, Mitte 2), Apples und Darlings dort umgekehrt. _isDark fehlt nur bei Apple,
// Darlings liegt in MacFrameworks
static NSTextAlignment fkAlign(NSTextAlignment a) {
#ifdef __arm64__
	static int pd = -1;
	if (pd < 0) {
		const char *image = class_getImageName([NSApplication class]);
		pd = [NSAppearance instancesRespondToSelector:NSSelectorFromString(@"_isDark")] && !(image && strstr(image, "/MacFrameworks/"));
	}
	if (pd && a == NSTextAlignmentCenter) return (NSTextAlignment)2;
	if (pd && a == NSTextAlignmentRight) return (NSTextAlignment)1;
#endif
	return a;
}

static NSDictionary *textAttrs(CGFloat size, BOOL bold, NSColor *color, NSTextAlignment align) {
	NSMutableParagraphStyle *p = [[NSMutableParagraphStyle alloc] init];
	[p setAlignment:fkAlign(align)];
	[p setLineBreakMode:NSLineBreakByTruncatingMiddle];
	return @{ NSFontAttributeName: bold ? [NSFont boldSystemFontOfSize:size] : [NSFont systemFontOfSize:size],
		NSForegroundColorAttributeName: color, NSParagraphStyleAttributeName: p };
}

// Nicht jedes AppKit kürzt beim Zeichnen: hier selbst, in der Mitte, damit die Endung lesbar bleibt
static NSString *fitted(NSString *s, CGFloat w, NSDictionary *at) {
	NSUInteger n = [s length], lo = 1, hi = n;
	NSString *best = @"…";
	if (n < 2 || [s sizeWithAttributes:at].width <= w) return s;
	while (lo <= hi) {
		NSUInteger k = (lo + hi) / 2, head = k - k / 2, tail = n - k / 2;
		head = [s rangeOfComposedCharacterSequenceAtIndex:head].location;
		if (tail < n && [s rangeOfComposedCharacterSequenceAtIndex:tail].location != tail) tail = NSMaxRange([s rangeOfComposedCharacterSequenceAtIndex:tail]);
		NSString *t = [NSString stringWithFormat:@"%@…%@", [s substringToIndex:head], [s substringFromIndex:tail]];
		if (k < n && [t sizeWithAttributes:at].width <= w) { best = t; lo = k + 1; } else hi = k - 1;
	}
	return best;
}
// Text zu messen kostet mehr, als ihn zu zeichnen: was schon einmal berechnet ist, bleibt
static id kept(NSString *key, id (^make)(void)) {
	static NSMutableDictionary *all;
	id v = all[key];
	if (!v) {
		if (!all || [all count] > 3000) all = [NSMutableDictionary dictionary];
		all[key] = v = make();
	}
	return v;
}
// Name unter einem Symbol: höchstens zwei Zeilen, getrennt an einem Leer- oder Bindezeichen, wenn eines günstig liegt
static NSArray *twoLines(NSString *s, CGFloat w, NSDictionary *at) {
	NSUInteger lo = 1, hi = [s length], k = 1, cut = 0;
	if (hi < 2 || [s sizeWithAttributes:at].width <= w) return @[ s ];
	while (lo <= hi) {
		NSUInteger m = (lo + hi) / 2;
		if ([[s substringToIndex:m] sizeWithAttributes:at].width <= w) { k = m; lo = m + 1; } else hi = m - 1;
	}
	for (NSUInteger i = k; i > k / 3 && !cut; i--) {
		unichar c = [s characterAtIndex:i - 1];
		if (c == ' ' || c == '-' || c == '_' || c == 0x2013 || c == ',' || c == ')') cut = i;
	}
	NSUInteger dot = [s rangeOfString:@"." options:NSBackwardsSearch].location;
	if (!cut && dot != NSNotFound && dot > 0 && dot <= k && [s length] - dot <= 6) cut = dot;      // sonst stünde etwa das „f“ von „.pdf“ allein da
	if (!cut) cut = [s rangeOfComposedCharacterSequenceAtIndex:k].location ?: k;
	return @[ [s substringToIndex:cut], fitted([s substringFromIndex:cut], w, at) ];
}
static NSArray *nameLines(NSString *s, CGFloat w, NSDictionary *at) {
	return kept([@"2" stringByAppendingString:s], ^id{ return twoLines(s, w, at); });       // immer dieselbe Breite und Schrift
}

static void drawText(NSString *s, NSRect r, CGFloat size, BOOL bold, NSColor *c, NSTextAlignment a) {
	NSDictionary *at = textAttrs(size, bold, c, a);
	if ([s length] * size > NSWidth(r))     // sonst passt es in jedem Fall
		s = kept([NSString stringWithFormat:@"%d %d %d %@", (int)NSWidth(r), (int)size, bold, s], ^id{ return fitted(s, NSWidth(r), at); });
	[s drawInRect:r withAttributes:at];
}

// Anzeigename: Standardordner übersetzt wie im Finder ("Documents" heißt auf Deutsch "Dokumente")
static NSString *nameOf(NSString *path) {
	if ([path isEqualToString:@"/"]) return @"Cloke HD";
	fc_special sp[] = { FC_DESKTOP, FC_DOCUMENTS, FC_DOWNLOADS, FC_MOVIES, FC_MUSIC, FC_PICTURES, FC_PUBLIC, FC_LIBRARY,
		FC_APPLICATIONS, FC_TRASH };
	for (size_t i = 0; i < sizeof sp / sizeof sp[0]; i++)
		if ([path isEqualToString:[NSString stringWithUTF8String:fc_special_path(sp[i])]])
			return FKLocalized([NSString stringWithUTF8String:fc_special_key(sp[i])]);
	if ([path isEqualToString:@"/System/Applications"]) return L("sidebar.applications");
	return [path lastPathComponent];
}

static NSString *dateString(time_t t) {
	static NSDateFormatter *day, *tf;
	if (!t) return @"--";
	BOOL en = [FKLanguage() isEqualToString:@"en"];
	if (!day) {
		day = [[NSDateFormatter alloc] init];
		[day setDateFormat:en ? @"MMM d, yyyy 'at' h:mm a" : @"dd.MM.yyyy, HH:mm"];
		tf = [[NSDateFormatter alloc] init];
		[tf setDateFormat:en ? @"h:mm a" : @"HH:mm"];
	}
	time_t now = (time_t)[[NSDate date] timeIntervalSince1970];
	struct tm a, b;
	localtime_r(&t, &a);
	localtime_r(&now, &b);
	NSDate *d = [NSDate dateWithTimeIntervalSince1970:t];
	if (a.tm_year == b.tm_year && a.tm_yday == b.tm_yday) return [NSString stringWithFormat:L("date.today"), [tf stringFromDate:d]];
	if (a.tm_year == b.tm_year && a.tm_yday == b.tm_yday - 1) return [NSString stringWithFormat:L("date.yesterday"), [tf stringFromDate:d]];
	return [day stringFromDate:d];
}

static NSString *sizeString(int64_t b) {
	char s[64]; fc_format_size(b, ![FKLanguage() isEqualToString:@"en"], s, sizeof s);
	return [NSString stringWithUTF8String:s];
}

// Keine eigene Fensterleiste (wie der Finder): Inhalt bis oben, die Ampel liegt darüber. Unter ClokeOS setzt
// macapps/appkit/titlebar.m daraus _CLOKE_TITLEBAR = overlay; unter macOS macht AppKit dasselbe.
void FKHideTitlebar(NSWindow *w) {
	[w setStyleMask:[w styleMask] | NSWindowStyleMaskFullSizeContentView];
	if ([w respondsToSelector:@selector(setTitlebarAppearsTransparent:)]) [w setTitlebarAppearsTransparent:YES];
	if ([w respondsToSelector:@selector(setTitleVisibility:)]) [w setTitleVisibility:NSWindowTitleHidden];
	// PureDarwins AppKit (26.5) legt die Ebene mit den Ampelknöpfen über den Inhalt nur an, wenn eine Ansicht in den Fensterrahmen
	// kommt, nicht beim Umschalten auf FullSizeContentView: den Inhalt einmal austauschen. Anderswo ohne Wirkung.
	NSView *content = [w contentView];
	if (content) {
		[w setContentView:[[NSView alloc] initWithFrame:[content frame]]];
		[w setContentView:content];
	}
}

// ------------------------------------------------------------------------------------------------ Eintrag
// Overlay-Rollbalken auch auf PureDarwins AppKit: dort gibt es kein -setScrollerStyle:, die Rollansicht zieht die
// Balkenbreite immer vom Inhalt ab. FKScrollView legt den Inhalt über die volle Breite und den Balken schmal darüber;
// FKOverlayScroller zeichnet nur die Kapsel und blendet sie eine Sekunde nach dem Scrollen aus. Wo das AppKit
// Overlay-Balken selbst kann (macOS, ClokeOS' Darling-AppKit), bleibt alles nativ.
static BOOL fkNativeOverlay(void)
{
	return [NSScrollView instancesRespondToSelector:@selector(setScrollerStyle:)];
}

@interface FKOverlayScroller : NSScroller
@property CGFloat fade;
@property (strong) NSTimer *fadeTimer;
- (void)wake;
@end

@implementation FKOverlayScroller
- (BOOL)isOpaque { return NO; }
- (void)wake
{
	self.fade = 1;
	[self setNeedsDisplay:YES];
	[self.fadeTimer invalidate];
	self.fadeTimer = [NSTimer scheduledTimerWithTimeInterval:1.0 target:self selector:@selector(dim:) userInfo:nil repeats:NO];
}
- (void)dim:(NSTimer *)t
{
	self.fade = 0;
	[self setNeedsDisplay:YES];
}
- (void)setDoubleValue:(double)v { [super setDoubleValue:v]; [self wake]; }
- (void)setKnobProportion:(CGFloat)p { [super setKnobProportion:p]; [self setNeedsDisplay:YES]; }
- (void)mouseDown:(NSEvent *)e { [self wake]; [super mouseDown:e]; }
- (void)drawRect:(NSRect)dirty
{
	if (self.fade <= 0 || [self knobProportion] >= 1 || ![self isEnabled]) return;
	NSRect k = [self rectForPart:NSScrollerKnob];
	if (NSIsEmptyRect(k)) return;
	BOOL vertical = NSHeight([self bounds]) > NSWidth([self bounds]);
	k = vertical ? NSMakeRect(NSMaxX([self bounds]) - 9, NSMinY(k) + 2, 6, NSHeight(k) - 4)
	             : NSMakeRect(NSMinX(k) + 2, NSMaxY([self bounds]) - 9, NSWidth(k) - 4, 6);
	NSBezierPath *p = [NSBezierPath bezierPathWithRoundedRect:k xRadius:3 yRadius:3];
	[[NSColor colorWithCalibratedWhite:0 alpha:.38 * self.fade] setFill];
	[p fill];
	[[NSColor colorWithCalibratedWhite:1 alpha:.35 * self.fade] setStroke];
	[p setLineWidth:.5];
	[p stroke];
}
@end

@interface FKScrollView : NSScrollView
@end

@implementation FKScrollView
- (instancetype)initWithFrame:(NSRect)f
{
	if ((self = [super initWithFrame:f]) && !fkNativeOverlay()) {
		FKOverlayScroller *v = [[FKOverlayScroller alloc] initWithFrame:NSMakeRect(0, 0, 11, 100)];
		[self setVerticalScroller:v];
	}
	if (fkNativeOverlay()) [(id)self setScrollerStyle:1 /* NSScrollerStyleOverlay */];
	return self;
}
- (void)tile
{
	[super tile];
	if (fkNativeOverlay()) return;
	NSRect b = [self bounds];
	[[self contentView] setFrame:b];
	if ([self hasVerticalScroller]) [[self verticalScroller] setFrame:NSMakeRect(NSMaxX(b) - 11, NSMinY(b), 11, NSHeight(b))];
}
- (void)reflectScrolledClipView:(NSClipView *)cv
{
	[super reflectScrolledClipView:cv];
	if (!fkNativeOverlay() && [[self verticalScroller] isKindOfClass:[FKOverlayScroller class]])
		[(FKOverlayScroller *)[self verticalScroller] wake];
}
@end

@interface FKItem : NSObject
@property (copy) NSString *name, *path;
@property fc_kind kind;
@property BOOL isDir, hidden, dimmed;
@property int64_t size;
@property time_t mtime;
@end
@implementation FKItem
@end

// ------------------------------------------------------------------------------------------------ Vorschauen
// Symbole zeigen wie im Finder, was in der Datei steckt: das Bild, die erste Seite, eine Szene, die Plattenhülle, eine Schriftprobe. Das
// rechnen eigene Prozesse (pd26/preview/clthumb.c), bis dahin steht das normale Symbol da. Text und Quellcode zeichnet Fundus selbst.
#define FK_THUMBS 500                   // so viele Bilder bleiben im Speicher, jedes höchstens 64 KB
#define FK_THUMB_SIDE 128               // Bildpunkte: doppelt so groß wie das Symbol
static NSString *const FKThumbReady = @"com.clokeos.fundus.thumb";      // object: Pfad

@interface FKThumb : NSObject
@property (strong) NSImage *image;
@property BOOL done;
@property CFAbsoluteTime asked;
@property NSUInteger used;
@end
@implementation FKThumb
@end

static NSMutableDictionary *gThumbs, *gSnippets;
static NSUInteger gThumbClock;

static NSString *previewKey(FKItem *it) { return [NSString stringWithFormat:@"%@|%ld", it.path, (long)it.mtime]; }

// auf FK_THUMB_SIDE verkleinern, Ecken runden, feiner Rand; was durchsichtig ist (Symbole, Zeichnungen), bleibt, wie es ist
static uint8_t *finishThumb(uint8_t *px, int *w, int *h, cl_show kind) {
	int W = *w, H = *h, clear = 0;
	if (MAX(W, H) > FK_THUMB_SIDE) {
		int w2 = MAX(1, W / 2), h2 = MAX(1, H / 2);
		for (int y = 0; y < h2; y++)
			for (int x = 0; x < w2; x++)
				for (int c = 0; c < 4; c++) {
					int x1 = MIN(W - 1, x * 2 + 1), y1 = MIN(H - 1, y * 2 + 1);
					px[(y * w2 + x) * 4 + c] = (uint8_t)((px[(y * 2 * W + x * 2) * 4 + c] + px[(y * 2 * W + x1) * 4 + c] +
					                                      px[(y1 * W + x * 2) * 4 + c] + px[(y1 * W + x1) * 4 + c] + 2) / 4);
				}
		W = *w = w2; H = *h = h2;
	}
	for (int i = 0; i < W * H; i++) clear += px[i * 4 + 3] < 250;
	if (clear > W * H / 200 || MAX(W, H) < 48 || kind == CL_SHOW_VECTOR || kind == CL_SHOW_MODEL) return px;
	float r = kind == CL_SHOW_AUDIO ? 12 : kind == CL_SHOW_PICTURE || kind == CL_SHOW_MOVIE ? 9 : 4;
	float dark = kind == CL_SHOW_PICTURE || kind == CL_SHOW_MOVIE || kind == CL_SHOW_AUDIO ? 0.14f : 0.24f;
	for (int y = 0; y < H; y++)
		for (int x = 0; x < W; x++) {
			float dx = fabsf(x + 0.5f - W / 2.f) - (W / 2.f - r), dy = fabsf(y + 0.5f - H / 2.f) - (H / 2.f - r);
			float d = hypotf(MAX(dx, 0), MAX(dy, 0)) + MIN(MAX(dx, dy), 0) - r;     // Abstand zum Rand, innen negativ
			if (d < -3) continue;
			float in = MIN(1, MAX(0, 0.5f - d)), line = dark * MIN(1, MAX(0, d + 2.5f));
			uint8_t *p = px + (y * W + x) * 4;
			for (int c = 0; c < 3; c++) p[c] = (uint8_t)(p[c] * (1 - line) * in + 0.5f);
			p[3] = (uint8_t)(p[3] * in + 0.5f);
		}
	return px;
}

static NSImage *imageFromPixels(const uint8_t *px, int w, int h) {
	NSBitmapImageRep *r = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:w pixelsHigh:h bitsPerSample:8
		samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:w * 4 bitsPerPixel:32];
	uint8_t *to = [r bitmapData];
	if (!to) return nil;
	for (int y = 0; y < h; y++) memcpy(to + y * [r bytesPerRow], px + y * w * 4, (size_t)w * 4);
	NSImage *i = [[NSImage alloc] initWithSize:NSMakeSize(w, h)];
	[i addRepresentation:r];
	return i;
}

static void thumbDone(const char *path, int64_t mtime, uint8_t *px, int w, int h) {     // im Hintergrundfaden
	@autoreleasepool {
		NSString *p = [[NSFileManager defaultManager] stringWithFileSystemRepresentation:path length:strlen(path)];
		if (px) px = finishThumb(px, &w, &h, cl_show_kind(path));
		dispatch_async(dispatch_get_main_queue(), ^{
			FKThumb *t = p ? gThumbs[[NSString stringWithFormat:@"%@|%ld", p, (long)mtime]] : nil;
			t.done = YES;
			if (px) {
				if (t) t.image = imageFromPixels(px, w, h);
				free(px);
				if (t) [[NSNotificationCenter defaultCenter] postNotificationName:FKThumbReady object:p];
			}
		});
	}
}

static NSImage *thumbnail(FKItem *it) {
	if (it.size == 0 || cl_show_kind([it.path fileSystemRepresentation]) == CL_SHOW_NONE) return nil;
	if (!gThumbs) { gThumbs = [NSMutableDictionary dictionary]; cl_thumb_setup(thumbDone); }
	NSString *k = previewKey(it);
	FKThumb *t = gThumbs[k];
	CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
	if (!t) {
		if ([gThumbs count] >= FK_THUMBS) {     // das am längsten nicht Gezeigte vergessen
			NSArray *old = [[gThumbs allKeys] sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
				FKThumb *x = gThumbs[a], *y = gThumbs[b];
				return x.used < y.used ? NSOrderedAscending : x.used > y.used ? NSOrderedDescending : NSOrderedSame; }];
			[gThumbs removeObjectsForKeys:[old subarrayWithRange:NSMakeRange(0, FK_THUMBS / 4)]];
		}
		gThumbs[k] = t = [[FKThumb alloc] init];
	}
	t.used = ++gThumbClock;
	if (!t.done && now - t.asked > 2) {     // noch einmal fragen heißt vorrücken: was gerade zu sehen ist, kommt zuerst
		t.asked = now;
		cl_thumb_want([it.path fileSystemRepresentation], it.mtime, it.size);
	}
	return t.image;
}

// für die eingebaute Übersicht, wenn das Vorschauprogramm fehlt
static BOOL hasImagePreview(FKItem *it) {
	return it.kind == FC_IMAGE && it.size > 0 && it.size < 40 << 20 &&
	       [@[ @"png", @"jpg", @"jpeg", @"gif", @"tif", @"tiff", @"bmp" ] containsObject:[[it.path pathExtension] lowercaseString]];
}
static NSImage *loadPreviewImage(NSString *path) {
	NSImage *src = nil;
	@try { src = [[NSImage alloc] initWithContentsOfFile:path]; } @catch (NSException *e) { src = nil; }
	NSSize sz = src ? [src size] : NSZeroSize;
	return sz.width < 1 || sz.height < 1 ? nil : src;
}

static BOOL hasTextPreview(FKItem *it) { return (it.kind == FC_TEXT || it.kind == FC_CODE) && it.size > 0; }

static NSString *textSnippet(FKItem *it, NSUInteger maxBytes) {
	if (!hasTextPreview(it)) return nil;
	if (!gSnippets) gSnippets = [NSMutableDictionary dictionary];
	NSString *k = [previewKey(it) stringByAppendingFormat:@"|%lu", (unsigned long)maxBytes];
	NSString *t = gSnippets[k];
	if (t) return t;
	FILE *f = fopen([it.path UTF8String], "rb");
	if (!f) return nil;
	char *buf = malloc(maxBytes + 1);
	size_t n = fread(buf, 1, maxBytes, f);
	fclose(f);
	buf[n] = 0;
	if (!memchr(buf, 0, n)) t = [[NSString alloc] initWithBytes:buf length:n encoding:NSUTF8StringEncoding];   // sonst kein Text
	else t = @"";
	if (!t) t = [[NSString alloc] initWithBytes:buf length:n encoding:NSISOLatin1StringEncoding];
	free(buf);
	if (!t) t = @"";
	gSnippets[k] = t;
	return t;
}

static NSRect fitRect(NSSize s, NSRect box) {
	CGFloat f = MIN(NSWidth(box) / s.width, NSHeight(box) / s.height);
	NSSize d = NSMakeSize(s.width * f, s.height * f);
	return NSMakeRect(NSMidX(box) - d.width / 2, NSMidY(box) - d.height / 2, d.width, d.height);
}

// Vorschau eines Eintrags in box zeichnen; NO, wenn es keine gibt (dann das normale Icon)
static BOOL drawPreview(FKItem *it, NSRect box, CGFloat alpha, BOOL small) {
	static int mode = -1;   // FUNDUS_PREVIEW=0 aus, =img nur Bilder, =text nur Text (zur Fehlersuche)
	if (mode < 0) { const char *e = getenv("FUNDUS_PREVIEW"); mode = !e ? 3 : !strcmp(e, "0") ? 0 : !strcmp(e, "img") ? 1 : !strcmp(e, "text") ? 2 : 3; }
	if (!mode) return NO;
	TR("preview %s", [it.name UTF8String]);
	NSImage *t = (mode & 1) ? thumbnail(it) : nil;
	if (t) {
		NSSize sz = [t size];
		NSRect in = NSInsetRect(box, small ? 1 : 2, small ? 1 : 2);
		if (!small && MAX(sz.width, sz.height) < 48) in = NSMakeRect(NSMidX(box) - sz.width / 2, NSMidY(box) - sz.height / 2, sz.width, sz.height);
		NSRect r = fitRect(sz, in);
		[t drawInRect:r fromRect:NSZeroRect operation:NSCompositeSourceOver fraction:alpha respectFlipped:YES hints:nil];
		return YES;
	}
	// was ein richtiges Vorschaubild bekommt, zeigt bis dahin sein Symbol und nicht seinen Quelltext
	if ((mode & 2) && hasTextPreview(it) && !small && cl_show_kind([it.path fileSystemRepresentation]) == CL_SHOW_NONE) {
		NSString *txt = textSnippet(it, 1200);
		if (![txt length]) return NO;
		CGFloat h = NSHeight(box) - 4, w = round(h * 0.78);
		NSRect page = NSMakeRect(NSMidX(box) - w / 2, NSMinY(box) + 2, w, h);
		[[NSColor whiteColor] setFill];
		NSRectFill(page);
		[rgb(0, 0, 0, 0.2) setStroke];
		[NSBezierPath strokeRect:NSInsetRect(page, 0.5, 0.5)];
		NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
		[ps setLineBreakMode:NSLineBreakByCharWrapping];
		NSFont *font = it.kind == FC_CODE ? [NSFont userFixedPitchFontOfSize:4] : [NSFont systemFontOfSize:4];
		if (!font) font = [NSFont systemFontOfSize:4];
		[txt drawInRect:NSInsetRect(page, 4, 4) withAttributes:@{ NSFontAttributeName: font,
			NSForegroundColorAttributeName: rgb(40, 40, 45, alpha), NSParagraphStyleAttributeName: ps }];
		return YES;
	}
	return NO;
}

// ------------------------------------------------------------------------------------------------ kleine Knöpfe
typedef NS_ENUM(NSInteger, FKGlyph) { FKGlyphBack, FKGlyphForward, FKGlyphIcons, FKGlyphList, FKGlyphNewFolder, FKGlyphUp, FKGlyphSearch };

@interface FKToolButton : NSView
@property FKGlyph glyph;
@property BOOL enabled, selected, pressed;
@property (weak) id target;
@property SEL action;
@end
@implementation FKToolButton
- (BOOL)isFlipped { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (void)drawRect:(NSRect)dirty {
	NSRect b = [self bounds];
	if (self.selected || self.pressed) pill(NSInsetRect(b, 3, 3), self.pressed ? fkPillSel() : fkPillSel());
	[(self.enabled ? fkGlyph() : fkTertiary()) set];
	CGFloat mx = NSMidX(b), my = NSMidY(b);
	NSBezierPath *p = [NSBezierPath bezierPath];
	[p setLineWidth:1.8];
	[p setLineCapStyle:NSRoundLineCapStyle];
	[p setLineJoinStyle:NSRoundLineJoinStyle];
	switch (self.glyph) {
	case FKGlyphBack: [p moveToPoint:NSMakePoint(mx + 3, my - 7)]; [p lineToPoint:NSMakePoint(mx - 4, my)]; [p lineToPoint:NSMakePoint(mx + 3, my + 7)]; [p stroke]; break;
	case FKGlyphForward: [p moveToPoint:NSMakePoint(mx - 3, my - 7)]; [p lineToPoint:NSMakePoint(mx + 4, my)]; [p lineToPoint:NSMakePoint(mx - 3, my + 7)]; [p stroke]; break;
	case FKGlyphUp: [p moveToPoint:NSMakePoint(mx - 7, my + 3)]; [p lineToPoint:NSMakePoint(mx, my - 4)]; [p lineToPoint:NSMakePoint(mx + 7, my + 3)]; [p stroke]; break;
	case FKGlyphIcons:
		for (int i = 0; i < 4; i++) {
			NSBezierPath *q = [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(mx - 7.5 + (i % 2) * 8.5, my - 7.5 + (i / 2) * 8.5, 6.5, 6.5) xRadius:1.8 yRadius:1.8];
			[q setLineWidth:1.5]; [q stroke];
		}
		break;
	case FKGlyphList:
		for (int i = 0; i < 3; i++) {
			[[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(mx - 8.5, my - 6.6 + i * 5.5, 2.6, 2.6)] fill];
			[p moveToPoint:NSMakePoint(mx - 3.5, my - 5.3 + i * 5.5)]; [p lineToPoint:NSMakePoint(mx + 8.5, my - 5.3 + i * 5.5)];
		}
		[p setLineWidth:1.6]; [p stroke];
		break;
	case FKGlyphNewFolder: {
		NSBezierPath *f = [NSBezierPath bezierPath];
		[f moveToPoint:NSMakePoint(mx - 9, my + 6)]; [f lineToPoint:NSMakePoint(mx - 9, my - 6)]; [f lineToPoint:NSMakePoint(mx - 3, my - 6)];
		[f lineToPoint:NSMakePoint(mx - 1, my - 4)]; [f lineToPoint:NSMakePoint(mx + 9, my - 4)]; [f lineToPoint:NSMakePoint(mx + 9, my + 6)]; [f closePath];
		[f setLineWidth:1.5]; [f setLineJoinStyle:NSRoundLineJoinStyle]; [f stroke];
		[p setLineWidth:1.5];
		[p moveToPoint:NSMakePoint(mx, my - 1.5)]; [p lineToPoint:NSMakePoint(mx, my + 3.5)];
		[p moveToPoint:NSMakePoint(mx - 2.5, my + 1)]; [p lineToPoint:NSMakePoint(mx + 2.5, my + 1)]; [p stroke];
		break; }
	case FKGlyphSearch: {
		NSBezierPath *c = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(mx - 7, my - 7, 11, 11)];
		[c setLineWidth:1.8]; [c stroke];
		[p moveToPoint:NSMakePoint(mx + 2.5, my + 2.5)]; [p lineToPoint:NSMakePoint(mx + 7, my + 7)]; [p stroke];
		break; }
	}
}
- (void)mouseDown:(NSEvent *)e { if (self.enabled) { self.pressed = YES; [self setNeedsDisplay:YES]; } }
- (void)mouseUp:(NSEvent *)e {
	if (!self.pressed) return;
	self.pressed = NO; [self setNeedsDisplay:YES];
	NSPoint p = [self convertPoint:[e locationInWindow] fromView:nil];
	if (NSPointInRect(p, [self bounds]) && self.target && self.action) [NSApp sendAction:self.action to:self.target from:self];
}
@end

// Leiste oben: Hintergrund und Kapseln hinter den Knopfgruppen (wie in der Finder-Leiste von macOS 27)
// Ohne sichtbare Titelleiste ziehen Kopfzeile und freier Rand der Seitenleiste das Fenster, Doppelklick zoomt (wie im Finder)
static void fkTitlebarMouseDown(NSView *v, NSEvent *e) {
	NSWindow *w = [v window];
	if ([e clickCount] == 2) [w performZoom:nil];
	else if ([w respondsToSelector:@selector(performWindowDragWithEvent:)]) [w performWindowDragWithEvent:e];
}

@interface FKHeaderView : NSView
@property (strong) NSArray *pills;   // NSValue (NSRect)
@end
@implementation FKHeaderView
- (BOOL)isFlipped { return YES; }
- (void)mouseDown:(NSEvent *)e { fkTitlebarMouseDown(self, e); }
- (NSView *)hitTest:(NSPoint)p {   // der Titel ist nur Beschriftung, PureDarwins NSTextField behielte den Klick
	NSView *v = [super hitTest:p];
	return [v isKindOfClass:[NSTextField class]] && ![(NSTextField *)v isEditable] ? self : v;
}
- (void)drawRect:(NSRect)dirty {
	// Titel und Suchfeld behalten ihre Farbe, bis man sie neu setzt: nach dem Wechsel zwischen Hell und Dunkel waren sie nicht zu sehen
	for (NSTextField *f in [self subviews])
		if ([f isKindOfClass:[NSTextField class]] && ![[f textColor] isEqual:fkText()]) [f setTextColor:fkText()];
	for (NSValue *v in self.pills) pill([v rectValue], fkPill());
	if ([self.pills count]) {   // Trennstrich in der Zurück/Vor-Kapsel
		NSRect r = [self.pills[0] rectValue];
		[fkLine() setFill];
		NSRectFillUsingOperation(NSMakeRect(NSMidX(r), NSMinY(r) + 9, 1, NSHeight(r) - 18), NSCompositeSourceOver);
	}
}
@end

// ------------------------------------------------------------------------------------------------ Seitenleiste
@interface FKSidebarView : NSView
@property (weak) FKBrowserView *browser;
@property (strong) NSArray *rows;   // je Zeile: @{title, path, icon} oder @{header}
@property (copy) NSString *current;
@property NSInteger dropRow;   // Ziehen: Zeile unter dem Zeiger (-1 keine)
- (NSInteger)rowAtPoint:(NSPoint)p;
@end

@interface FKItemsView : NSView <NSTextFieldDelegate>
@property (weak) FKBrowserView *browser;
@property (strong) NSArray *items;
@property (strong) NSMutableIndexSet *selection;
@property FKViewMode mode;
@property NSInteger anchor;
@property (strong) NSTextField *editor;
@property NSInteger editing;
@property (copy) NSString *typeAhead;
@property NSTimeInterval typeTime;
@property NSInteger dropIndex;   // Ziehen: Ordner unter dem Zeiger (-1 keiner)
@property BOOL dropOnView;       // Ziehen: Ablage in den angezeigten Ordner
@property NSRect band;           // Gummiband-Auswahl (leer = keine)
- (void)layoutForWidth:(CGFloat)w;
- (NSRect)rectOfItem:(NSInteger)i;
- (void)fkMoveForQuickLook:(NSEvent *)e;
- (BOOL)fkAutoscrollTo:(NSPoint)p;
@end

@interface FKPathBar : NSView
@property (weak) FKBrowserView *browser;
@property BOOL statusOnly;   // Statusleiste: nur der Text in der Mitte
@property (copy) NSString *path;
@property (copy) NSString *status;
@end

@class FKWatch;
@interface FKBrowserView () <NSTextFieldDelegate>
@property (strong) FKWatch *folderWatch, *volumesWatch, *discsWatch;
@property (strong) FKSidebarView *sidebar;
@property (strong) NSScrollView *scroll;
@property (strong) FKItemsView *itemsView;
@property (strong) FKPathBar *pathBar;
@property (strong) FKHeaderView *header;
@property (strong) FKToolButton *backButton, *forwardButton, *iconsButton, *listButton, *folderButton, *searchButton;
@property (strong) FKPathBar *statusBar;
@property BOOL searchOpen;
@property (strong) NSTextField *search, *titleLabel;
@property (strong) NSMutableArray *history;
@property NSInteger historyPos;
@property (copy, readwrite) NSString *directory;
@property fc_sort sortBy;
@property BOOL sortDesc;
- (void)itemsDoubleClicked:(NSInteger)index;
- (void)selectionChanged;
- (void)sortByColumn:(fc_sort)s;
- (NSMenu *)contextMenuForItem:(NSInteger)index;
- (void)toggleQuickLook;
- (BOOL)quickLookVisible;
- (void)quickLookStep:(NSInteger)by;
@end

static void fkRunDrag(FKItemsView *src, NSEvent *ev, NSPoint startInWindow, NSInteger grabbed);
static BOOL fkCompositorDrags(void);
static NSMutableArray *gClipboard;
static BOOL gClipboardCut;

// Kopierte Dateien liegen in der Zwischenablage des Systems, so tauscht Fundus sie mit anderen Programmen aus (auch mit
// Linux-Programmen). gClipboard bleibt für zweierlei: ob ausgeschnitten wurde, und für AppKits ohne Zwischenablage.
static void fkClipboardSet(NSArray *paths, BOOL cut) {
	if (![paths count]) return;
	gClipboard = [paths mutableCopy];
	gClipboardCut = cut;
	NSPasteboard *pb = [NSPasteboard generalPasteboard];
	if (!pb) return;
	// writeObjects: gibt auf PureDarwin nur die erste von mehreren Dateien weiter. public.file-url geht dort als
	// text/uri-list hinaus, darum steht gleich die ganze Liste darin; Mac-Programme lesen NSFilenamesPboardType.
	NSMutableString *list = [NSMutableString string];
	for (NSString *p in paths) [list appendFormat:@"%@\r\n", [[NSURL fileURLWithPath:p] absoluteString]];
	[pb declareTypes:@[ @"public.file-url", NSFilenamesPboardType, NSPasteboardTypeString ] owner:nil];
	[pb setString:list forType:@"public.file-url"];
	[pb setPropertyList:paths forType:NSFilenamesPboardType];
	[pb setString:[paths componentsJoinedByString:@"\n"] forType:NSPasteboardTypeString];   // Einfügen im Terminal: der Pfad
}

static BOOL fkClipboardHasFiles(void) {
	NSPasteboard *pb = [NSPasteboard generalPasteboard];
	if (!pb) return [gClipboard count] > 0;
	return [pb availableTypeFromArray:@[ @"public.file-url", NSFilenamesPboardType ]] != nil;
}

// Linux-Programme nennen Pfade aus ihrem eigenen Baum ohne /TUX.
static NSString *fkClipboardPath(NSString *path) {
	struct stat st;
	for (NSString *prefix in @[ @"", @"/TUX" ]) {
		NSString *full = ClokeExistingPath([prefix stringByAppendingString:path]);
		if (lstat([full UTF8String], &st) == 0) return full;
	}
	return nil;
}

static NSArray *fkPathsOn(NSPasteboard *pb) {
	NSMutableArray *out = [NSMutableArray array];
	NSArray *names = [pb propertyListForType:NSFilenamesPboardType];
	if ([names isKindOfClass:[NSArray class]])
		for (NSString *n in names) {
			NSString *p = fkClipboardPath(n);
			if (p) [out addObject:p];
		}
	return out;
}

// cut: ob die Dateien aus Fundus stammen und dort ausgeschnitten wurden
static NSArray *fkClipboardGet(BOOL *cut) {
	NSPasteboard *pb = [NSPasteboard generalPasteboard];
	*cut = gClipboardCut;
	if (!pb) return gClipboard;
	NSArray *out = fkClipboardHasFiles() ? fkPathsOn(pb) : @[];
	if (![out isEqualToArray:gClipboard ?: @[]]) *cut = NO;
	return out;
}

// open zeigt für Archive, Images und Pakete eigene Fenster und läuft so lange: nicht darauf warten
static void fkOpenArgs(NSArray *args) {
	dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
		const char **argv = calloc([args count], sizeof *argv);
		int n = 0;
		for (NSString *a in args) argv[n++] = [a UTF8String];
		int failed = fc_open_args(argv, n);
		free(argv);
		if (failed) dispatch_async(dispatch_get_main_queue(), ^{ NSBeep(); });
	});
}
static void fkOpen(NSString *path, NSString *with) { fkOpenArgs(with ? @[ @"-b", with, path ] : @[ path ]); }

// Meldet, dass in einem Ordner etwas dazukam oder verschwand. Gesammelt: beim Kopieren kommen die Ereignisse zu Hunderten
@interface FKWatch : NSObject
- (instancetype)initWithPath:(NSString *)path changed:(void (^)(void))changed;
- (void)stop;
@end
@implementation FKWatch {
	dispatch_source_t _source;
	BOOL _waiting;
}
- (instancetype)initWithPath:(NSString *)path changed:(void (^)(void))changed {
	if (!(self = [super init])) return nil;
	int fd = open([path UTF8String], O_EVTONLY | O_CLOEXEC);
	if (fd < 0) return nil;
	_source = dispatch_source_create(DISPATCH_SOURCE_TYPE_VNODE, (uintptr_t)fd, DISPATCH_VNODE_WRITE | DISPATCH_VNODE_DELETE | DISPATCH_VNODE_RENAME | DISPATCH_VNODE_REVOKE,
	                                 dispatch_get_main_queue());
	if (!_source) { close(fd); return nil; }
	__weak FKWatch *weak = self;
	dispatch_source_set_event_handler(_source, ^{
		FKWatch *w = weak;
		if (!w || w->_waiting) return;
		w->_waiting = YES;
		dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC * 3 / 10), dispatch_get_main_queue(), ^{
			FKWatch *later = weak;
			if (!later) return;
			later->_waiting = NO;
			if (later->_source) changed();
		});
	});
	dispatch_source_set_cancel_handler(_source, ^{ close(fd); });
	dispatch_resume(_source);
	return self;
}
- (void)stop { if (_source) dispatch_source_cancel(_source); _source = nil; }
- (void)dealloc { [self stop]; }
@end

#define EJECT_W 30      // Knopf am Ende der Zeile
@implementation FKSidebarView
- (BOOL)isFlipped { return YES; }
- (void)rebuild {
	NSMutableArray *r = [NSMutableArray array];
	[r addObject:@{ @"header": L("sidebar.favorites") }];
	fc_special fav[] = { FC_APPLICATIONS, FC_DESKTOP, FC_DOCUMENTS, FC_DOWNLOADS, FC_HOME, FC_MOVIES, FC_MUSIC, FC_PICTURES };
	static const char *glyph[FC_SPECIAL_COUNT];
	glyph[FC_APPLICATIONS] = "apps"; glyph[FC_DESKTOP] = "dock"; glyph[FC_DOCUMENTS] = "file-text";
	glyph[FC_DOWNLOADS] = "download"; glyph[FC_HOME] = "house"; glyph[FC_MOVIES] = "film";
	glyph[FC_MUSIC] = "music"; glyph[FC_PICTURES] = "image";
	for (size_t i = 0; i < sizeof fav / sizeof fav[0]; i++) {
		NSString *p = [NSString stringWithUTF8String:fc_special_path(fav[i])];
		TR("s fav %zu %s", i, fc_special_path(fav[i]));
		BOOL isDir = NO;
		if (!fkExists(p, &isDir) || !isDir) continue;
		NSString *t = fav[i] == FC_HOME ? [p lastPathComponent] : FKLocalized([NSString stringWithUTF8String:fc_special_key(fav[i])]);
		[r addObject:@{ @"title": t, @"path": p, @"icon": [NSString stringWithUTF8String:glyph[fav[i]]] }];
	}
	TR("s locations");
	[r addObject:@{ @"header": L("sidebar.locations") }];
	[r addObject:@{ @"title": @"Cloke HD", @"path": @"/", @"icon": @"hard-drive" }];
	fc_list vl;
	if (fc_read_dir("/Volumes", 0, &vl)) vl.n = 0, vl.v = NULL;
	struct stat root = {0}, vs;
	NSArray *discs = ClokeDiscs();
	stat("/", &root);
	for (int k = 0; k < vl.n; k++) {
		NSString *v = [NSString stringWithUTF8String:vl.v[k].name];
		if (!v || !vl.v[k].is_dir) continue;
		NSString *p = [@"/Volumes" stringByAppendingPathComponent:v];
		// /Volumes/<Name des Startvolumes> verweist auf /, und das steht schon oben
		if (!stat([p UTF8String], &vs) && vs.st_dev == root.st_dev && vs.st_ino == root.st_ino) continue;
		NSString *icon = @"external-drive";
		for (NSDictionary *disc in discs) if ([disc[@"volume"] isEqualToString:p]) icon = @"disc";
		[r addObject:@{ @"title": v, @"path": p, @"icon": icon, @"eject": @YES }];
	}
	fc_list_free(&vl);
	for (NSDictionary *disc in discs)       // Audio-CDs und die meisten Blu-rays haben kein Volume
		if (![disc[@"volume"] length] && ![disc[@"kind"] isEqualToString:@"data"])
			[r addObject:@{ @"title": [disc[@"name"] length] ? disc[@"name"] : L("sidebar.disc"), @"path": disc[@"device"], @"icon": @"disc", @"eject": @YES }];
	TR("s volumes done");
	BOOL d = NO;
	if (fkExists(@"/NT", &d) && d)
		[r addObject:@{ @"title": L("sidebar.nt"), @"path": @"/NT", @"icon": @"windows-app" }];
	if (fkExists(@"/TUX", &d) && d)
		[r addObject:@{ @"title": L("sidebar.tux"), @"path": @"/TUX", @"icon": @"terminal" }];
	[r addObject:@{ @"title": L("sidebar.trash"), @"path": [NSString stringWithUTF8String:fc_special_path(FC_TRASH)], @"icon": @"trash-2" }];
	TR("s rows");
	self.rows = r;
	[self setNeedsDisplay:YES];
	TR("s done");
}
- (CGFloat)yOfRow:(NSInteger)i {
	CGFloat y = 52;   // darüber sitzt die Ampel (keine eigene Fensterleiste, wie im Finder)
	for (NSInteger k = 0; k < i; k++) y += self.rows[k][@"header"] ? (k ? 34 : 26) : 30;
	return y;
}
- (void)drawRect:(NSRect)dirty {
	[fkSidebar() setFill];
	NSRectFill([self bounds]);
	for (NSInteger i = 0; i < (NSInteger)[self.rows count]; i++) {
		NSDictionary *row = self.rows[i];
		CGFloat y = [self yOfRow:i];
		if (row[@"header"]) {
			drawText(row[@"header"], NSMakeRect(18, y + (i ? 14 : 6), NSWidth([self bounds]) - 24, 16), 11, YES, fkTertiary(), NSLeftTextAlignment);
			continue;
		}
		NSRect r = NSMakeRect(10, y, NSWidth([self bounds]) - 20, 28);
		BOOL drop = i == self.dropRow && self.dropRow > 0;
		if (drop || [row[@"path"] isEqualToString:self.current]) {
			[(drop ? accent() : fkSideSel()) setFill];
			[[NSBezierPath bezierPathWithRoundedRect:r xRadius:8 yRadius:8] fill];
		}
		CLDrawSymbol(row[@"icon"], NSMakeRect(19, y + 5, 18, 18), CLAccent(), CLSymbolDuo, 0);
		drawText(row[@"title"], NSMakeRect(45, y + 6, NSWidth(r) - 40 - (row[@"eject"] ? EJECT_W - 4 : 0), 18), 13, NO, drop ? [NSColor whiteColor] : fkText(), NSLeftTextAlignment);
		if (row[@"eject"]) CLDrawSymbol(@"eject", NSMakeRect(NSMaxX(r) - 23, y + 7, 14, 14), fkSecondary(), CLSymbolDuo, 0);
	}
}
- (NSInteger)rowAtPoint:(NSPoint)p {
	for (NSInteger i = 0; i < (NSInteger)[self.rows count]; i++) {
		CGFloat y = [self yOfRow:i];
		if (p.y >= y && p.y < y + 30 && self.rows[i][@"path"]) return i;
	}
	return -1;
}
- (void)mouseDown:(NSEvent *)e {
	if ([self rowAtPoint:[self convertPoint:[e locationInWindow] fromView:nil]] < 0) { fkTitlebarMouseDown(self, e); return; }
	NSPoint p = [self convertPoint:[e locationInWindow] fromView:nil];
	NSInteger i = [self rowAtPoint:p];
	if (i < 0) return;
	NSString *path = self.rows[i][@"path"];
	if (!self.rows[i][@"eject"] || p.x < NSWidth([self bounds]) - 10 - EJECT_W) {
		if ([path hasPrefix:@"/dev/"]) fkOpenArgs(@[ @"-a", @"Player", path ]);
		else [self.browser goTo:path];
		return;
	}
	fkOpenArgs(@[ @"--eject", path ]);       // Fenster auf dem Volume schließen sich, sobald es weg ist (directoryChanged)
}
@end

// ------------------------------------------------------------------------------------------------ Pfadleiste
@implementation FKPathBar
- (BOOL)isFlipped { return YES; }
- (NSArray *)parts {
	NSMutableArray *a = [NSMutableArray array];
	NSString *p = self.path;
	while ([p length]) {
		[a insertObject:p atIndex:0];
		if ([p isEqualToString:@"/"]) break;
		p = [p stringByDeletingLastPathComponent];
		if (![p length]) p = @"/";
	}
	return a;
}
- (void)drawRect:(NSRect)dirty {
	[fkContent() setFill];
	NSRectFill([self bounds]);
	[fkLine() setFill];
	NSRectFillUsingOperation(NSMakeRect(0, 0, NSWidth([self bounds]), 1), NSCompositeSourceOver);
	if (self.statusOnly) {
		drawText(self.status ? self.status : @"", NSMakeRect(10, 4, NSWidth([self bounds]) - 20, 15), 11, NO, fkSecondary(), NSCenterTextAlignment);
		return;
	}
	CGFloat x = 12;
	NSArray *parts = [self parts];
	for (NSUInteger i = 0; i < [parts count]; i++) {
		NSString *n = nameOf(parts[i]);
		CLDrawIcon(iconFor(parts[i], FC_FOLDER), NSMakeRect(x - 1, 4, 16, 16), 1);
		x += 17;
		NSDictionary *at = textAttrs(11, NO, fkSecondary(), NSLeftTextAlignment);
		CGFloat w = MIN([n sizeWithAttributes:at].width + 2, 160);
		[n drawInRect:NSMakeRect(x, 4, w, 15) withAttributes:at];
		x += w + 4;
		if (i + 1 < [parts count]) { drawText(@"›", NSMakeRect(x, 3, 10, 16), 12, NO, fkTertiary(), NSLeftTextAlignment); x += 12; }
	}
}
- (void)mouseDown:(NSEvent *)e {
	NSPoint p = [self convertPoint:[e locationInWindow] fromView:nil];
	CGFloat x = 10;
	NSArray *parts = [self parts];
	for (NSUInteger i = 0; i < [parts count]; i++) {
		NSString *n = nameOf(parts[i]);
		CGFloat w = MIN([n sizeWithAttributes:textAttrs(11, NO, [NSColor blackColor], NSLeftTextAlignment)].width + 2, 160);
		if (p.x >= x && p.x < x + 17 + w + 4) { [self.browser goTo:parts[i]]; return; }
		x += 17 + w + 4 + 12;
	}
}
@end

// ------------------------------------------------------------------------------------------------ Icons und Liste
#define ICON_W 112
#define ICON_H 112
#define LIST_ROW 20
#define LIST_HEAD 30

@implementation FKItemsView
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }
- (instancetype)initWithFrame:(NSRect)f {
	if ((self = [super initWithFrame:f])) {
		_selection = [NSMutableIndexSet indexSet]; _editing = -1; _anchor = -1; _dropIndex = -1;
		[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(thumbReady:) name:FKThumbReady object:nil];
	}
	return self;
}
- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }
- (void)thumbReady:(NSNotification *)n {
	for (NSUInteger i = 0; i < [self.items count]; i++)
		if ([((FKItem *)self.items[i]).path isEqualToString:[n object]]) {
			[self setNeedsDisplayInRect:[self rectOfItem:(NSInteger)i]];
			return;
		}
}
// macOS: Klick in ein Hintergrundfenster geht gleich an die Ansicht, das Fenster kommt erst beim Loslassen nach vorn
// (und gar nicht, wenn gezogen wurde: preventWindowOrdering). Unter ClokeOS macht das CloakServer (pending_focus).
- (BOOL)acceptsFirstMouse:(NSEvent *)e { return YES; }
- (BOOL)shouldDelayWindowOrderingForEvent:(NSEvent *)e {
	return [self indexAtPoint:[self convertPoint:[e locationInWindow] fromView:nil]] >= 0;
}
- (void)scrollWheel:(NSEvent *)e {     // PureDarwins und Darlings AppKit bewegen je Raste des Mausrads nur drei Punkte
	NSScrollView *sv = [self enclosingScrollView];
	NSClipView *cv = [sv contentView];
	if (!cv) { [super scrollWheel:e]; return; }
	NSPoint o = [cv bounds].origin;
	o.y = MIN(MAX(0, NSHeight([self frame]) - NSHeight([cv bounds])), MAX(0, o.y - CLScrollPoints(e)));
	[cv scrollToPoint:o];
	[sv reflectScrolledClipView:cv];
}
- (NSInteger)columns { return MAX(1, (NSInteger)((NSWidth([[self enclosingScrollView] contentView].bounds) - 16) / ICON_W)); }
- (void)layoutForWidth:(CGFloat)w {
	CGFloat h;
	NSInteger n = [self.items count];
	if (self.mode == FKViewModeIcons) {
		NSInteger cols = MAX(1, (NSInteger)((w - 16) / ICON_W));
		h = 12 + ((n + cols - 1) / cols) * ICON_H + 12;
	} else h = LIST_HEAD + n * LIST_ROW + 8;
	NSSize vis = [[self enclosingScrollView] contentSize];
	[self setFrameSize:NSMakeSize(w, MAX(h, vis.height))];
	[self setNeedsDisplay:YES];
}
- (NSRect)rectOfItem:(NSInteger)i {
	if (self.mode == FKViewModeIcons) {
		NSInteger cols = [self columns];
		CGFloat w = NSWidth([self bounds]);
		CGFloat left = MAX(8, (w - cols * ICON_W) / 2);
		return NSMakeRect(left + (i % cols) * ICON_W, 10 + (i / cols) * ICON_H, ICON_W, ICON_H);
	}
	return NSMakeRect(0, LIST_HEAD + i * LIST_ROW, NSWidth([self bounds]), LIST_ROW);
}
- (NSInteger)indexAtPoint:(NSPoint)p {
	for (NSInteger i = 0; i < (NSInteger)[self.items count]; i++) {
		NSRect r = [self rectOfItem:i];
		if (self.mode == FKViewModeIcons) r = NSInsetRect(r, 8, 2);
		if (NSPointInRect(p, r)) return i;
	}
	return -1;
}
- (CGFloat)col:(int)c {   // Listenspalten: Name, Änderungsdatum, Größe (rechtsbündig bis col:3), Art
	CGFloat w = NSWidth([self bounds]);
	CGFloat x[] = { 14, MAX(240, w * 0.48), MAX(400, w * 0.69), MAX(500, w * 0.82) };
	return x[c];
}
- (void)drawRect:(NSRect)dirtyIn {
	// Nach dem Scrollen gab Darling ein verschobenes Rechteck mit; Einträge darin fehlten dann. Immer die ganze sichtbare Fläche.
	NSRect dirty = NSUnionRect(dirtyIn, [self visibleRect]);
	[fkContent() setFill];
	NSRectFill(dirty);
	CGFloat W = NSWidth([self bounds]);
	if (self.mode == FKViewModeList) {
		// Zebrastreifen bis zum unteren Rand, abgerundet und eingerückt wie im Finder
		NSRect vis = [self visibleRect];
		NSInteger rows = MAX((NSInteger)[self.items count], (NSInteger)((NSMaxY(vis) - LIST_HEAD) / LIST_ROW) + 1);
		for (NSInteger i = 1; i < rows; i += 2) {
			NSRect r = NSMakeRect(10, LIST_HEAD + i * LIST_ROW, W - 20, LIST_ROW);
			if (!NSIntersectsRect(r, dirty)) continue;
			[fkAltRow() setFill];
			[[NSBezierPath bezierPathWithRoundedRect:r xRadius:6 yRadius:6] fill];
		}
		// Kopf mit Spaltentrennern und Sortierpfeil
		NSString *heads[] = { L("column.name"), L("column.date"), L("column.size"), L("column.kind") };
		fc_sort sorts[] = { FC_SORT_NAME, FC_SORT_DATE, FC_SORT_SIZE, FC_SORT_KIND };
		for (int c = 0; c < 4; c++) {
			CGFloat x0 = c ? [self col:c] : [self col:0] + 22, x1 = c < 3 ? [self col:c + 1] - 10 : W - 14;
			BOOL sorted = self.browser.sortBy == sorts[c];
			if (c == 2) drawText(heads[c], NSMakeRect(x0, 8, x1 - x0 - (sorted ? 16 : 0), 16), 12, sorted, sorted ? fkText() : fkSecondary(), NSRightTextAlignment);
			else drawText(heads[c], NSMakeRect(x0, 8, x1 - x0 - 16, 16), 12, sorted, sorted ? fkText() : fkSecondary(), NSLeftTextAlignment);
			if (sorted) {
				NSBezierPath *p = [NSBezierPath bezierPath];
				CGFloat ax = x1 - 8, ay = 16;
				CGFloat d = self.browser.sortDesc ? 1 : -1;
				[p moveToPoint:NSMakePoint(ax - 4, ay - 2 * d)]; [p lineToPoint:NSMakePoint(ax, ay + 2 * d)]; [p lineToPoint:NSMakePoint(ax + 4, ay - 2 * d)];
				[p setLineWidth:1.4]; [fkSecondary() setStroke]; [p stroke];
			}
			if (c) { [fkLine() setFill]; NSRectFillUsingOperation(NSMakeRect([self col:c] - 6, 7, 1, 16), NSCompositeSourceOver); }
		}
		[fkLine() setFill];
		NSRectFillUsingOperation(NSMakeRect(0, LIST_HEAD - 1, W, 1), NSCompositeSourceOver);
	}
	for (NSInteger i = 0; i < (NSInteger)[self.items count]; i++) {
		NSRect r = [self rectOfItem:i];
		if (!NSIntersectsRect(r, dirty)) continue;
		FKItem *it = self.items[i];
		BOOL drop = i == self.dropIndex;
		BOOL sel = [self.selection containsIndex:i] || drop;
		CGFloat alpha = it.dimmed || it.hidden ? 0.45 : 1;
		BOOL key = drop || [[self window] isKeyWindow];
		NSColor *selFill = key ? accent() : fkPillSel();
		if (self.mode == FKViewModeIcons) {
			NSRect ir = NSMakeRect(NSMidX(r) - 32, r.origin.y + 6, 64, 64);
			if (sel) {
				[fkIconSel() setFill];
				[[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(ir, -5, -5) xRadius:8 yRadius:8] fill];
			}
			if (!drawPreview(it, ir, alpha, NO)) {
				CLDrawIcon(iconFor(it.path, it.kind), ir, alpha);
			}
			if (i == self.editing) continue;
			NSDictionary *at = textAttrs(13, NO, sel && key ? [NSColor whiteColor] : (it.dimmed ? fkTertiary() : fkText()), NSCenterTextAlignment);
			NSArray *lines = nameLines(it.name, ICON_W - 14, at);
			CGFloat ty = r.origin.y + 79, tw = 0;
			if (sel) {
				for (NSString *l in lines) tw = MAX(tw, ceil([l sizeWithAttributes:at].width) + 12);
				tw = MIN(tw, ICON_W - 2);
				[selFill setFill];
				[[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(floor(NSMidX(r) - tw / 2), ty - 1, tw, [lines count] > 1 ? 34 : 19) xRadius:5 yRadius:5] fill];
			}
			for (NSString *l in lines) {
				[l drawInRect:NSMakeRect(r.origin.x + 2, ty, ICON_W - 4, 18) withAttributes:at];
				ty += 15;
			}
		} else {
			NSRect rr = NSMakeRect(10, r.origin.y, W - 20, LIST_ROW);
			if (sel) { [selFill setFill]; [[NSBezierPath bezierPathWithRoundedRect:rr xRadius:6 yRadius:6] fill]; }
			NSColor *tc = sel && key ? [NSColor whiteColor] : (it.dimmed ? fkTertiary() : fkText());
			NSColor *sc = sel && key ? rgb(255, 255, 255, 0.85) : (it.dimmed ? fkTertiary() : fkSecondary());
			NSRect ib = NSMakeRect([self col:0] + 2, r.origin.y + 2, 16, 16);
			if (!drawPreview(it, ib, alpha, YES)) {
				CLDrawIcon(iconFor(it.path, it.kind), NSInsetRect(ib, -1, -1), alpha);
			}
			if (i != self.editing)
				drawText(it.name, NSMakeRect([self col:0] + 24, r.origin.y + 1, [self col:1] - [self col:0] - 34, 18), 13, NO, tc, NSLeftTextAlignment);
			drawText(dateString(it.mtime), NSMakeRect([self col:1], r.origin.y + 1, [self col:2] - [self col:1] - 10, 18), 13, NO, sc, NSLeftTextAlignment);
			drawText(it.isDir && it.kind == FC_FOLDER ? @"--" : sizeString(it.size), NSMakeRect([self col:2], r.origin.y + 1, [self col:3] - [self col:2] - 16, 18), 13, NO, sc, NSRightTextAlignment);
			drawText(FKLocalized([NSString stringWithUTF8String:fc_kind_key(it.kind)]), NSMakeRect([self col:3], r.origin.y + 1, W - [self col:3] - 20, 18), 13, NO, sc, NSLeftTextAlignment);
		}
	}
	if (!NSIsEmptyRect(self.band)) {   // Gummiband wie im Finder: helle Fläche mit Rand in Akzentfarbe
		NSRect b = NSInsetRect(self.band, 0.5, 0.5);
		[rgb(124, 92, 255, 0.15) setFill];
		NSRectFillUsingOperation(b, NSCompositeSourceOver);
		[rgb(124, 92, 255, 0.7) setStroke];
		[NSBezierPath strokeRect:b];
	}
	if (self.dropOnView) {   // Ablage in den angezeigten Ordner: Rahmen wie im Finder
		NSBezierPath *b = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect([self visibleRect], 3, 3) xRadius:8 yRadius:8];
		[b setLineWidth:3];
		[accent() setStroke];
		[b stroke];
	}
	if (![self.items count] && self.mode == FKViewModeIcons) {
		NSRect vis = [self visibleRect];
		drawText(L("status.empty"), NSMakeRect(0, NSMidY(vis) - 10, NSWidth(vis), 20), 13, NO, fkTertiary(), NSCenterTextAlignment);
	}
}
- (void)scrollToItem:(NSInteger)i { if (i >= 0) [self scrollRectToVisible:NSInsetRect([self rectOfItem:i], 0, -6)]; }
- (void)setSelectionTo:(NSIndexSet *)s {
	[self.selection removeAllIndexes];
	[self.selection addIndexes:s];
	[self setNeedsDisplay:YES];
	[self.browser selectionChanged];
}
- (void)fkMoveForQuickLook:(NSEvent *)e { [self keyDown:e]; }
- (void)mouseDown:(NSEvent *)e {
	[self fkCommitEditing];
	[[self window] makeFirstResponder:self];
	NSPoint p = [self convertPoint:[e locationInWindow] fromView:nil];
	if (self.mode == FKViewModeList && p.y < LIST_HEAD) {
		fc_sort s = p.x < [self col:1] ? FC_SORT_NAME : p.x < [self col:2] ? FC_SORT_DATE : p.x < [self col:3] ? FC_SORT_SIZE : FC_SORT_KIND;
		[self.browser sortByColumn:s];
		return;
	}
	NSInteger i = [self indexAtPoint:p];
	NSUInteger mods = [e modifierFlags];
	if (i < 0) { [self fkTrackBand:e]; return; }
	if ([e clickCount] >= 2 && !(mods & (NSShiftKeyMask | NSCommandKeyMask))) { [self.browser itemsDoubleClicked:i]; return; }
	NSMutableIndexSet *s = [self.selection mutableCopy];
	BOOL multi = self.browser.purpose == FKPurposeWindow || self.browser.allowsMultipleSelection;
	if ((mods & NSCommandKeyMask) && multi) {
		if ([s containsIndex:i]) [s removeIndex:i]; else [s addIndex:i];
		self.anchor = i;
	} else if ((mods & NSShiftKeyMask) && multi && self.anchor >= 0) {
		[s removeAllIndexes];
		[s addIndexesInRange:NSMakeRange(MIN(self.anchor, i), labs(self.anchor - i) + 1)];
	} else if ([s containsIndex:i] && [s count] > 1) {
		// Klick in eine Mehrfachauswahl: erst beim Loslassen ohne Ziehen nur diesen auswählen (Finder)
		[self setSelectionTo:s];
		if (![self fkTrackDrag:e grabbed:i]) { [s removeAllIndexes]; [s addIndex:i]; self.anchor = i; [self setSelectionTo:s]; }
		return;
	} else {
		BOOL rename = NO;
		if ([s containsIndex:i] && [s count] == 1 && [e clickCount] == 1 && self.browser.purpose == FKPurposeWindow &&
		    [NSDate timeIntervalSinceReferenceDate] - self.typeTime > 0.6) {
			// zweiter einfacher Klick auf den Namen eines schon ausgewählten Eintrags: umbenennen (wie im Finder)
			NSRect r = [self rectOfItem:i];
			rename = self.mode == FKViewModeIcons ? p.y > r.origin.y + 76 : (p.x > [self col:0] + 22 && p.x < [self col:1]);
		}
		[s removeAllIndexes];
		[s addIndex:i];
		self.anchor = i;
		[self setSelectionTo:s];
		if (![self fkTrackDrag:e grabbed:i] && rename) [self performSelector:@selector(beginEditingDelayed:) withObject:@(i) afterDelay:0.5];
		return;
	}
	[self setSelectionTo:s];
}
// Fläche eines Eintrags für das Gummiband: in der Symbolansicht Symbol und Name, in der Liste die Zeile
- (NSRect)fkBandRectOfItem:(NSInteger)i {
	NSRect r = [self rectOfItem:i];
	return self.mode == FKViewModeIcons ? NSInsetRect(r, 14, 4) : NSMakeRect(10, r.origin.y, NSWidth([self bounds]) - 20, LIST_ROW);
}
// Klick auf leere Fläche: Gummiband-Auswahl (⌘/⇧: zur bisherigen Auswahl umschalten wie im Finder), am Rand scrollt die Ansicht mit
- (void)fkTrackBand:(NSEvent *)down {
	NSUInteger mods = [down modifierFlags];
	BOOL multi = self.browser.purpose == FKPurposeWindow || self.browser.allowsMultipleSelection;
	NSIndexSet *before = (mods & (NSCommandKeyMask | NSShiftKeyMask)) && multi ? [self.selection copy] : [NSIndexSet indexSet];
	if (![before count]) [self setSelectionTo:[NSIndexSet indexSet]];
	if (!multi) return;
	NSPoint start = [self convertPoint:[down locationInWindow] fromView:nil];
	NSPoint lastWin = [down locationInWindow];   // Fensterpunkt: bleibt beim Rand-Scrollen gültig, die Ansicht verschiebt sich darunter
	for (;;) {
		NSEvent *ev = [[self window] nextEventMatchingMask:NSLeftMouseDraggedMask | NSLeftMouseUpMask
		                                             untilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]
		                                                inMode:NSEventTrackingRunLoopMode dequeue:YES];
		if (ev && [ev type] == NSLeftMouseUp) break;
		if (ev) lastWin = [ev locationInWindow];   // ohne Ereignis (Zeiger steht still): letzte Stelle
		BOOL scrolled = [self fkAutoscrollTo:[self convertPoint:lastWin fromView:nil]];
		NSPoint p = [self convertPoint:lastWin fromView:nil];
		NSRect band = NSMakeRect(MIN(start.x, p.x), MIN(start.y, p.y), fabs(p.x - start.x), fabs(p.y - start.y));
		band = NSIntersectionRect(band, [self bounds]);
		if (NSIsEmptyRect(band) && NSIsEmptyRect(self.band)) continue;
		[self setNeedsDisplayInRect:NSInsetRect(NSUnionRect(band, self.band), -2, -2)];
		self.band = band;
		NSMutableIndexSet *s = [before mutableCopy];
		for (NSInteger i = 0; i < (NSInteger)[self.items count]; i++)
			if (NSIntersectsRect([self fkBandRectOfItem:i], band)) {
				if ([before containsIndex:i]) [s removeIndex:i]; else [s addIndex:i];
			}
		if (![s isEqualToIndexSet:self.selection]) [self setSelectionTo:s];
		// In der Verfolgungsschleife zeichnete Darling nach dem Scrollen nicht alles nach (Zeilen mit alter Auswahl): sofort zeichnen
		if (scrolled) [self displayRect:[self visibleRect]];
	}
	self.band = NSZeroRect;
	[self displayRect:[self visibleRect]];
	if ([self.selection count]) self.anchor = [self.selection firstIndex];
}
// Zeiger am oder hinter dem Rand der sichtbaren Fläche: in diese Richtung scrollen (schneller, je weiter draußen)
- (BOOL)fkAutoscrollTo:(NSPoint)p {
	NSRect vis = [self visibleRect];
	CGFloat top = NSMinY(vis) + (self.mode == FKViewModeList ? LIST_HEAD : 0), dy = 0;
	if (p.y < top + 8) dy = -MIN(40, 4 + (top + 8 - p.y) / 2);
	else if (p.y > NSMaxY(vis) - 8) dy = MIN(40, 4 + (p.y - NSMaxY(vis) + 8) / 2);
	if (!dy) return NO;
	NSRect target = NSOffsetRect(vis, 0, dy);
	if (NSMinY(target) < 0 || NSMaxY(target) > NSHeight([self bounds])) {
		target.origin.y = MAX(0, MIN(NSHeight([self bounds]) - NSHeight(vis), target.origin.y));
		if (target.origin.y == vis.origin.y) return NO;
	}
	[self scrollRectToVisible:target];
	[self setNeedsDisplay:YES];   // Darling verschiebt beim Scrollen Pixel und zeichnete Teile nicht neu
	return YES;
}
// Taste gedrückt auf einem ausgewählten Eintrag: ab 4 Punkten Weg wird gezogen. YES = es wurde gezogen.
- (BOOL)fkTrackDrag:(NSEvent *)down grabbed:(NSInteger)i {
	if (self.browser.purpose != FKPurposeWindow) return NO;
	NSPoint start = [down locationInWindow];
	for (;;) {
		NSEvent *ev = [[self window] nextEventMatchingMask:NSLeftMouseDraggedMask | NSLeftMouseUpMask untilDate:[NSDate distantFuture]
		                                             inMode:NSEventTrackingRunLoopMode dequeue:YES];
		if (!ev || [ev type] == NSLeftMouseUp) return NO;
		NSPoint q = [ev locationInWindow];
		if (fabs(q.x - start.x) + fabs(q.y - start.y) >= 4) {
			[NSApp preventWindowOrdering];   // Hintergrundfenster bleibt hinten (macOS), auch nach dem Loslassen
			fkRunDrag(self, ev, start, i);
			return YES;
		}
	}
}
- (void)beginEditingDelayed:(NSNumber *)n {
	if ([self.selection count] == 1 && [self.selection firstIndex] == [n unsignedIntegerValue]) [self beginEditing:[n integerValue]];
}
- (NSMenu *)menuForEvent:(NSEvent *)e {
	NSPoint p = [self convertPoint:[e locationInWindow] fromView:nil];
	NSInteger i = [self indexAtPoint:p];
	if (i >= 0 && ![self.selection containsIndex:i]) [self setSelectionTo:[NSIndexSet indexSetWithIndex:i]];
	if (i < 0) [self setSelectionTo:[NSIndexSet indexSet]];
	return [self.browser contextMenuForItem:i];
}
- (void)moveSelectionBy:(NSInteger)d extend:(BOOL)extend {
	NSInteger n = [self.items count];
	if (!n) return;
	NSInteger cur = [self.selection count] ? ([self.selection lastIndex] == (NSUInteger)self.anchor ? [self.selection firstIndex] : [self.selection lastIndex]) : -1;
	if (!extend) cur = [self.selection count] ? (d > 0 ? (NSInteger)[self.selection lastIndex] : (NSInteger)[self.selection firstIndex]) : -1;
	NSInteger next = cur < 0 ? 0 : MAX(0, MIN(n - 1, cur + d));
	if (extend && self.anchor >= 0) {
		NSMutableIndexSet *s = [NSMutableIndexSet indexSet];
		[s addIndexesInRange:NSMakeRange(MIN(self.anchor, next), labs(self.anchor - next) + 1)];
		[self setSelectionTo:s];
	} else {
		self.anchor = next;
		[self setSelectionTo:[NSIndexSet indexSetWithIndex:next]];
	}
	[self scrollToItem:next];
}
- (void)keyDown:(NSEvent *)e {
	NSString *c = [e charactersIgnoringModifiers];
	unichar k = [c length] ? [c characterAtIndex:0] : 0;
	NSUInteger mods = [e modifierFlags];
	BOOL cmd = (mods & NSCommandKeyMask) != 0, shift = (mods & NSShiftKeyMask) != 0;
	NSInteger cols = self.mode == FKViewModeIcons ? [self columns] : 1;
	if ([self.browser quickLookVisible] && [self.selection count] > 1 && (k == NSLeftArrowFunctionKey || k == NSRightArrowFunctionKey)) {
		[self.browser quickLookStep:k == NSRightArrowFunctionKey ? 1 : -1];
		return;
	}
	switch (k) {
	case NSUpArrowFunctionKey:
		if (cmd) { [self.browser goUp]; return; }
		[self moveSelectionBy:-cols extend:shift]; return;
	case NSDownArrowFunctionKey:
		if (cmd) { [self.browser openSelection]; return; }
		[self moveSelectionBy:cols extend:shift]; return;
	case NSLeftArrowFunctionKey: if (self.mode == FKViewModeIcons) [self moveSelectionBy:-1 extend:shift]; return;
	case NSRightArrowFunctionKey: if (self.mode == FKViewModeIcons) [self moveSelectionBy:1 extend:shift]; return;
	case NSHomeFunctionKey: [self moveSelectionBy:-(NSInteger)[self.items count] extend:NO]; return;
	case NSEndFunctionKey: [self moveSelectionBy:[self.items count] extend:NO]; return;
	case '\r': case 3:
		if (self.browser.purpose == FKPurposeWindow) [self.browser renameSelection]; else [self.browser openSelection];
		return;
	case 127: case NSDeleteFunctionKey:
		if (cmd && self.browser.purpose == FKPurposeWindow) [self.browser trashSelection];
		return;
	case 27: if ([self.browser quickLookVisible]) [self.browser toggleQuickLook]; else [self setSelectionTo:[NSIndexSet indexSet]]; return;
	case ' ': [self.browser toggleQuickLook]; return;
	}
	if (cmd || !k || k >= 0xF700) { [super keyDown:e]; return; }
	// Tippen springt zum ersten passenden Namen
	NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
	self.typeAhead = now - self.typeTime < 1.0 ? [self.typeAhead stringByAppendingString:c] : c;
	self.typeTime = now;
	for (NSInteger i = 0; i < (NSInteger)[self.items count]; i++) {
		if ([[self.items[i] name] rangeOfString:self.typeAhead options:NSCaseInsensitiveSearch | NSAnchoredSearch].location != NSNotFound) {
			self.anchor = i;
			[self setSelectionTo:[NSIndexSet indexSetWithIndex:i]];
			[self scrollToItem:i];
			return;
		}
	}
}
// Umbenennen in einem Textfeld über dem Namen
- (void)beginEditing:(NSInteger)i {
	if (i < 0 || i >= (NSInteger)[self.items count]) return;
	[self fkCommitEditing];
	FKItem *it = self.items[i];
	NSRect r = [self rectOfItem:i];
	NSRect fr = self.mode == FKViewModeIcons ? NSMakeRect(r.origin.x + 2, r.origin.y + 77, ICON_W - 4, 21)
	                                         : NSMakeRect([self col:0] + 22, r.origin.y, [self col:1] - [self col:0] - 26, LIST_ROW);
	NSTextField *f = [[NSTextField alloc] initWithFrame:fr];
	NSString *real = [it.path lastPathComponent];   // umbenannt wird der echte Dateiname, nicht der übersetzte
	[f setStringValue:real];
	[f setFont:[NSFont systemFontOfSize:13]];
	[f setAlignment:fkAlign(self.mode == FKViewModeIcons ? NSCenterTextAlignment : NSLeftTextAlignment)];
	[f setDelegate:self];
	[f setTarget:self];
	[f setAction:@selector(editorAction:)];
	self.editor = f;
	self.editing = i;
	[self addSubview:f];
	[[self window] makeFirstResponder:f];
	// Name ohne Endung auswählen, wie der Finder
	NSText *ed = [[self window] fieldEditor:YES forObject:f];
	NSString *ext = [real pathExtension];
	NSUInteger len = [real length] - ([ext length] && !it.isDir ? [ext length] + 1 : 0);
	if ([ed respondsToSelector:@selector(setSelectedRange:)]) [ed setSelectedRange:NSMakeRange(0, len)];
	[self setNeedsDisplay:YES];
}
- (void)editorAction:(id)sender { [self fkCommitEditing]; [[self window] makeFirstResponder:self]; }
- (void)controlTextDidEndEditing:(NSNotification *)n { [self fkCommitEditing]; }
- (BOOL)control:(NSControl *)c textView:(NSTextView *)tv doCommandBySelector:(SEL)sel {
	if (sel == @selector(cancelOperation:)) { [self fkCancelEditing]; return YES; }
	return NO;
}
- (void)fkCancelEditing {
	if (!self.editor) return;
	[self.editor removeFromSuperview];
	self.editor = nil;
	self.editing = -1;
	[[self window] makeFirstResponder:self];
	[self setNeedsDisplay:YES];
}
- (void)fkCommitEditing {
	if (!self.editor || self.editing < 0) return;
	NSTextField *f = self.editor;
	NSInteger i = self.editing;
	self.editor = nil;
	self.editing = -1;
	NSString *name = [f stringValue];
	[f removeFromSuperview];
	FKItem *it = i < (NSInteger)[self.items count] ? self.items[i] : nil;
	if (it && [name length] && ![name isEqualToString:[it.path lastPathComponent]]) {
		char out[PATH_MAX];
		int r = fc_rename([it.path UTF8String], [name UTF8String], out, sizeof out);
		if (r) NSBeep();
		[self.browser reload];
		if (!r) [self.browser selectPath:[NSString stringWithUTF8String:out]];
	}
	[self setNeedsDisplay:YES];
}
@end


// ------------------------------------------------------------------------------------------------ Quick Look
// Leertaste: Vorschau des ausgewählten Objekts (Bild, PDF, Text/Code, sonst großes Icon mit Infos). Pfeiltasten
// blättern weiter (gehen an die Ansicht), Leertaste oder Esc schließen. Ohne eigene Fensterleiste.
@interface FKQuickLookView : NSView
@property (weak) FKItemsView *items;
@property (strong) FKItem *item;
@property (strong) NSImage *image;
@property (strong) NSScrollView *textScroll;
@end

@implementation FKQuickLookView
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }
- (void)showItem:(FKItem *)it {
	self.item = it;
	self.image = hasImagePreview(it) ? loadPreviewImage(it.path) : nil;
	[self.textScroll removeFromSuperview];
	self.textScroll = nil;
	NSString *txt = !self.image && hasTextPreview(it) ? textSnippet(it, 256 * 1024) : nil;
	if (txt) {
		NSRect b = NSMakeRect(0, 44, NSWidth([self bounds]), NSHeight([self bounds]) - 44);
		NSScrollView *sv = [[FKScrollView alloc] initWithFrame:b];
		[sv setHasVerticalScroller:YES];
		[sv setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
		NSTextView *tv = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, NSWidth(b), NSHeight(b))];
		[tv setEditable:NO];
		[tv setSelectable:YES];
		[tv setTextContainerInset:NSMakeSize(14, 12)];
		NSFont *f = it.kind == FC_CODE ? [NSFont userFixedPitchFontOfSize:12] : [NSFont systemFontOfSize:13];
		[tv setFont:f ? f : [NSFont systemFontOfSize:13]];
		[tv setString:txt];
		[sv setDocumentView:tv];
		[self addSubview:sv];
		self.textScroll = sv;
	}
	[[self window] setTitle:it.name];
	[self setNeedsDisplay:YES];
}
- (void)drawRect:(NSRect)dirty {
	NSRect b = [self bounds];
	[rgb(250, 250, 252, 1) setFill];
	NSRectFill(b);
	[rgb(0, 0, 0, 0.08) setFill];
	NSRectFillUsingOperation(NSMakeRect(0, 43, NSWidth(b), 1), NSCompositeSourceOver);
	if (!self.item) return;
	drawText(self.item.name, NSMakeRect(90, 13, NSWidth(b) - 180, 18), 13, YES, rgb(29, 29, 31, 1), NSCenterTextAlignment);
	if (self.textScroll) return;
	NSRect body = NSMakeRect(0, 44, NSWidth(b), NSHeight(b) - 44);
	if (self.image) {
		NSRect r = fitRect([self.image size], NSInsetRect(body, 20, 20));
		if (NSWidth(r) > [self.image size].width && NSHeight(r) > [self.image size].height)
			r = fitRect([self.image size], NSMakeRect(NSMidX(body) - [self.image size].width / 2, NSMidY(body) - [self.image size].height / 2,
			                                          [self.image size].width, [self.image size].height));
		[self.image drawInRect:r fromRect:NSZeroRect operation:NSCompositeSourceOver fraction:1 respectFlipped:YES hints:nil];
		return;
	}
	// Infos: großes Icon, Name, Art, Größe, Änderungsdatum
	NSImage *ic = iconFor(self.item.path, self.item.kind);
	CGFloat cy = NSMidY(body) - 70;
	CLDrawIcon(ic, NSMakeRect(NSMidX(body) - 64, cy - 40, 128, 128), 1);
	drawText(self.item.name, NSMakeRect(20, cy + 100, NSWidth(b) - 40, 24), 18, YES, rgb(29, 29, 31, 1), NSCenterTextAlignment);
	NSString *kind = FKLocalized([NSString stringWithUTF8String:fc_kind_key(self.item.kind)]);
	NSString *info = self.item.isDir && self.item.kind == FC_FOLDER ? kind : [NSString stringWithFormat:@"%@ – %@", kind, sizeString(self.item.size)];
	drawText(info, NSMakeRect(20, cy + 130, NSWidth(b) - 40, 18), 13, NO, rgb(60, 60, 67, 0.75), NSCenterTextAlignment);
	drawText(dateString(self.item.mtime), NSMakeRect(20, cy + 150, NSWidth(b) - 40, 18), 12, NO, rgb(60, 60, 67, 0.55), NSCenterTextAlignment);
}
- (void)keyDown:(NSEvent *)e {
	NSString *c = [e charactersIgnoringModifiers];
	unichar k = [c length] ? [c characterAtIndex:0] : 0;
	if (k == ' ' || k == 27) { [self.items.browser toggleQuickLook]; return; }
	if (k == NSUpArrowFunctionKey || k == NSDownArrowFunctionKey || k == NSLeftArrowFunctionKey || k == NSRightArrowFunctionKey) {
		[self.items fkMoveForQuickLook:e];
		return;
	}
	[super keyDown:e];
}
@end

// ------------------------------------------------------------------------------------------------ Browser
@implementation FKBrowserView
// Fundus-Fenster nehmen Dateien aus anderen Programmen an (XDND, macapps/appkit/xdnd.m); Panels nicht
- (void)viewDidMoveToWindow {
	[super viewDidMoveToWindow];
	if ([self window] && _purpose == FKPurposeWindow && [[self window] respondsToSelector:@selector(clk_setXdndHandler:)])
		[[self window] performSelector:@selector(clk_setXdndHandler:) withObject:self];
	if ([self window] && _purpose == FKPurposeWindow && fkCompositorDrags()) [self registerForDraggedTypes:@[ NSFilenamesPboardType ]];
}

- (BOOL)isFlipped { return YES; }

- (instancetype)initWithFrame:(NSRect)frame purpose:(FKPurpose)purpose {
	if (!(self = [super initWithFrame:frame])) return nil;
	_purpose = purpose;
	_canChooseFiles = YES;
	_history = [NSMutableArray array];
	_historyPos = -1;
	_sortBy = FC_SORT_NAME;
	[self setAutoresizesSubviews:NO];

	TR("b0");
	_header = [[FKHeaderView alloc] initWithFrame:NSZeroRect];
	[self addSubview:_header];
	_backButton = [self button:FKGlyphBack action:@selector(goBack)];
	_forwardButton = [self button:FKGlyphForward action:@selector(goForward)];
	_iconsButton = [self button:FKGlyphIcons action:@selector(showIcons)];
	_listButton = [self button:FKGlyphList action:@selector(showList)];
	_folderButton = [self button:FKGlyphNewFolder action:@selector(newFolder)];
	_searchButton = [self button:FKGlyphSearch action:@selector(openSearch)];
	_titleLabel = [[NSTextField alloc] initWithFrame:NSZeroRect];
	[_titleLabel setEditable:NO]; [_titleLabel setSelectable:NO]; [_titleLabel setBordered:NO]; [_titleLabel setDrawsBackground:NO];
	[_titleLabel setFont:[NSFont boldSystemFontOfSize:15]];
	[_titleLabel setTextColor:fkText()];
	[_header addSubview:_titleLabel];
	_search = [[NSTextField alloc] initWithFrame:NSZeroRect];
	[[_search cell] setPlaceholderString:L("search.placeholder")];
	[_search setFont:[NSFont systemFontOfSize:13]];
	[_search setBordered:NO];
	[_search setDrawsBackground:NO];
	[_search setFocusRingType:NSFocusRingTypeNone];
	[_search setTextColor:fkText()];
	[_search setDelegate:self];
	[_search setHidden:YES];
	[_header addSubview:_search];

	TR("b1 header");
	_sidebar = [[FKSidebarView alloc] initWithFrame:NSZeroRect];
	_sidebar.browser = self;
	[self addSubview:_sidebar];
	_scroll = [[FKScrollView alloc] initWithFrame:NSZeroRect];
	[_scroll setHasVerticalScroller:YES];
	[_scroll setBorderType:NSNoBorder];
	[_scroll setDrawsBackground:YES];
	[_scroll setBackgroundColor:fkContent()];
	_itemsView = [[FKItemsView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
	_itemsView.browser = self;
	[_scroll setDocumentView:_itemsView];
	[self addSubview:_scroll];
	_pathBar = [[FKPathBar alloc] initWithFrame:NSZeroRect];
	_pathBar.browser = self;
	[self addSubview:_pathBar];
	_statusBar = [[FKPathBar alloc] initWithFrame:NSZeroRect];
	_statusBar.browser = self;
	_statusBar.statusOnly = YES;
	[self addSubview:_statusBar];
	TR("b2 views");
	[_sidebar rebuild];
	TR("b3 sidebar");
	[self layoutViews];
	TR("b4 layout");
	return self;
}

- (instancetype)initWithFrame:(NSRect)frame { return [self initWithFrame:frame purpose:FKPurposeWindow]; }

- (FKToolButton *)button:(FKGlyph)g action:(SEL)a {
	FKToolButton *b = [[FKToolButton alloc] initWithFrame:NSZeroRect];
	b.glyph = g; b.enabled = YES; b.target = self; b.action = a;
	[_header addSubview:b];
	return b;
}

- (void)setFrameSize:(NSSize)s { [super setFrameSize:s]; [self layoutViews]; }
- (void)resizeSubviewsWithOldSize:(NSSize)old { [self layoutViews]; }

- (void)layoutViews {
	NSRect b = [self bounds];
	CGFloat W = NSWidth(b), H = NSHeight(b), side = W > 600 ? 165 : 150, head = 52;
	CGFloat pathH = _showsPathBar ? 24 : 0, statH = _showsStatusBar ? 22 : 0, foot = pathH + statH;
	CGFloat hw = W - side;
	[_header setFrame:NSMakeRect(side, 0, hw, head)];
	// links: Zurück/Vor in einer Kapsel, daneben der Ordnername
	[_backButton setFrame:NSMakeRect(14, 9, 36, 34)];
	[_forwardButton setFrame:NSMakeRect(50, 9, 36, 34)];
	// rechts: Suche (rund), Neuer Ordner, Darstellung (Kapsel mit Auswahl)
	CGFloat x = hw - 14;
	NSMutableArray *pills = [NSMutableArray arrayWithObject:[NSValue valueWithRect:NSMakeRect(14, 9, 72, 34)]];
	if (_searchOpen) {
		NSRect sr = NSMakeRect(x - 200, 9, 200, 34);
		[pills addObject:[NSValue valueWithRect:sr]];
		[_searchButton setFrame:NSMakeRect(NSMinX(sr) + 2, 9, 32, 34)];
		[_search setFrame:NSMakeRect(NSMinX(sr) + 32, 17, 160, 20)];
		x = NSMinX(sr) - 10;
	} else {
		[_searchButton setFrame:NSMakeRect(x - 34, 9, 34, 34)];
		[pills addObject:[NSValue valueWithRect:NSMakeRect(x - 34, 9, 34, 34)]];
		x -= 44;
	}
	[_search setHidden:!_searchOpen];
	if (_purpose != FKPurposeOpen) {
		[_folderButton setFrame:NSMakeRect(x - 40, 9, 40, 34)];
		[pills addObject:[NSValue valueWithRect:NSMakeRect(x - 40, 9, 40, 34)]];
		x -= 50;
	}
	[_folderButton setHidden:_purpose == FKPurposeOpen];
	[_listButton setFrame:NSMakeRect(x - 40, 9, 40, 34)];
	[_iconsButton setFrame:NSMakeRect(x - 80, 9, 40, 34)];
	[pills addObject:[NSValue valueWithRect:NSMakeRect(x - 80, 9, 80, 34)]];
	_header.pills = pills;
	[_titleLabel setFrame:NSMakeRect(98, 15, MAX(40, x - 80 - 98 - 10), 22)];
	[_sidebar setFrame:NSMakeRect(0, 0, side, H - foot)];
	[_scroll setFrame:NSMakeRect(side, head, hw, H - head - foot)];
	[_pathBar setHidden:!_showsPathBar];
	[_statusBar setHidden:!_showsStatusBar];
	[_pathBar setFrame:NSMakeRect(0, H - foot, W, pathH)];
	[_statusBar setFrame:NSMakeRect(0, H - statH, W, statH)];
	[_itemsView layoutForWidth:[_scroll contentSize].width];
	[_header setNeedsDisplay:YES];
	[self setNeedsDisplay:YES];
}

- (void)setShowsPathBar:(BOOL)v { _showsPathBar = v; [self layoutViews]; }
- (void)setShowsStatusBar:(BOOL)v { _showsStatusBar = v; [self layoutViews]; }

- (void)openSearch {
	if (_searchOpen) { [[self window] makeFirstResponder:_search]; return; }
	_searchOpen = YES;
	[self layoutViews];
	[[self window] makeFirstResponder:_search];
}
- (void)closeSearch {
	if (!_searchOpen) return;
	_searchOpen = NO;
	[_search setStringValue:@""];
	[self layoutViews];
	[self reload];
	[[self window] makeFirstResponder:_itemsView];
}
- (void)controlTextDidEndEditing:(NSNotification *)n {
	if ([n object] == _search && ![[_search stringValue] length]) [self closeSearch];
}

- (void)drawRect:(NSRect)dirty {
	[fkContent() setFill];
	NSRectFill(dirty);
}

- (void)updateButtons {
	_backButton.enabled = [self canGoBack];
	_forwardButton.enabled = [self canGoForward];
	_iconsButton.selected = _viewMode == FKViewModeIcons;
	_listButton.selected = _viewMode == FKViewModeList;
	for (NSView *v in @[ _backButton, _forwardButton, _iconsButton, _listButton ]) [v setNeedsDisplay:YES];
}

- (NSString *)title { return nameOf(_directory ? _directory : @"/"); }

- (void)showDirectory:(NSString *)path {
	BOOL isDir = NO;
	if (!fkExists(path, &isDir) || !isDir) { NSBeep(); return; }
	self.directory = [path stringByStandardizingPath];
	[_search setStringValue:@""];
	[self reload];
	[self watchFolder];
	[_itemsView scrollPoint:NSZeroPoint];
	[_titleLabel setStringValue:[self title]];
	_sidebar.current = self.directory;
	[_sidebar setNeedsDisplay:YES];
	_pathBar.path = self.directory;
	[self updateButtons];
	if ([_delegate respondsToSelector:@selector(browserDidChangeDirectory:)]) [_delegate browserDidChangeDirectory:self];
}

- (void)watchFolder {
	__weak FKBrowserView *weak = self;
	[_folderWatch stop];
	_folderWatch = [[FKWatch alloc] initWithPath:_directory changed:^{ [weak directoryChanged]; }];
	if (_volumesWatch) return;
	_volumesWatch = [[FKWatch alloc] initWithPath:@"/Volumes" changed:^{
		FKBrowserView *b = weak;
		if (!b) return;
		[b->_sidebar rebuild];
		[b directoryChanged];       // liegt der Ordner auf einem ausgeworfenen Volume, gibt es ihn nicht mehr
	}];
	[[NSFileManager defaultManager] createDirectoryAtPath:ClokeDiscFolder() withIntermediateDirectories:YES attributes:nil error:NULL];
	_discsWatch = [[FKWatch alloc] initWithPath:ClokeDiscFolder() changed:^{ FKBrowserView *b = weak; if (b) [b->_sidebar rebuild]; }];
}
- (void)directoryChanged {
	BOOL dir = NO;
	if (_itemsView.editing >= 0) {   // erst den Namen zu Ende tippen lassen
		__weak FKBrowserView *weak = self;
		dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [weak directoryChanged]; });
		return;
	}
	if (fkExists(_directory, &dir) && dir) { [self reload]; return; }
	NSArray *parts = [_directory pathComponents];
	BOOL volume = [parts count] > 2 && [parts[1] isEqualToString:@"Volumes"] &&
		!fkExists([NSString pathWithComponents:[parts subarrayWithRange:NSMakeRange(0, 3)]], &dir);
	if (volume && [self.delegate respondsToSelector:@selector(browserVolumeDidVanish:)]) [self.delegate browserVolumeDidVanish:self];
	else [self goTo:[NSString stringWithUTF8String:fc_special_path(FC_HOME)]];
}

- (void)goTo:(NSString *)path {
	path = [path stringByStandardizingPath];
	if ([path isEqualToString:_directory]) return;
	if (_historyPos + 1 < (NSInteger)[_history count]) [_history removeObjectsInRange:NSMakeRange(_historyPos + 1, [_history count] - _historyPos - 1)];
	[_history addObject:path];
	_historyPos = [_history count] - 1;
	[self showDirectory:path];
}
- (BOOL)canGoBack { return _historyPos > 0; }
- (BOOL)canGoForward { return _historyPos + 1 < (NSInteger)[_history count]; }
- (void)goBack { if ([self canGoBack]) { NSString *from = _directory; _historyPos--; [self showDirectory:_history[_historyPos]]; [self selectPath:from]; } }
- (void)goForward { if ([self canGoForward]) { _historyPos++; [self showDirectory:_history[_historyPos]]; } }
- (void)goUp {
	if (!_directory || [_directory isEqualToString:@"/"]) return;
	NSString *from = _directory;
	[self goTo:[_directory stringByDeletingLastPathComponent]];
	[self selectPath:from];
}

- (void)setViewMode:(FKViewMode)m {
	_viewMode = m;
	_itemsView.mode = m;
	[_itemsView layoutForWidth:[_scroll contentSize].width];
	[self updateButtons];
}
- (void)showIcons { [self setViewMode:FKViewModeIcons]; }
- (void)showList { [self setViewMode:FKViewModeList]; }
- (void)setShowHidden:(BOOL)h { _showHidden = h; [self reload]; }
- (void)sortByColumn:(fc_sort)s {
	if (_sortBy == s) _sortDesc = !_sortDesc; else { _sortBy = s; _sortDesc = s == FC_SORT_DATE || s == FC_SORT_SIZE; }
	[self reload];
}

- (BOOL)allowed:(FKItem *)it {
	if (_purpose == FKPurposeWindow) return YES;
	if (it.isDir && it.kind == FC_FOLDER) return YES;            // Ordner bleiben navigierbar
	if (it.isDir && !_canChooseDirectories && it.kind != FC_PACKAGE && it.kind != FC_APP) return YES;
	if (!_canChooseFiles && !it.isDir) return NO;
	if (![_allowedExtensions count]) return YES;
	NSString *e = [[it.name pathExtension] lowercaseString];
	for (NSString *a in _allowedExtensions) if ([[a lowercaseString] isEqualToString:e]) return YES;
	return NO;
}

- (void)reload {
	if (!_directory) return;
	NSArray *before = [self selectedPaths];
	fc_list l;
	if (fc_read_dir([_directory UTF8String], _showHidden, &l)) { l.v = NULL; l.n = 0; }
	fc_filter(&l, [[_search stringValue] UTF8String]);
	fc_sort_list(&l, _sortBy, _sortDesc, 1);
	NSMutableArray *items = [NSMutableArray arrayWithCapacity:l.n];
	for (int i = 0; i < l.n; i++) {
		FKItem *it = [[FKItem alloc] init];
		it.path = [NSString stringWithUTF8String:l.v[i].path];
		it.name = it.path ? nameOf(it.path) : nil;
		if (!it.name || !it.path) continue;
		it.kind = l.v[i].kind; it.isDir = l.v[i].is_dir; it.hidden = l.v[i].is_hidden;
		it.size = l.v[i].size; it.mtime = l.v[i].mtime;
		it.dimmed = ![self allowed:it];
		[items addObject:it];
	}
	fc_list_free(&l);
	_itemsView.items = items;
	[_itemsView.selection removeAllIndexes];
	for (NSString *p in before) [self selectPath:p];
	[_itemsView layoutForWidth:[_scroll contentSize].width];
	[self updateStatus];
}

- (void)updateStatus {
	int64_t fr = 0;
	fc_free_space([_directory UTF8String], &fr, NULL);
	NSUInteger n = [_itemsView.items count], s = [_itemsView.selection count];
	NSString *items = n == 1 ? L("status.item") : [NSString stringWithFormat:L("status.items"), (unsigned long)n];
	if (s) items = [NSString stringWithFormat:L("status.selected"), (unsigned long)s, (unsigned long)n];
	_statusBar.status = [NSString stringWithFormat:L("status.available"), items, sizeString(fr)];
	[_statusBar setNeedsDisplay:YES];
}

- (void)controlTextDidChange:(NSNotification *)n { if ([n object] == _search) [self reload]; }

- (NSArray *)selectedPaths {
	NSMutableArray *a = [NSMutableArray array];
	NSUInteger i = [_itemsView.selection firstIndex];
	while (i != NSNotFound) {
		if (i < [_itemsView.items count]) [a addObject:[_itemsView.items[i] path]];
		i = [_itemsView.selection indexGreaterThanIndex:i];
	}
	return a;
}
- (void)selectPath:(NSString *)path {
	for (NSUInteger i = 0; i < [_itemsView.items count]; i++)
		if ([[_itemsView.items[i] path] isEqualToString:path]) {
			[_itemsView.selection addIndex:i];
			_itemsView.anchor = i;
			[_itemsView scrollToItem:i];
		}
	[_itemsView setNeedsDisplay:YES];
	[self selectionChanged];
}
static NSWindow *gQLWindow;
static FKQuickLookView *gQLView;

// Das Vorschaufenster zeichnet QuickLook.app (pd26/QuickLook), die Tastatur bleibt hier. gQuickRound: Meldungen eines früheren Fensters
// gelten nicht mehr. Fehlt das Programm (andere Systeme mit unseren Mac-Frameworks), gibt es die einfache Ansicht oben.
static cl_quick *gQuick;
static intptr_t gQuickRound;
static __weak FKBrowserView *gQuickBrowser;
static NSUInteger gQuickAt;

static void quickSaid(void *round, const char *line) {
	NSString *s = [NSString stringWithUTF8String:line];
	dispatch_async(dispatch_get_main_queue(), ^{ if (gQuick && (intptr_t)round == gQuickRound) [gQuickBrowser quickLookSaid:s]; });
}
- (BOOL)quickLookVisible { return (gQuick && gQuickBrowser == self) || (gQLWindow && [gQLWindow isVisible]); }
- (void)endQuickLook {
	if (gQuick) cl_quick_close(gQuick);
	gQuick = NULL;
	gQuickBrowser = nil;
}
- (void)sendQuickLook {
	NSArray *sel = [_itemsView.items objectsAtIndexes:_itemsView.selection];
	NSRect f = [[self window] frame];
	if (!gQuick || ![sel count]) return;
	gQuickAt = MIN(gQuickAt, [sel count] - 1);
	cl_quick_show(gQuick, [[sel[gQuickAt] path] fileSystemRepresentation], NSMinX(f), NSMinY(f), NSWidth(f), NSHeight(f), (int)gQuickAt + 1, (int)[sel count]);
}
- (void)quickLookStep:(NSInteger)by {      // unter mehreren Gewählten blättern, wie am Mac im Kreis
	NSInteger n = (NSInteger)[_itemsView.selection count];
	if (!gQuick || n < 2) return;
	gQuickAt = (NSUInteger)((((NSInteger)gQuickAt + by) % n + n) % n);
	[self sendQuickLook];
}
- (void)quickLookSaid:(NSString *)line {
	NSArray *sel = [_itemsView.items objectsAtIndexes:_itemsView.selection];
	if ([line hasPrefix:@"step "]) { [self quickLookStep:[[line substringFromIndex:5] integerValue]]; return; }
	if ([line isEqualToString:@"open"] && gQuickAt < [sel count]) {
		FKItem *it = sel[gQuickAt];
		[self endQuickLook];
		if ([sel count] == 1) [self openSelection]; else [self openPath:it];
		return;
	}
	if ([line isEqualToString:@"closed"]) [self endQuickLook];
}

- (void)toggleQuickLook {
	if (gQuick && gQuickBrowser == self) { [self endQuickLook]; return; }
	if (![self quickLookVisible] && [_itemsView.selection count] && cl_quick_there()) {
		[self endQuickLook];
		gQuickAt = 0;
		gQuick = cl_quick_open(quickSaid, (void *)++gQuickRound);
		if (gQuick) {
			gQuickBrowser = self;
			[self sendQuickLook];
			return;
		}
	}
	if ([self quickLookVisible]) {
		[gQLWindow orderOut:nil];
		[[self window] makeKeyAndOrderFront:nil];
		[[self window] makeFirstResponder:_itemsView];
		return;
	}
	NSArray *sel = [_itemsView.items objectsAtIndexes:_itemsView.selection];
	if (![sel count]) { NSBeep(); return; }
	if (!gQLWindow) {
		NSRect wr = [[self window] frame];
		gQLWindow = [[NSWindow alloc] initWithContentRect:NSMakeRect(NSMidX(wr) - 330, NSMidY(wr) - 230, 660, 500)
		                                        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable
		                                          backing:NSBackingStoreBuffered defer:NO];
		FKHideTitlebar(gQLWindow);
		[gQLWindow setReleasedWhenClosed:NO];
		gQLView = [[FKQuickLookView alloc] initWithFrame:[[gQLWindow contentView] bounds]];
		[gQLView setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
		[[gQLWindow contentView] addSubview:gQLView];
	}
	gQLView.items = _itemsView;
	[gQLView showItem:[sel lastObject]];
	[gQLWindow makeKeyAndOrderFront:nil];
	[gQLWindow makeFirstResponder:gQLView];
}

- (void)selectionChanged {
	if (gQuick && gQuickBrowser == self && [_itemsView.selection count]) {
		gQuickAt = 0;
		[self sendQuickLook];
	} else if ([self quickLookVisible] && [_itemsView.selection count])
		[gQLView showItem:_itemsView.items[[_itemsView.selection lastIndex]]];
	[self updateStatus];
	if ([_delegate respondsToSelector:@selector(browserSelectionDidChange:)]) [_delegate browserSelectionDidChange:self];
}
- (void)selectAll {
	if (_purpose != FKPurposeWindow && !_allowsMultipleSelection) return;
	[_itemsView setSelectionTo:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, [_itemsView.items count])]];
}

- (void)openPath:(FKItem *)it {
	if (it.isDir && it.kind == FC_FOLDER) {   // Pakete (.logicx, .bundle) sind auch in den Panels Dateien und werden gewählt, wie am Mac
		[self goTo:it.path];
		return;
	}
	if (it.dimmed) { NSBeep(); return; }
	if ([_delegate respondsToSelector:@selector(browser:openFile:)] && [_delegate browser:self openFile:it.path]) return;
	// PureDarwin 26.5: Mac-Programme mit ClokeOS' Mac-Frameworks starten (pd26/include/clokemacapp.h; ohne das Werkzeug wie bisher)
	if ([[it.path pathExtension] isEqualToString:@"app"] && ClokeOpenMacApp(it.path, nil)) return;
	fkOpen(it.path, nil);
}
- (void)itemsDoubleClicked:(NSInteger)i { if (i >= 0 && i < (NSInteger)[_itemsView.items count]) [self openPath:_itemsView.items[i]]; }
- (void)openSelection {
	NSArray *sel = [[_itemsView.items objectsAtIndexes:_itemsView.selection] copy];
	if ([sel count] == 1) { [self openPath:sel[0]]; return; }
	for (FKItem *it in sel) if (!it.isDir || it.kind != FC_FOLDER) fkOpen(it.path, nil);
}

- (void)newFolder {
	if (!_directory) return;
	char out[PATH_MAX];
	if (fc_mkdir_unique([_directory UTF8String], [L("newfolder.name") UTF8String], out, sizeof out)) { NSBeep(); return; }
	[self reload];
	NSString *p = [NSString stringWithUTF8String:out];
	[_itemsView.selection removeAllIndexes];
	[self selectPath:p];
	[_itemsView beginEditing:[_itemsView.selection firstIndex]];
}
- (void)renameSelection { if ([_itemsView.selection count] == 1) [_itemsView beginEditing:[_itemsView.selection firstIndex]]; }
- (void)trashSelection {
	NSArray *paths = [self selectedPaths];
	if (![paths count]) return;
	BOOL inTrash = [_directory isEqualToString:[NSString stringWithUTF8String:fc_special_path(FC_TRASH)]];
	for (NSString *p in paths) if (inTrash ? 0 : fc_trash([p UTF8String])) NSBeep();
	[self reload];
	[_sidebar setNeedsDisplay:YES];
}
- (void)emptyTrash { fc_empty_trash(); [self reload]; }
- (void)duplicateSelection {
	for (NSString *p in [self selectedPaths]) {
		char out[PATH_MAX];
		if (fc_copy([p UTF8String], [[p stringByDeletingLastPathComponent] UTF8String], out, sizeof out)) NSBeep();
	}
	[self reload];
}
- (void)compressSelection {
	NSArray *paths = [self selectedPaths];
	if ([paths count]) fkOpenArgs([@[ @"--compress" ] arrayByAddingObjectsFromArray:paths]);
}
- (void)copySelection { fkClipboardSet([self selectedPaths], NO); }
- (void)cutSelection { fkClipboardSet([self selectedPaths], YES); }
- (void)paste {
	BOOL cut = NO;
	NSArray *paths = _directory ? fkClipboardGet(&cut) : nil;
	if (![paths count]) return;
	[_itemsView.selection removeAllIndexes];
	NSMutableArray *done = [NSMutableArray array];
	for (NSString *p in paths) {
		char out[PATH_MAX];
		int r = cut ? fc_move([p UTF8String], [_directory UTF8String], out, sizeof out)
		            : fc_copy([p UTF8String], [_directory UTF8String], out, sizeof out);
		if (r) NSBeep(); else [done addObject:[NSString stringWithUTF8String:out]];
	}
	if (cut) {   // die alten Pfade gibt es nicht mehr
		gClipboard = nil;
		gClipboardCut = NO;
		[[NSPasteboard generalPasteboard] clearContents];
	}
	[self reload];
	for (NSString *p in done) [self selectPath:p];
}
- (void)focusSearch { [self openSearch]; }
- (void)openInTerminal {
	NSString *dir = _directory;
	NSArray *sel = [self selectedPaths];
	if ([sel count] == 1) { BOOL d = NO; if (fkExists(sel[0], &d) && d) dir = sel[0]; }
	if (!dir) return;
	NSTask *t = [[NSTask alloc] init];
	[t setLaunchPath:@"/bin/sh"];
	[t setArguments:@[ @"-c", @"cd \"$1\" && exec xfce4-terminal --working-directory=\"$1\"", @"sh", dir ]];
	@try { [t launch]; } @catch (NSException *e) { NSBeep(); }
}

- (NSMenu *)contextMenuForItem:(NSInteger)index {
	NSMenu *m = [[NSMenu alloc] initWithTitle:@""];
	if (_purpose != FKPurposeWindow) {
		[[m addItemWithTitle:L("menu.newfolder") action:@selector(newFolder) keyEquivalent:@""] setTarget:self];
		return m;
	}
	if (index >= 0) {
		[[m addItemWithTitle:L("menu.open") action:@selector(openSelection) keyEquivalent:@""] setTarget:self];
		[[m addItemWithTitle:L("menu.quicklook") action:@selector(toggleQuickLook) keyEquivalent:@""] setTarget:self];
		[m addItem:[NSMenuItem separatorItem]];
		[[m addItemWithTitle:L("menu.trash") action:@selector(trashSelection) keyEquivalent:@""] setTarget:self];
		[m addItem:[NSMenuItem separatorItem]];
		[[m addItemWithTitle:L("menu.rename") action:@selector(renameSelection) keyEquivalent:@""] setTarget:self];
		[[m addItemWithTitle:L("menu.duplicate") action:@selector(duplicateSelection) keyEquivalent:@""] setTarget:self];
		[[m addItemWithTitle:L("menu.compress") action:@selector(compressSelection) keyEquivalent:@""] setTarget:self];
		[[m addItemWithTitle:L("menu.copy") action:@selector(copySelection) keyEquivalent:@""] setTarget:self];
		[m addItem:[NSMenuItem separatorItem]];
		[[m addItemWithTitle:L("menu.terminal") action:@selector(openInTerminal) keyEquivalent:@""] setTarget:self];
	} else {
		[[m addItemWithTitle:L("menu.newfolder") action:@selector(newFolder) keyEquivalent:@""] setTarget:self];
		if (fkClipboardHasFiles()) [[m addItemWithTitle:L("menu.paste") action:@selector(paste) keyEquivalent:@""] setTarget:self];
		[m addItem:[NSMenuItem separatorItem]];
		[[m addItemWithTitle:_viewMode == FKViewModeIcons ? L("menu.aslist") : L("menu.asicons")
		              action:_viewMode == FKViewModeIcons ? @selector(showList) : @selector(showIcons) keyEquivalent:@""] setTarget:self];
		[[m addItemWithTitle:L("menu.terminal") action:@selector(openInTerminal) keyEquivalent:@""] setTarget:self];
		if ([_directory isEqualToString:[NSString stringWithUTF8String:fc_special_path(FC_TRASH)]])
			[[m addItemWithTitle:L("menu.emptytrash") action:@selector(emptyTrash) keyEquivalent:@""] setTarget:self];
	}
	return m;
}
@end

// ------------------------------------------------------------------------------------------------ Öffnen/Sichern
@interface FKPanelController : NSObject <FKBrowserDelegate, NSWindowDelegate>
@property (strong) NSWindow *window;
@property (strong) FKBrowserView *browser;
@property (strong) NSTextField *nameField;
@property (strong) NSButton *okButton;
@property BOOL save, exact;          // exact: nur die Endungen aus types gelten
@property (strong) NSArray *types;
@property (strong) NSArray *result;
@end

// Rückfrage, wenn es die Datei schon gibt: eigenes kleines Fenster über dem Dialog. Eingabetaste und Esc lassen die alte Datei in Ruhe.
#define FK_ASK_W 380
@interface FKReplaceView : NSView
@property (strong) NSArray *question, *text;    // in Zeilen zerlegt
@property BOOL yes;
@end
@implementation FKReplaceView
static NSArray *wrapped(NSString *s, CGFloat size, BOOL bold, CGFloat width) {
	NSDictionary *at = textAttrs(size, bold, fkText(), NSCenterTextAlignment);
	NSMutableArray *out = [NSMutableArray array];
	NSString *line = @"";
	for (NSString *word in [s componentsSeparatedByString:@" "]) {
		NSString *longer = [line length] ? [NSString stringWithFormat:@"%@ %@", line, word] : word;
		if ([line length] && [longer sizeWithAttributes:at].width > width) { [out addObject:line]; line = word; }
		else line = longer;
	}
	if ([line length]) [out addObject:line];
	return out;
}
- (BOOL)isFlipped { return YES; }
- (BOOL)isOpaque { return NO; }
- (BOOL)acceptsFirstResponder { return YES; }
- (void)replace:(id)sender { self.yes = YES; [NSApp stopModal]; }
- (void)keep:(id)sender { [NSApp stopModal]; }
- (void)keyDown:(NSEvent *)e { if ([[e characters] isEqualToString:@"\033"]) [self keep:nil]; else [super keyDown:e]; }
- (void)drawRect:(NSRect)dirty {
	CGFloat y = 26, w = NSWidth([self bounds]);
	[fkContent() setFill];
	NSRectFill([self bounds]);
	for (NSString *l in self.question) { drawText(l, NSMakeRect(20, y, w - 40, 19), 14, YES, fkText(), NSCenterTextAlignment); y += 19; }
	y += 8;
	for (NSString *l in self.text) { drawText(l, NSMakeRect(20, y, w - 40, 16), 12, NO, fkSecondary(), NSCenterTextAlignment); y += 16; }
}
+ (BOOL)replaces:(NSString *)path over:(NSWindow *)panel {
	FKReplaceView *v = [[FKReplaceView alloc] initWithFrame:NSMakeRect(0, 0, FK_ASK_W, 100)];
	NSString *folder = [[NSFileManager defaultManager] displayNameAtPath:[path stringByDeletingLastPathComponent]];
	v.question = wrapped([NSString stringWithFormat:L("panel.exists"), fitted([path lastPathComponent], 260, textAttrs(14, YES, fkText(), NSCenterTextAlignment))], 14, YES, FK_ASK_W - 48);
	v.text = wrapped([NSString stringWithFormat:L("panel.existstext"), folder ? folder : @""], 12, NO, FK_ASK_W - 56);
	CGFloat h = 26 + 19 * [v.question count] + 8 + 16 * [v.text count] + 22 + 28 + 20;
	NSRect over = [panel frame];
	NSWindow *q = [[NSWindow alloc] initWithContentRect:NSMakeRect(floor(NSMidX(over) - FK_ASK_W / 2), floor(NSMidY(over) - h / 2 + 40), FK_ASK_W, h)
	                                          styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskFullSizeContentView backing:NSBackingStoreBuffered defer:NO];
	FKHideTitlebar(q);
	[q setTitle:L("panel.save")];
	[q setReleasedWhenClosed:NO];
	[q setLevel:[panel level] + 1];
	[v setFrame:NSMakeRect(0, 0, FK_ASK_W, h)];
	[q setContentView:v];
	CGFloat bw = (FK_ASK_W - 40 - 10) / 2;
	for (int i = 0; i < 2; i++) {
		NSButton *b = [[NSButton alloc] initWithFrame:NSMakeRect(20 + i * (bw + 10), h - 20 - 28, bw, 28)];
		[b setTitle:i ? L("panel.cancel") : L("panel.replace")]; [b setBezelStyle:NSRoundedBezelStyle];
		[b setTarget:v]; [b setAction:i ? @selector(keep:) : @selector(replace:)];
		if (i) [b setKeyEquivalent:@"\r"];
		[v addSubview:b];
	}
	[q makeKeyAndOrderFront:nil];
	[q makeFirstResponder:v];
	[NSApp runModalForWindow:q];
	[q close];      // nicht nur ausblenden: PureDarwins AppKit hielte Größe und Bild fest, und das nächste Fenster an dieser Speicherstelle erbte sie
	[panel makeKeyAndOrderFront:nil];
	return v.yes;
}
@end

@implementation FKPanelController
- (NSString *)savePath {
	NSString *name = [[self.nameField stringValue] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
	if (![name length]) return nil;
	name = [name stringByReplacingOccurrencesOfString:@"/" withString:@":"];        // wie auf dem Mac: ein Schrägstrich gehört nicht in einen Namen
	NSString *e = [[name pathExtension] lowercaseString];
	if ([self.types count] && (![e length] || (self.exact && ![self.types containsObject:e]))) name = [name stringByAppendingPathExtension:self.types[0]];
	return [self.browser.directory stringByAppendingPathComponent:name];
}
- (void)ok:(id)sender {
	if (self.save) {
		NSString *p = [self savePath];
		BOOL d = NO;
		if (!p) { NSBeep(); return; }
		if (fkExists(p, &d)) {
			if (d && fc_kind_of([p UTF8String], 1) == FC_FOLDER) { [self.browser goTo:p]; return; }
			if (![FKReplaceView replaces:p over:self.window]) return;
		}
		self.result = @[ p ];
	} else {
		NSArray *sel = [self.browser selectedPaths];
		if (![sel count] && self.browser.canChooseDirectories) sel = @[ self.browser.directory ];
		if ([sel count] == 1) {
			BOOL d = NO;
			fkExists(sel[0], &d);
			if (d && !self.browser.canChooseDirectories && fc_kind_of([sel[0] UTF8String], 1) == FC_FOLDER) {
				[self.browser goTo:sel[0]];   // Ordner öffnen statt wählen
				return;
			}
		}
		if (![sel count]) { NSBeep(); return; }
		self.result = sel;
	}
	[NSApp stopModalWithCode:NSModalResponseOK];
}
- (void)cancel:(id)sender { self.result = nil; [NSApp stopModalWithCode:NSModalResponseCancel]; }
- (BOOL)windowShouldClose:(id)sender { [self cancel:sender]; return YES; }
- (BOOL)browser:(FKBrowserView *)b openFile:(NSString *)path {
	if (self.save) { [self.nameField setStringValue:[path lastPathComponent]]; [self ok:nil]; return YES; }
	self.result = @[ path ];
	[NSApp stopModalWithCode:NSModalResponseOK];
	return YES;
}
- (void)browserSelectionDidChange:(FKBrowserView *)b {
	if (!self.save) return;
	NSArray *sel = [b selectedPaths];
	BOOL d = NO;
	if ([sel count] == 1 && fkExists(sel[0], &d) && !d)
		[self.nameField setStringValue:[sel[0] lastPathComponent]];
}
@end

@implementation FKPanel
// Symbol für -[NSWorkspace iconForFile:] (appkit/docicon.m)
+ (NSImage *)fk_iconForPath:(NSString *)path {
	BOOL dir = NO;
	[[NSFileManager defaultManager] fileExistsAtPath:path isDirectory:&dir];
	return iconFor(path, fc_kind_of([path UTF8String], dir));
}
+ (NSArray *)fk_runPanelWithOptions:(NSDictionary *)o {
	FKPanelController *c = [[FKPanelController alloc] init];
	c.save = [o[@"purpose"] isEqualToString:@"save"];
	c.types = o[@"types"];
	c.exact = [o[@"exact"] boolValue];
	NSView *acc = o[@"accessory"];
	if (acc) {   // manche Zusatzansichten (Logic) melden einen kleineren Rahmen als ihre Unteransichten belegen
		NSSize sz = [acc frame].size;
		for (NSView *v in [acc subviews]) { sz.width = MAX(sz.width, NSMaxX([v frame])); sz.height = MAX(sz.height, NSMaxY([v frame])); }
		[acc setFrameSize:sz];
	}
	CGFloat accH = acc ? NSHeight([acc frame]) + 8 : 0;
	CGFloat W = 820, H = 520 + accH;
	NSRect vis = [[NSScreen mainScreen] visibleFrame];   // hohe Zusatzansichten (Logic): zuerst gibt die Dateiliste nach
	if (NSHeight(vis) > 0) H = MAX(MIN(H, NSHeight(vis)), 52 + accH + 160);
	NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, W, H)
	                                          styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable |
	                                                    NSWindowStyleMaskFullSizeContentView
	                                            backing:NSBackingStoreBuffered defer:NO];
	FKHideTitlebar(w);
	[w setTitle:[o[@"title"] length] ? o[@"title"] : (c.save ? L("panel.save") : L("panel.open"))];
	[w setReleasedWhenClosed:NO];
	[w setDelegate:c];
	c.window = w;
	NSView *content = [w contentView];
	CGFloat bottom = 52 + accH;
	CGFloat top = 0;
	if (c.save) {   // "Sichern unter:" unten links neben den Knöpfen (oben liegt die Ampel)
		NSTextField *lab = [[NSTextField alloc] initWithFrame:NSMakeRect(16, 17, 100, 20)];
		[lab setStringValue:L("panel.saveas")]; [lab setEditable:NO]; [lab setBordered:NO]; [lab setDrawsBackground:NO];
		[lab setAlignment:fkAlign(NSRightTextAlignment)];
		[content addSubview:lab];
		c.nameField = [[NSTextField alloc] initWithFrame:NSMakeRect(122, 14, W - 122 - 250, 24)];
		[c.nameField setStringValue:[o[@"name"] length] ? o[@"name"] : L("panel.untitled")];
		[content addSubview:c.nameField];
	}
	c.browser = [[FKBrowserView alloc] initWithFrame:NSMakeRect(0, bottom, W, H - bottom - top) purpose:c.save ? FKPurposeSave : FKPurposeOpen];
	[c.browser setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
	c.browser.delegate = c;
	c.browser.allowedExtensions = c.save ? nil : o[@"types"];
	c.browser.allowsMultipleSelection = [o[@"multiple"] boolValue];
	c.browser.canChooseFiles = o[@"files"] ? [o[@"files"] boolValue] : YES;
	c.browser.canChooseDirectories = [o[@"dirs"] boolValue];
	[content addSubview:c.browser];
	if (acc) {
		// der Rahmen gilt: ohne das schiebt Auto Layout eine Ansicht ohne Lagebedingungen in die Ecke (Logic)
		if ([acc respondsToSelector:@selector(setTranslatesAutoresizingMaskIntoConstraints:)]) [acc setTranslatesAutoresizingMaskIntoConstraints:YES];
		[acc setAutoresizingMask:NSViewMinXMargin | NSViewMaxXMargin | NSViewMaxYMargin];
		[acc setFrameOrigin:NSMakePoint((W - NSWidth([acc frame])) / 2, 52)];
		[content addSubview:acc];
	}
	if ([o[@"message"] length] && !c.save) {
		NSTextField *m = [[NSTextField alloc] initWithFrame:NSMakeRect(20, 16, W - 260, 20)];
		[m setStringValue:o[@"message"]]; [m setEditable:NO]; [m setBordered:NO]; [m setDrawsBackground:NO];
		[content addSubview:m];
	}
	NSButton *cancel = [[NSButton alloc] initWithFrame:NSMakeRect(W - 226, 12, 100, 28)];
	[cancel setTitle:L("panel.cancel")]; [cancel setBezelStyle:NSRoundedBezelStyle];
	[cancel setTarget:c]; [cancel setAction:@selector(cancel:)];
	[cancel setKeyEquivalent:@"\033"];
	[content addSubview:cancel];
	c.okButton = [[NSButton alloc] initWithFrame:NSMakeRect(W - 118, 12, 100, 28)];
	[c.okButton setTitle:[o[@"prompt"] length] ? o[@"prompt"] : (c.save ? L("panel.savebutton") : L("panel.openbutton"))];
	[c.okButton setBezelStyle:NSRoundedBezelStyle];
	[c.okButton setTarget:c]; [c.okButton setAction:@selector(ok:)];
	[c.okButton setKeyEquivalent:@"\r"];
	[content addSubview:c.okButton];
	NSString *dir = o[@"directory"];
	BOOL isDir = NO;
	if (![dir length] || !fkExists(dir, &isDir) || !isDir)
		dir = [NSString stringWithUTF8String:fc_special_path(c.save ? FC_DOCUMENTS : FC_HOME)];
	[c.browser goTo:dir];
	[w center];
	if (NSHeight(vis) > 0 && NSMinY([w frame]) < NSMinY(vis)) [w setFrameOrigin:NSMakePoint(NSMinX([w frame]), NSMinY(vis))];
	[w makeKeyAndOrderFront:nil];
	if (c.save) {
		[w makeFirstResponder:c.nameField];
		NSUInteger n = [[[c.nameField stringValue] stringByDeletingPathExtension] length];      // die Endung bleibt beim Tippen stehen
		if (n && [[w firstResponder] isKindOfClass:[NSText class]]) [(NSText *)[w firstResponder] setSelectedRange:NSMakeRange(0, n)];
	}
	// PureDarwins AppKit zählt die Schleife modaler Fenster nicht zu den gewöhnlichen: Was andere Fäden an den Hauptfaden schicken (Vorschaubilder,
	// Suchergebnisse), käme sonst erst nach dem Schließen an. Apples AppKit und Cocotron melden sie beim Start selbst an
	CFRunLoopAddCommonMode(CFRunLoopGetMain(), (__bridge CFStringRef)NSModalPanelRunLoopMode);
	[NSApp runModalForWindow:w];
	// das Fenster lebt noch, bis AppKit es losgelassen hat: Es darf niemanden mehr ansprechen, den es dann nicht mehr gibt
	[w setDelegate:nil];
	for (NSButton *b in @[ cancel, c.okButton ]) { [b setTarget:nil]; [b setKeyEquivalent:@""]; }
	c.browser.delegate = nil;
	[w makeFirstResponder:nil];
	[w close];
	if (acc) [acc removeFromSuperview];
	return c.result;
}
@end

// ------------------------------------------------------------------------------------------------ Ziehen und Ablegen
// Wie im Finder: ausgewählte Einträge auf einen Ordner, in ein anderes Fundus-Fenster oder auf die Seitenleiste ziehen.
// Bewegen auf demselben Volume, sonst kopieren; ⌥ kopiert immer (grünes Plus am Ziehbild); Papierkorb = in den Papierkorb,
// Programm = damit öffnen. Fensterfokus wie bei macOS: Das Quellfenster bleibt, wo es ist (preventWindowOrdering),
// das Zielfenster wird nicht aktiviert, nur die abgelegten Einträge sind dort danach ausgewählt.
// Die Schleife läuft im Programm selbst (eigenes Ziehbild-Fenster): Darlings NSDragging geht nicht über Fenster hinweg.
// Ziehen in andere Programme, ins Dock und auf den Schreibtisch (XDND) kommt später.

@interface FKDragImageView : NSView
@property (strong) FKItem *item;
@property NSInteger count;
@property BOOL copying, list, solid;   // solid: ohne Alphakanal im Fenster (ClokeOS), dafür ausgeschnitten
@property BOOL iconOnly;               // nur das Symbol zeichnen (für die Form aus dessen Pixeln)
- (NSRect)labelRect;
- (NSRect)copyBadgeRect;
- (NSRect)countBadgeRect;
@property NSRect iconRect;
@end
@implementation FKDragImageView
- (BOOL)isFlipped { return YES; }
- (BOOL)isOpaque { return NO; }
- (void)drawRect:(NSRect)dirty {
	[[NSColor clearColor] setFill];
	NSRectFill([self bounds]);
	NSRect ir = self.iconRect;
	CGFloat alpha = self.solid ? 1 : 0.75;
	if (!drawPreview(self.item, ir, alpha, self.list)) {
		CLDrawIcon(iconFor(self.item.path, self.item.kind), ir, alpha);
	}
	if (self.iconOnly) return;
	NSDictionary *at = textAttrs(13, NO, [NSColor whiteColor], self.list ? NSLeftTextAlignment : NSCenterTextAlignment);
	NSRect tr = [self labelRect];
	[rgb(124, 92, 255, self.solid ? 1 : 0.85) setFill];
	[[NSBezierPath bezierPathWithRoundedRect:tr xRadius:5 yRadius:5] fill];
	[fitted(self.item.name, NSWidth(tr) - 11, at) drawInRect:NSInsetRect(tr, 5, 1) withAttributes:at];
	// Zähler (mehrere Einträge) und grünes Plus (kopieren) oben rechts am Symbol, wie bei macOS
	if (self.copying) {
		NSRect b = [self copyBadgeRect];
		[rgb(52, 199, 89, 1) setFill];
		[[NSBezierPath bezierPathWithOvalInRect:b] fill];
		NSBezierPath *p = [NSBezierPath bezierPath];
		[p moveToPoint:NSMakePoint(NSMidX(b), NSMinY(b) + 4.5)]; [p lineToPoint:NSMakePoint(NSMidX(b), NSMaxY(b) - 4.5)];
		[p moveToPoint:NSMakePoint(NSMinX(b) + 4.5, NSMidY(b))]; [p lineToPoint:NSMakePoint(NSMaxX(b) - 4.5, NSMidY(b))];
		[p setLineWidth:2]; [[NSColor whiteColor] setStroke]; [p stroke];
	}
	if (self.count > 1) {
		NSString *n = [NSString stringWithFormat:@"%ld", (long)self.count];
		NSDictionary *bat = textAttrs(12, YES, [NSColor whiteColor], NSCenterTextAlignment);
		NSRect b = [self countBadgeRect];
		CGFloat w = NSWidth(b);
		[rgb(255, 59, 48, 1) setFill];
		[[NSBezierPath bezierPathWithRoundedRect:b xRadius:9 yRadius:9] fill];
		[n drawInRect:NSMakeRect(NSMinX(b), NSMinY(b) + 1, w, 16) withAttributes:bat];
	}
}
- (NSRect)labelRect {
	NSRect ir = self.iconRect;
	CGFloat tw = [self.item.name sizeWithAttributes:textAttrs(13, NO, [NSColor whiteColor], NSLeftTextAlignment)].width + 12;
	if (self.list) return NSMakeRect(NSMaxX(ir) + 6, NSMinY(ir) - 1, MIN(tw, NSWidth([self bounds]) - NSMaxX(ir) - 10), 19);
	tw = MIN(tw, NSWidth([self bounds]) - 4);
	return NSMakeRect(floor(NSMidX([self bounds]) - tw / 2), NSMaxY(self.iconRect) + 9, ceil(tw), 19);
}
- (NSRect)copyBadgeRect {
	if (!self.copying) return NSZeroRect;
	return NSMakeRect(NSMaxX(self.iconRect) - 6, NSMinY(self.iconRect) - 6, 18, 18);
}
- (NSRect)countBadgeRect {
	if (self.count <= 1) return NSZeroRect;
	NSString *n = [NSString stringWithFormat:@"%ld", (long)self.count];
	CGFloat w = MAX(18, [n sizeWithAttributes:textAttrs(12, YES, [NSColor whiteColor], NSCenterTextAlignment)].width + 10);
	CGFloat right = NSMaxX(self.iconRect) - 6 + 18 - (self.copying ? 20 : 0);
	return NSMakeRect(right - w, NSMinY(self.iconRect) - 6, ceil(w), 18);
}
@end

// abgerundetes Rechteck grob als Rechtecke für XShape (Ecken r abgeschnitten)
static void fkAddRoundedShape(NSMutableArray *rects, NSRect r, CGFloat rad) {
	if (NSIsEmptyRect(r)) return;
	CGFloat steps[] = { rad, rad * 0.45, rad * 0.15 };   // Einzug je Stufe von außen nach innen
	CGFloat h = rad / 3;
	for (int i = 0; i < 3; i++)
		[rects addObject:[NSValue valueWithRect:NSMakeRect(NSMinX(r) + steps[i], NSMinY(r) + i * h, NSWidth(r) - 2 * steps[i], NSHeight(r) - 2 * i * h)]];
	[rects addObject:[NSValue valueWithRect:NSInsetRect(r, 0, rad)]];
}

// FKBrowserView in einem Fenster finden (das Fenster selbst oder ein Teil davon)
static FKBrowserView *fkBrowserIn(NSView *v) {
	if ([v isKindOfClass:[FKBrowserView class]]) return (FKBrowserView *)v;
	for (NSView *s in [v subviews]) {
		FKBrowserView *b = fkBrowserIn(s);
		if (b) return b;
	}
	return nil;
}

typedef struct {
	FKItemsView *items;   // Hervorhebung in einer Elementansicht
	FKSidebarView *side;  // … oder in der Seitenleiste
	NSInteger index;      // Eintrag/Zeile (-1 = Ordner der Ansicht)
	NSString *dir;        // Zielordner (nil = kein Ziel)
	BOOL app, trash;
} fk_drop;
static BOOL fkPerformDrop(fk_drop cur, NSArray *paths, BOOL copying);

static void fkSetHighlight(fk_drop *d, BOOL on) {
	if (d->items) {
		d->items.dropIndex = on ? d->index : -1;
		d->items.dropOnView = on && d->index < 0;
		[d->items setNeedsDisplay:YES];
	}
	if (d->side) { d->side.dropRow = on ? d->index : -1; [d->side setNeedsDisplay:YES]; }
}

// Ziel am Bildschirmpunkt. Nur Fundus-Fenster dieses Programms; ein fremdes Fenster darüber verdeckt sie.
// over: Fenster, das das Fenstersystem schon als Ziel nennt (nil: selbst suchen)
static fk_drop fkDropAt(NSPoint screen, NSArray *paths, NSWindow *dragWin, NSWindow *over) {
	fk_drop d = { nil, nil, -1, nil, NO, NO };
	NSInteger num = over ? [over windowNumber] : [NSWindow windowNumberAtPoint:screen belowWindowWithWindowNumber:0];
	if (num && num == [dragWin windowNumber]) num = [NSWindow windowNumberAtPoint:screen belowWindowWithWindowNumber:num];
	NSWindow *w = num ? [NSApp windowWithWindowNumber:num] : nil;
	FKBrowserView *b = w ? fkBrowserIn([w contentView]) : nil;
	if (!b || b.purpose != FKPurposeWindow) return d;
	NSPoint base = [w convertScreenToBase:screen];
	NSPoint ps = [b.sidebar convertPoint:base fromView:nil];
	if (NSPointInRect(ps, [b.sidebar bounds])) {
		NSInteger r = [b.sidebar rowAtPoint:ps];
		if (r < 0) return d;
		d.side = b.sidebar; d.index = r; d.dir = b.sidebar.rows[r][@"path"];
		d.trash = [d.dir isEqualToString:[NSString stringWithUTF8String:fc_special_path(FC_TRASH)]];
	} else {
		NSPoint pi = [b.itemsView convertPoint:base fromView:nil];
		if (!NSPointInRect(pi, [b.itemsView visibleRect]) || (b.itemsView.mode == FKViewModeList && pi.y < LIST_HEAD)) return d;
		NSInteger i = [b.itemsView indexAtPoint:pi];
		FKItem *it = i >= 0 ? b.itemsView.items[i] : nil;
		d.items = b.itemsView;
		if (it && ![paths containsObject:it.path] && (it.kind == FC_FOLDER || it.kind == FC_APP)) {
			d.index = i; d.dir = it.path; d.app = it.kind == FC_APP;
		} else d.dir = b.directory;
		d.trash = [d.dir isEqualToString:[NSString stringWithUTF8String:fc_special_path(FC_TRASH)]];
	}
	// nicht in den eigenen Ordner, nicht in sich selbst oder einen Unterordner davon
	for (NSString *p in paths) {
		if (!d.app && [[p stringByDeletingLastPathComponent] isEqualToString:d.dir]) { d.dir = nil; break; }
		if ([d.dir isEqualToString:p] || [d.dir hasPrefix:[p stringByAppendingString:@"/"]]) { d.dir = nil; break; }
	}
	if (!d.dir) d.items = nil, d.side = nil;
	return d;
}

static BOOL fkCopies(NSArray *paths, NSString *dir, NSUInteger mods) {
	if (mods & NSAlternateKeyMask) return YES;
	for (NSString *p in paths)
		if (!fc_same_volume([[p stringByDeletingLastPathComponent] UTF8String], [dir UTF8String])) return YES;
	return NO;
}

static NSString *fkBundleID(NSString *app) {
	NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:[app stringByAppendingPathComponent:@"Contents/Info.plist"]];
	return info[@"CFBundleIdentifier"];
}

// ClokeOS: Fenster ohne Alphakanal. Bild in eine Bitmap zeichnen und nur die deckenden Pixel stehen lassen.
static void fkShapeDragWindow(NSWindow *dw, FKDragImageView *iv) {
	if (!iv.solid) return;
	{
		NSInteger W = (NSInteger)NSWidth([iv bounds]), H = (NSInteger)NSHeight([iv bounds]);
		NSBitmapImageRep *bm = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:W pixelsHigh:H bitsPerSample:8
		                       samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:W * 4 bitsPerPixel:32];
		[NSGraphicsContext saveGraphicsState];
		[NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:bm]];
		NSAffineTransform *flip = [NSAffineTransform transform];
		[flip translateXBy:0 yBy:H];
		[flip scaleXBy:1 yBy:-1];
		[flip concat];
		iv.iconOnly = YES;   // Text im gespiegelten Bitmap-Kontext lag bei Darling eine Zeile versetzt: nur das Symbol aus Pixeln
		[iv drawRect:[iv bounds]];
		iv.iconOnly = NO;
		[NSGraphicsContext restoreGraphicsState];
		NSMutableArray *rects = [NSMutableArray array];
		unsigned char *px = [bm bitmapData];
		NSInteger bpr = [bm bytesPerRow];
		for (NSInteger y = 0; px && y < H; y++)   // Zeile y der Bitmap = Fensterzeile y von oben
			for (NSInteger x = 0; x < W;) {
				while (x < W && px[y * bpr + x * 4 + 3] < 100) x++;
				NSInteger x0 = x;
				while (x < W && px[y * bpr + x * 4 + 3] >= 100) x++;
				if (x > x0) [rects addObject:[NSValue valueWithRect:NSMakeRect(x0, y, x - x0, 1)]];
			}
		fkAddRoundedShape(rects, [iv labelRect], 5);
		fkAddRoundedShape(rects, [iv copyBadgeRect], 9);
		fkAddRoundedShape(rects, [iv countBadgeRect], 9);
		[dw performSelector:@selector(clk_setShapeRects:) withObject:rects];
	}
}

static BOOL fkSameDrop(fk_drop *a, fk_drop *b) {
	return a->items == b->items && a->side == b->side && a->index == b->index && (a->dir == b->dir || [a->dir isEqualToString:b->dir]);
}

// Zeiger über Fundus-Fenstern: Ziel hervorheben, am Rand scrollen, federnde Ordner öffnen
static void fkHover(fk_drop *cur, NSTimeInterval *since, NSPoint screen, NSArray *paths, NSWindow *dragWin, NSWindow *over) {
	if (cur->items) {
		NSPoint pi = [cur->items convertPoint:[[cur->items window] convertScreenToBase:screen] fromView:nil];
		if ([cur->items fkAutoscrollTo:pi]) *since = [NSDate timeIntervalSinceReferenceDate];
	}
	fk_drop d = fkDropAt(screen, paths, dragWin, over);
	if (!fkSameDrop(&d, cur)) {
		fkSetHighlight(cur, NO);
		*cur = d;
		fkSetHighlight(cur, YES);
		*since = [NSDate timeIntervalSinceReferenceDate];
	}
	// Federnde Ordner (Finder): kurz über einem Ordner oder Seitenleisten-Eintrag warten öffnet ihn im selben Fenster
	BOOL springy = cur->dir && !cur->app && !cur->trash && ((cur->items && cur->index >= 0) || cur->side);
	if (!springy || [NSDate timeIntervalSinceReferenceDate] - *since <= 0.9) return;
	FKBrowserView *b = cur->items ? cur->items.browser : cur->side.browser;
	NSString *dir = [cur->dir copy];
	for (int k = 0; k < 2; k++) {   // zweimal aufblinken wie im Finder
		fkSetHighlight(cur, NO); [[b window] displayIfNeeded]; usleep(70000);
		fkSetHighlight(cur, YES); [[b window] displayIfNeeded]; usleep(70000);
	}
	fkSetHighlight(cur, NO);
	[b goTo:dir];
	*cur = fkDropAt(screen, paths, dragWin, over);
	fkSetHighlight(cur, YES);
	*since = [NSDate timeIntervalSinceReferenceDate];
}

static void fkReloadDir(NSString *dir) {
	for (NSWindow *w in [NSApp windows]) {
		FKBrowserView *b = fkBrowserIn([w contentView]);
		if (b && [b.directory isEqualToString:dir]) [b reload];
	}
}

// Das Ziel verschiebt selbst, bei großen Dateien auf ein anderes Laufwerk dauert das: jede Sekunde nachsehen, bis alle weg sind
static void fkReloadWhenGone(NSArray *paths, int tries) {
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
		NSMutableArray *left = [NSMutableArray array];
		for (NSString *p in paths)
			if ([[NSFileManager defaultManager] fileExistsAtPath:p]) [left addObject:p];
		if ([left count] < [paths count]) fkReloadDir([paths[0] stringByDeletingLastPathComponent]);
		if ([left count] && tries > 1) fkReloadWhenGone(left, tries - 1);
	});
}

// PureDarwins AppKit: Ziehen über die Fenster aller Programme führt der Compositor (wl_data_device), auch zu Linux-Programmen
static BOOL fkCompositorDrags(void) {
	return [NSPasteboard respondsToSelector:NSSelectorFromString(@"_pdDragOfferPasteboard")];
}

static NSArray *gDragPaths;   // eigenes Ziehen läuft: diese Pfade

// AppKit zieht zuerst selbst und gibt erst außerhalb aller eigenen Fenster an den Compositor ab; ein fremdes Fenster vor
// Fundus bemerkt es dabei nicht. Darum beginnt das Ziehen hier an einem Punkt weit draußen: der Compositor führt es von
// Anfang an und kennt die Reihenfolge aller Fenster. Fundus selbst ist dann ein Ziel wie jedes andere (NSDragging unten).
static void fkRunCompositorDrag(FKItemsView *src, FKDragImageView *iv, NSArray *paths, NSUInteger mods, CGFloat offX, CGFloat offY) {
	NSSize size = [iv bounds].size;
	NSBitmapImageRep *bm = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:(NSInteger)size.width pixelsHigh:(NSInteger)size.height
	                       bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
	NSGraphicsContext *gc = [NSGraphicsContext graphicsContextWithBitmapImageRep:bm];
	[NSGraphicsContext saveGraphicsState];
	[NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithGraphicsPort:[gc graphicsPort] flipped:YES]];
	NSAffineTransform *flip = [NSAffineTransform transform];
	[flip translateXBy:0 yBy:size.height];
	[flip scaleXBy:1 yBy:-1];
	[flip concat];
	[iv drawRect:[iv bounds]];
	[NSGraphicsContext restoreGraphicsState];
	NSImage *img = [[NSImage alloc] initWithSize:size];
	[img addRepresentation:bm];

	NSPasteboard *pb = [NSPasteboard pasteboardWithName:NSDragPboard];
	[pb declareTypes:@[ NSFilenamesPboardType, NSPasteboardTypeString ] owner:nil];
	[pb setPropertyList:paths forType:NSFilenamesPboardType];
	[pb setString:[paths componentsJoinedByString:@"\n"] forType:NSPasteboardTypeString];

	NSPoint out = NSMakePoint(-30000, -30000);
	NSEvent *ev = [NSEvent mouseEventWithType:NSLeftMouseDragged location:out modifierFlags:mods timestamp:[[NSApp currentEvent] timestamp]
	                             windowNumber:[[src window] windowNumber] context:nil eventNumber:0 clickCount:1 pressure:1];
	gDragPaths = paths;
	[[src window] dragImage:img at:NSMakePoint(out.x - offX, out.y + offY - size.height) offset:NSZeroSize event:ev pasteboard:pb source:src slideBack:NO];
	gDragPaths = nil;
	// ein fremdes Ziel kann verschoben haben, manche erst nach dem Loslassen
	fkReloadDir([paths[0] stringByDeletingLastPathComponent]);
	fkReloadWhenGone(paths, 60);
}

static void fkRunDrag(FKItemsView *src, NSEvent *ev, NSPoint startInWindow, NSInteger grabbed) {
	NSWindow *sw = [src window];
	NSArray *paths = [src.browser selectedPaths];
	if (![paths count] || grabbed < 0 || grabbed >= (NSInteger)[src.items count]) return;
	BOOL list = src.mode == FKViewModeList;

	// Ziehbild: Symbol und Name des gepackten Eintrags, an derselben Stelle unter dem Zeiger wie beim Packen
	NSRect r = [src rectOfItem:grabbed];
	NSRect iconInView = list ? NSMakeRect([src col:0] + 2, r.origin.y + 2, 16, 16) : NSMakeRect(NSMidX(r) - 32, r.origin.y + 6, 64, 64);
	NSSize size = list ? NSMakeSize(300, 28) : NSMakeSize(150, 112);
	FKDragImageView *iv = [[FKDragImageView alloc] initWithFrame:NSMakeRect(0, 0, size.width, size.height)];
	iv.item = src.items[grabbed];
	iv.count = [paths count];
	iv.list = list;
	iv.iconRect = list ? NSMakeRect(4, 6, 16, 16) : NSMakeRect((size.width - 64) / 2, 14, 64, 64);
	NSPoint grabInView = [src convertPoint:startInWindow fromView:nil];
	// Abstand Zeiger -> linke obere Ecke des Ziehbilds (Bildschirm: y nach oben)
	CGFloat offX = grabInView.x - NSMinX(iconInView) + NSMinX(iv.iconRect);
	CGFloat offY = grabInView.y - NSMinY(iconInView) + NSMinY(iv.iconRect);
	if (fkCompositorDrags()) {
		fkRunCompositorDrag(src, iv, paths, [ev modifierFlags], offX, offY);
		return;
	}
	NSWindow *dw = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, size.width, size.height) styleMask:NSBorderlessWindowMask
	                                             backing:NSBackingStoreBuffered defer:NO];
	[dw setOpaque:NO];
	[dw setBackgroundColor:[NSColor clearColor]];
	[dw setHasShadow:NO];
	[dw setIgnoresMouseEvents:YES];
	[dw setLevel:NSPopUpMenuWindowLevel];
	[dw setReleasedWhenClosed:NO];
	[dw setContentView:iv];
	iv.solid = [dw respondsToSelector:@selector(clk_setShapeRects:)];
	fkShapeDragWindow(dw, iv);
	NSPoint (^place)(NSPoint) = ^NSPoint(NSPoint screen) {
		NSPoint o = NSMakePoint(screen.x - offX, screen.y + offY - size.height);
		[dw setFrameOrigin:o];
		return o;
	};
	NSPoint startScreen = [sw convertBaseToScreen:startInWindow];
	NSPoint home = NSMakePoint(startScreen.x - offX, startScreen.y + offY - size.height);

	fk_drop cur = { nil, nil, -1, nil, NO, NO };
	NSUInteger mods = [ev modifierFlags];
	NSPoint lastWin = [ev locationInWindow];
	NSTimeInterval hoverSince = [NSDate timeIntervalSinceReferenceDate];
	BOOL first = YES;
	// Über fremden Fenstern (Dock, andere Programme): XDND im X11-Backend unseres AppKit (macapps/appkit/xdnd.m)
	BOOL canX = [NSApp respondsToSelector:@selector(clk_xdndUpdateFiles:atScreenPoint:copy:ignoring:)];
	NSInteger xstate = 0;   // 0 kein fremdes Ziel, 1 lehnt ab, 2 nimmt an
	for (;;) {
		NSEventType t = ev ? [ev type] : NSLeftMouseDragged;   // ev nil: Zeiger steht still (Federn, Rand-Scrollen)
		if (t == NSLeftMouseUp) break;
		if (ev && t != NSFlagsChanged) lastWin = [ev locationInWindow];
		if (ev) mods = [ev modifierFlags];
		NSPoint screen = [sw convertBaseToScreen:lastWin];
		if (t != NSFlagsChanged) {
			place(screen);
			if (first) { [dw orderFront:nil]; [dw display]; }   // gleich zeichnen: sonst zeigte das Fenster kurz alten Inhalt
			first = NO;
			fkHover(&cur, &hoverSince, screen, paths, dw, nil);
		}
		if (canX && !cur.dir) {
			NSInteger (*upd)(id, SEL, NSArray *, NSPoint, BOOL, NSWindow *) = (NSInteger (*)(id, SEL, NSArray *, NSPoint, BOOL, NSWindow *))objc_msgSend;
			xstate = upd(NSApp, @selector(clk_xdndUpdateFiles:atScreenPoint:copy:ignoring:), paths, screen, (mods & NSAlternateKeyMask) != 0, dw);
		} else if (xstate) {
			[NSApp performSelector:@selector(clk_xdndCancel)];
			xstate = 0;
		}
		BOOL copying = (cur.dir && !cur.app && !cur.trash && fkCopies(paths, cur.dir, mods)) || (xstate == 2 && (mods & NSAlternateKeyMask));
		if (copying != iv.copying) { iv.copying = copying; fkShapeDragWindow(dw, iv); [dw display]; }
		ev = [sw nextEventMatchingMask:NSLeftMouseDraggedMask | NSLeftMouseUpMask | NSFlagsChangedMask
		                     untilDate:[NSDate dateWithTimeIntervalSinceNow:0.05] inMode:NSEventTrackingRunLoopMode dequeue:YES];
	}
	fkSetHighlight(&cur, NO);

	if (!cur.dir && xstate == 2) {   // fremdes Ziel hat angenommen: ablegen, das Ziel erledigt den Rest
		[dw close];
		BOOL ok = ((BOOL (*)(id, SEL))objc_msgSend)(NSApp, @selector(clk_xdndDrop));
		TR("xdnd abgelegt: %d", ok);
		// bewegt das Ziel (Dock-Papierkorb), zeigt die Quelle das neu
		fkReloadDir([paths[0] stringByDeletingLastPathComponent]);
		return;
	}
	if (xstate) [NSApp performSelector:@selector(clk_xdndCancel)];
	if (!cur.dir) {   // kein Ziel: Ziehbild gleitet zurück
		NSPoint from = [dw frame].origin;
		for (int k = 1; k <= 8; k++) {
			CGFloat f = k / 8.0;
			[dw setFrameOrigin:NSMakePoint(from.x + (home.x - from.x) * f, from.y + (home.y - from.y) * f)];
			[dw display];
			usleep(14000);
		}
		[dw close];
		return;
	}
	[dw close];

	fkPerformDrop(cur, paths, !cur.trash && fkCopies(paths, cur.dir, mods));
}

// Ablegen ausführen (eigenes Ziehen und Ablage aus anderen Programmen): Programm = damit öffnen, Papierkorb, sonst kopieren/bewegen.
// Danach alle Fenster mit Quelle oder Ziel neu lesen und im Zielfenster die abgelegten Einträge auswählen, ohne es zu aktivieren.
static BOOL fkPerformDrop(fk_drop cur, NSArray *paths, BOOL copying) {
	NSMutableArray *results = [NSMutableArray array];
	if (cur.app) {
		NSString *bid = fkBundleID(cur.dir);
		for (NSString *p in paths) fkOpen(p, bid);
		return [paths count] > 0;
	}
	NSMutableSet *dirs = [NSMutableSet setWithObject:cur.dir];
	BOOL any = NO;
	for (NSString *p in paths) {
		char out[PATH_MAX] = "";
		int err = cur.trash ? fc_trash([p UTF8String])
		        : copying ? fc_copy([p UTF8String], [cur.dir UTF8String], out, sizeof out)
		                  : fc_move([p UTF8String], [cur.dir UTF8String], out, sizeof out);
		if (err) { NSBeep(); TR("ablegen %s: %s", [p UTF8String], strerror(err)); continue; }
		any = YES;
		[dirs addObject:[p stringByDeletingLastPathComponent]];
		if (*out) [results addObject:[NSString stringWithUTF8String:out]];
	}
	for (NSWindow *w in [NSApp windows]) {
		FKBrowserView *b = fkBrowserIn([w contentView]);
		if (!b || ![dirs containsObject:b.directory]) continue;
		[b reload];
		if ([b.directory isEqualToString:cur.dir] && [results count]) {
			[b.itemsView.selection removeAllIndexes];
			for (NSString *p in results) [b selectPath:p];
		}
	}
	return any;
}

// ------------------------------------------------------------------------------------------------ Ablage aus anderen Programmen
// XDND-Ziel über unser AppKit (macapps/appkit/xdnd.m): dieselben Ziele und Hervorhebungen wie beim Ziehen in Fundus selbst.
// Wie im Finder: auf demselben Volume bewegen, sonst kopieren; verlangt die Quelle Kopieren (⌥), immer kopieren.
static fk_drop gIn = { nil, nil, -1, nil, NO, NO };

@implementation FKBrowserView (ClokeXdndTarget)
- (NSInteger)clk_xdndOverScreenPoint:(NSPoint)p copy:(BOOL)c {
	fk_drop d = fkDropAt(p, @[], nil, nil);
	if (!fkSameDrop(&d, &gIn)) {
		fkSetHighlight(&gIn, NO);
		gIn = d;
		fkSetHighlight(&gIn, YES);
		[[self window] displayIfNeeded];
	}
	if (!d.dir) return 0;
	if (d.app) return 3;
	return d.trash ? 2 : c ? 1 : 2;   // ob wirklich bewegt wird, entscheidet beim Ablegen das Volume
}
- (void)clk_xdndExited {
	fkSetHighlight(&gIn, NO);
	gIn = (fk_drop){ nil, nil, -1, nil, NO, NO };
	[[self window] displayIfNeeded];
}
- (BOOL)clk_xdndDropFiles:(NSArray *)paths atScreenPoint:(NSPoint)p copy:(BOOL)c {
	fk_drop d = fkDropAt(p, paths, nil, nil);   // jetzt mit den Pfaden: nicht in den eigenen Ordner
	if (!d.dir || ![paths count]) return NO;
	TR("xdnd: %lu Datei(en) nach %s", (unsigned long)[paths count], [d.dir UTF8String]);
	return fkPerformDrop(d, paths, !d.trash && (c || fkCopies(paths, d.dir, 0)));
}
@end

// Dasselbe über NSDragging (PureDarwins AppKit). Aktualisierungen kommen nur bei Bewegung, darum scrollt und federt ein Timer.
static NSArray *gInPaths;
static NSTimer *gInTimer;
static NSTimeInterval gInSince;
static NSPoint gInPoint;
static __weak NSWindow *gInWindow;

@implementation FKItemsView (ClokeDragSource)
- (NSDragOperation)draggingSourceOperationMaskForLocal:(BOOL)local {
	if ([NSEvent modifierFlags] & NSAlternateKeyMask) return NSDragOperationCopy;
	return NSDragOperationCopy | NSDragOperationMove | NSDragOperationGeneric;
}
@end

@implementation FKBrowserView (ClokeDragTarget)
- (BOOL)fkInCopies:(id<NSDraggingInfo>)info {
	if (!([info draggingSourceOperationMask] & NSDragOperationMove)) return YES;
	return fkCopies(gInPaths, gIn.dir, [NSEvent modifierFlags]);
}
- (void)fkInTick:(NSTimer *)t {
	fkHover(&gIn, &gInSince, gInPoint, gInPaths, nil, gInWindow);
}
- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)info {
	gInWindow = [info draggingDestinationWindow];
	gInPoint = [gInWindow convertBaseToScreen:[info draggingLocation]];
	fkHover(&gIn, &gInSince, gInPoint, gInPaths, nil, gInWindow);
	if (!gIn.dir || ![gInPaths count]) return NSDragOperationNone;
	if (gIn.trash) return [info draggingSourceOperationMask] & NSDragOperationMove ? NSDragOperationMove : NSDragOperationNone;
	return gIn.app || [self fkInCopies:info] ? NSDragOperationCopy : NSDragOperationMove;
}
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)info {
	// die Pfade gleich lesen: am Volume hängt, ob bewegt oder kopiert wird, und die Quelle verlässt sich auf die Antwort
	gInPaths = gDragPaths ?: fkPathsOn([info draggingPasteboard]);
	gInSince = [NSDate timeIntervalSinceReferenceDate];
	[gInTimer invalidate];
	gInTimer = [NSTimer timerWithTimeInterval:0.05 target:self selector:@selector(fkInTick:) userInfo:nil repeats:YES];
	for (NSString *mode in @[ NSDefaultRunLoopMode, NSEventTrackingRunLoopMode ]) [[NSRunLoop currentRunLoop] addTimer:gInTimer forMode:mode];
	return [self draggingUpdated:info];
}
- (void)fkInEnd {
	[gInTimer invalidate];
	gInTimer = nil;
	gInPaths = nil;
	[self clk_xdndExited];
}
- (void)draggingExited:(id<NSDraggingInfo>)info { [self fkInEnd]; }
- (BOOL)performDragOperation:(id<NSDraggingInfo>)info {
	fk_drop d = gIn;
	NSArray *paths = gInPaths;
	BOOL copying = d.dir && !d.trash && !d.app && [self fkInCopies:info];
	[self fkInEnd];
	TR("abgelegt: %lu Datei(en) nach %s, kopieren %d", (unsigned long)[paths count], [d.dir UTF8String], copying);
	return d.dir && [paths count] && fkPerformDrop(d, paths, copying);
}
@end

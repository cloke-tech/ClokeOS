/* Kennt das System eine Schrift dieses Namens? macOS gibt für unbekannte Namen nil zurück (Logic Pro fragt erst nach "System-Regular" und nimmt
 * bei nil die Systemschrift); fontconfig liefert dagegen immer irgendeinen Ersatz. Bekannt ist, was installiert ist oder auf macOS mitgeliefert
 * wird (dafür gibt es hier eine Ersatzschrift). */
#import <Foundation/Foundation.h>
#import <AppKit/NSFont.h>
#import <Onyx2D/O2Font_freetype.h>
#import <objc/runtime.h>
#include <ft2build.h>
#include FT_FREETYPE_H
#include FT_TRUETYPE_TABLES_H
#include <fontconfig/fontconfig.h>
#include <string.h>

/* Familien aus /System/Library/Fonts eines Macs, klein und ohne Leerzeichen */
static const char k_mac[] = " "
    "academyengravedlet albayan alnile altarikh americantypewriter andalemono apple applebraille applechancery applecoloremoji applegothic "
    "applemyungjo applesdgothicneo applesymbols arial arialblack arialhebrew arialhebrewscholar arialnarrow arialroundedmtbold arialunicodems "
    "athelas avenir avenirnext avenirnextcondensed ayuthaya baghdad banglamn banglasangammn baskerville beirut bigcaslon bodoni72 "
    "bodoni72oldstyle bodoni72smallcaps bodoniornaments bodonisvtytwoitctt bodonisvtytwoositctt bodonisvtytwoscitctt bradleyhand "
    "brushscriptmt chalkboard chalkboardse chalkduster charter cochin comicsansms copperplate corsivahebrew courier couriernew damascus "
    "decotypenaskh devanagarimt devanagarisangammn didot dinalternate dincondensed diwankufi diwanmishafi diwanmishafigold diwanthuluth "
    "euphemiaucas farah farisi futura galvji gb18030bitmap geezapro geneva georgia gillsans granthasangammn gujaratimt gujaratisangammn "
    "gurmukhimn gurmukhimt gurmukhisangammn heitisc heititc helvetica helveticaneue herculanum hiraginokakugothicpro hiraginokakugothicpron "
    "hiraginokakugothicstd hiraginokakugothicstdn hiraginomarugothicpro hiraginomarugothicpron hiraginominchopro hiraginominchopron "
    "hiraginosans hiraginosansgb hirakakupro hirakakupron hirakakustd hirakakustdn hiramarupro hiramarupron hiraminpro hiraminpron "
    "hoeflertext impact inaimathi iowanoldstyle itfdevanagari itfdevanagarimarathi kailasa kannadamn kannadasangammn kefaiii khmermn "
    "khmersangammn kohinoorbangla kohinoordevanagari kohinoorgujarati kohinoortelugu kokonor krungthep kufistandardgk laomn laosangammn "
    "lucidagrande luminari malayalammn malayalamsangammn marion markerfelt menlo microsoftsansserif mishafi mishafigold monaco "
    "monotypegurmukhi mshtakan muktamahee muna myanmarmn myanmarsangammn nadeem newpeninimmt noteworthy notonastaliqurdu notosansadlam "
    "notosansarmenian notosansavestan notosansbamum notosansbassavah notosansbatak notosansbhaiksuki notosansbuginese notosansbuhid "
    "notosanscarian notosanscaucasianalbanian notosanschakma notosanscham notosanscoptic notosanscuneiform notosanscypriot notosansduployan "
    "notosansegyptianhieroglyphs notosanselbasan notosansglagolitic notosansgothic notosansgunjalagondi notosanshanifirohingya "
    "notosanshanunoo notosanshatran notosansimperialaramaic notosansinscriptionalpahlavi notosansinscriptionalparthian notosansjavanese "
    "notosanskaithi notosanskannada notosanskayahli notosanskharoshthi notosanskhojki notosanskhudawadi notosanslepcha notosanslimbu "
    "notosanslineara notosanslinearb notosanslisu notosanslycian notosanslydian notosansmahajani notosansmandaic notosansmanichaean "
    "notosansmarchen notosansmasaramgondi notosansmeeteimayek notosansmendekikakui notosansmeroitic notosansmiao notosansmodi "
    "notosansmongolian notosansmro notosansmultani notosansmyanmar notosansnabataean notosansnagmundari notosansnewa notosansnewtailue "
    "notosansnko notosansolchiki notosansoldhungarian notosansolditalic notosansoldnortharabian notosansoldpermic notosansoldpersian "
    "notosansoldsoutharabian notosansoldturkic notosansoriya notosansosage notosansosmanya notosanspahawhhmong notosanspalmyrene "
    "notosanspaucinhau notosansphagspa notosansphoenician notosanspsalterpahlavi notosansrejang notosanssamaritan notosanssaurashtra "
    "notosanssharada notosanssiddham notosanssorasompeng notosanssundanese notosanssunuwar notosanssylotinagri notosanssyriac notosanstagalog "
    "notosanstagbanwa notosanstaile notosanstaitham notosanstaiviet notosanstakri notosansthaana notosanstifinagh notosanstirhuta "
    "notosansugaritic notosansvai notosanswancho notosanswarangciti notosansyi notosanszawgyi notoserifahom notoserifbalinese "
    "notoserifhmongnyiakeng notoserifmyanmar notoserifyezidi optima oriyamn oriyasangammn palatino papyrus partylet phosphate "
    "plantagenetcherokee ptmono ptsans ptsanscaption ptsansnarrow ptserif ptserifcaption raanana rockwell sana sathu savoyelet seravek "
    "shreedev0714 shreedevanagari714 signpainter silom sinhalamn sinhalasangammn skia snellroundhand songtisc songtitc stheitisc stheititc "
    "stixgeneral stixintegralsd stixintegralssm stixintegralsup stixintegralsupd stixintegralsupsm stixnonunicode stixsizefivesym "
    "stixsizefoursym stixsizeonesym stixsizethreesym stixsizetwosym stixtwomath stixtwotext stixvariants stsong stsongti sukhumvitset "
    "superclarendon symbol tahoma tamilmn tamilsangammn telugumn telugusangammn thonburi times timesnewroman trattatello trebuchet "
    "trebuchetms verdana waseem webdings wingdings wingdings2 wingdings3 zapfdingbats zapfino ";

FcConfig *O2FontSharedFontConfig(void);   /* dieselbe Konfiguration, in die CTFontManager die Schriften der Programme einträgt */
static BOOL installed(const char *key, const char *name) {
    FcPattern *p = FcPatternBuild(NULL, key, FcTypeString, name, NULL);
    FcObjectSet *o = FcObjectSetBuild(FC_FAMILY, NULL);
    FcFontSet *s = p && o ? FcFontList(O2FontSharedFontConfig(), p, o) : NULL;
    BOOL yes = s && s->nfont > 0;
    if (s) FcFontSetDestroy(s);
    if (o) FcObjectSetDestroy(o);
    if (p) FcPatternDestroy(p);
    return yes;
}

BOOL ClkFontNameKnown(NSString *name) {
    if ([name length] == 0) return NO;
    if ([name hasPrefix: @"."]) return YES;
    static NSMutableDictionary *cache;
    @synchronized([NSFileManager class]) {
        if (cache == nil) cache = [NSMutableDictionary new];
        NSNumber *n = [cache objectForKey: name];
        if (n) return [n boolValue];
    }
    NSString *flat = [[name lowercaseString] stringByReplacingOccurrencesOfString: @" " withString: @""];
    const char *u = [name UTF8String];
    BOOL yes = [flat hasPrefix: @"sanfrancisco"] || [flat hasPrefix: @"sfpro"] || [flat hasPrefix: @"sfmono"] || [flat hasPrefix: @"sfcompact"];
    /* "helvetica-bold", "helveticabold": die Familie steht vorn, dahinter nur noch der Schnitt */
    for (NSUInteger k = [flat length]; !yes && k >= 4; k--) {
        char key[96];
        snprintf(key, sizeof key, " %s ", [[flat substringToIndex: k] UTF8String]);
        if (k < sizeof key - 2 && strstr(k_mac, key)) yes = YES;
    }
    if (!yes && strchr(u, ':')) {   /* die Namen aus availableFonts: "Liberation Sans:style=Regular:slant=0:weight=80:width=100" */
        FcPattern *p = FcNameParse((const FcChar8 *) u);
        FcChar8 *family;
        if (p && FcPatternGetString(p, FC_FAMILY, 0, &family) == FcResultMatch) yes = installed(FC_FAMILY, (const char *) family);
        if (p) FcPatternDestroy(p);
    }
    if (!yes) yes = installed(FC_FAMILY, u) || installed(FC_FULLNAME, u) || installed("postscriptname", u);
    /* nur Treffer merken: ein Programm kann später eigene Schriften anmelden */
    if (yes) @synchronized([NSFileManager class]) { [cache setObject: [NSNumber numberWithBool: YES] forKey: name]; }
    return yes;
}

static BOOL is_cjk(unichar c) { return (c >= 0x1100 && c <= 0x11ff) || (c >= 0x2e80 && c <= 0xd7ff) || (c >= 0xf900 && c <= 0xfaff) || (c >= 0xfe30 && c <= 0xfe4f) || (c >= 0xff00 && c <= 0xffef); }
static BOOL is_hangul(unichar c) { return (c >= 0x1100 && c <= 0x11ff) || (c >= 0x3130 && c <= 0x318f) || (c >= 0xa960 && c <= 0xa97f) || (c >= 0xac00 && c <= 0xd7ff); }

/* Dieselben Schriftzeichen sehen je Land anders aus. Wie bei macOS entscheidet die Liste der bevorzugten Sprachen, ohne Treffer gelten die
 * vereinfachten Formen; Hangul nimmt die koreanische Schrift. */
static const char *cjk_family(unichar c) {
    if (is_hangul(c)) return "Noto Sans CJK KR";
    static const char *family;
    if (family == NULL) {
        const char *f = "Noto Sans CJK SC";
        for (NSString *l in [NSLocale preferredLanguages]) {
            if ([l hasPrefix: @"ja"]) f = "Noto Sans CJK JP";
            else if ([l hasPrefix: @"ko"]) f = "Noto Sans CJK KR";
            else if ([l hasPrefix: @"zh-HK"] || [l hasPrefix: @"zh-Hant-HK"]) f = "Noto Sans CJK HK";
            else if ([l hasPrefix: @"zh-Hant"] || [l hasPrefix: @"zh-TW"]) f = "Noto Sans CJK TC";
            else if (![l hasPrefix: @"zh"]) continue;
            break;
        }
        family = f;
    }
    return family;
}

/* der Name, unter dem availableFonts die Schrift in dieser Datei führt */
static NSString *listed_name(const FcChar8 *family, const FcChar8 *file, int index) {
    NSString *name = nil;
    FcPattern *p = FcPatternBuild(NULL, FC_FAMILY, FcTypeString, family, NULL);
    FcObjectSet *o = FcObjectSetBuild(FC_FAMILY, FC_STYLE, FC_SLANT, FC_WIDTH, FC_WEIGHT, "postscriptname", FC_FILE, FC_INDEX, NULL);
    FcFontSet *s = p && o ? FcFontList(O2FontSharedFontConfig(), p, o) : NULL;
    for (int i = 0; s && name == nil && i < s->nfont; i++) {
        FcChar8 *f;
        int n;
        if (FcPatternGetString(s->fonts[i], FC_FILE, 0, &f) != FcResultMatch || strcmp((char *) f, (char *) file)) continue;
        if (FcPatternGetInteger(s->fonts[i], FC_INDEX, 0, &n) != FcResultMatch || n != index) continue;
        FcChar8 *ps, *other;
        int same = 0;
        if (FcPatternGetString(s->fonts[i], "postscriptname", 0, &ps) == FcResultMatch && ps[0]) {   /* wie WSDisplay.m: eindeutig oder Muster */
            for (int j = 0; j < s->nfont; j++)
                if (FcPatternGetString(s->fonts[j], "postscriptname", 0, &other) == FcResultMatch && !strcmp((char *) other, (char *) ps)) same++;
            if (same == 1) { name = [NSString stringWithUTF8String: (char *) ps]; break; }
        }
        FcPatternDel(s->fonts[i], "postscriptname");
        FcPatternDel(s->fonts[i], FC_FILE);
        FcPatternDel(s->fonts[i], FC_INDEX);
        FcChar8 *u = FcNameUnparse(s->fonts[i]);
        if (u) { name = [NSString stringWithUTF8String: (char *) u]; FcStrFree(u); }
    }
    if (s) FcFontSetDestroy(s);
    if (o) FcObjectSetDestroy(o);
    if (p) FcPatternDestroy(p);
    return name;
}

FT_Face ClkFaceOfFont(NSFont *font) {
    Ivar v = class_getInstanceVariable([NSFont class], "_cgFont");
    id cg = v ? object_getIvar(font, v) : nil;
    return [cg isKindOfClass: [O2Font_freetype class]] ? [(O2Font_freetype *) cg face] : NULL;
}

/* Schrift für ein Zeichen, das font fehlt: fontconfig kennt den Zeichenvorrat aller Schriften, ohne sie zu öffnen, und wählt nach Strichstärke und
 * Neigung. Vorher öffnete AppKit der Reihe nach alle Schriften (und fand keine, weil fontWithName: die Namen aus availableFonts nicht kannte).
 * Gemerkt wird je Block von 256 Zeichen, bei CJK für alle zusammen. nil: keine Schrift hat das Zeichen. */
static BOOL covers(NSFont *f, UTF32Char c) {
    FT_Face face = c > 0xffff ? ClkFaceOfFont(f) : NULL;
    return c > 0xffff ? face && FT_Get_Char_Index(face, c) != 0 : [[f coveredCharacterSet] characterIsMember: c];
}
NSFont *ClkSubstituteFont(UTF32Char c, BOOL emoji, NSFont *font) {
    static NSMutableDictionary *cache;
    FT_Face face = ClkFaceOfFont(font);
    int weight = FC_WEIGHT_REGULAR, slant = FC_SLANT_ROMAN, mono = 0;
    if (face) {
        TT_OS2 *os2 = (TT_OS2 *) FT_Get_Sfnt_Table(face, FT_SFNT_OS2);
        weight = os2 && os2->usWeightClass >= 1 && os2->usWeightClass <= 1000 ? FcWeightFromOpenType(os2->usWeightClass) : face->style_flags & FT_STYLE_FLAG_BOLD ? FC_WEIGHT_BOLD : FC_WEIGHT_REGULAR;
        if (face->style_flags & FT_STYLE_FLAG_ITALIC) slant = FC_SLANT_ITALIC;
        mono = FT_IS_FIXED_WIDTH(face) != 0;
    }
    const char *cjk = emoji ? "Noto Emoji" : c <= 0xffff && is_cjk(c) ? cjk_family(c) : NULL;
    NSString *key = [NSString stringWithFormat: @"%s %d %d %d %d", cjk ?: "", cjk ? 0 : c >> 8, weight, slant, mono];
    NSString *name;
    @synchronized([NSFileManager class]) { name = [[[cache objectForKey: key] retain] autorelease]; }
    if (name) {
        NSFont *f = [NSFont fontWithName: name size: [font pointSize]];
        if (covers(f, c)) return f;
        name = nil;
    }
    FcPattern *p = FcPatternCreate();
    FcCharSet *set = FcCharSetCreate();
    FcCharSetAddChar(set, c);
    if (cjk) FcPatternAddString(p, FC_FAMILY, (const FcChar8 *) cjk);
    FcPatternAddString(p, FC_FAMILY, (const FcChar8 *) (mono ? "monospace" : "sans-serif"));
    FcPatternAddCharSet(p, FC_CHARSET, set);
    FcPatternAddInteger(p, FC_WEIGHT, weight);
    FcPatternAddInteger(p, FC_SLANT, slant);
    FcPatternAddBool(p, FC_VARIABLE, FcFalse);
    FcConfigSubstitute(O2FontSharedFontConfig(), p, FcMatchPattern);
    FcDefaultSubstitute(p);
    FcResult r;
    FcPattern *m = FcFontMatch(O2FontSharedFontConfig(), p, &r);
    FcCharSet *has;
    FcChar8 *file, *family;
    int index = 0;
    if (m && FcPatternGetCharSet(m, FC_CHARSET, 0, &has) == FcResultMatch && FcCharSetHasChar(has, c) &&
        FcPatternGetString(m, FC_FILE, 0, &file) == FcResultMatch && FcPatternGetString(m, FC_FAMILY, 0, &family) == FcResultMatch) {
        FcPatternGetInteger(m, FC_INDEX, 0, &index);
        name = listed_name(family, file, index);
    }
    if (m) FcPatternDestroy(m);
    FcCharSetDestroy(set);
    FcPatternDestroy(p);
    NSFont *f = name ? [NSFont fontWithName: name size: [font pointSize]] : nil;
    if (!covers(f, c)) return nil;
    @synchronized([NSFileManager class]) {
        if (cache == nil) cache = [NSMutableDictionary new];
        [cache setObject: name forKey: key];
    }
    return f;
}

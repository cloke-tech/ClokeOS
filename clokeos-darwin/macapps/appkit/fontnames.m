/* Kennt das System eine Schrift dieses Namens? macOS gibt für unbekannte Namen nil zurück (Logic Pro fragt erst nach "System-Regular" und nimmt
 * bei nil die Systemschrift); fontconfig liefert dagegen immer irgendeinen Ersatz. Bekannt ist, was installiert ist oder auf macOS mitgeliefert
 * wird (dafür gibt es hier eine Ersatzschrift). */
#import <Foundation/Foundation.h>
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
    if (!yes) yes = installed(FC_FAMILY, u) || installed(FC_FULLNAME, u) || installed("postscriptname", u);
    /* nur Treffer merken: ein Programm kann später eigene Schriften anmelden */
    if (yes) @synchronized([NSFileManager class]) { [cache setObject: [NSNumber numberWithBool: YES] forKey: name]; }
    return yes;
}

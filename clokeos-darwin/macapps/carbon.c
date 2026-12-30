/* libclokeos_carbon: die wenigen Carbon-Funktionen aus CoreServices, die Logic Pros OMF.framework
 * bindet und PureDarwins CoreServices-Attrappe nicht hat. macapps/carbon.sh trägt die Bibliothek
 * als LC_REEXPORT_DYLIB in CoreServices und in das Carbon-Framework (eine leere Hülle) ein.
 *
 * Nur das Nötige, mit dem Verhalten der Mac-Fassung, soweit es aus der Beschreibung folgt:
 *   NewPtr / DisposePtr           malloc / free (NewPtr(0) liefert einen gültigen Zeiger)
 *   TickCount                     60-Hz-Ticks seit dem Start
 *   UCConvertCFAbsoluteTimeToSeconds
 *                                 CFAbsoluteTime (Sekunden seit 2001) -> Sekunden seit 1904
 *   PBGetVolumeInfoSync           meldet nsvErr (-35): es gibt keine Volume-Verwaltung des Classic-Mac-OS
 *   InsTime/InsXTime/PrimeTime/RmvTime  Time Manager mit einem Faden je Aufgabe (Logics Sequenzer-Takt) */
#include <mach/mach_time.h>
#include <stdint.h>
#include <stdlib.h>

void *NewPtr(long size) { return malloc(size > 0 ? (size_t)size : 1); }
void DisposePtr(void *p) { free(p); }

uint32_t TickCount(void) {
  static mach_timebase_info_data_t tb;
  if (!tb.denom) mach_timebase_info(&tb);
  uint64_t ns = mach_absolute_time() * tb.numer / tb.denom;
  return (uint32_t)(ns / (1000000000ull / 60));
}

int32_t UCConvertCFAbsoluteTimeToSeconds(double abs, uint32_t *secs) {
  double s = abs + 3061152000.0;   /* kCFAbsoluteTimeIntervalSince1904 */
  if (s < 0 || s > 4294967295.0) return -50;   /* paramErr */
  *secs = (uint32_t)s;
  return 0;
}

int16_t PBGetVolumeInfoSync(void *pb) { (void)pb; return -35; }

/* Text Input Services (HIToolbox): eine Eingabequelle, die US-Belegung, mit den Eigenschaften, die ein Mac dafür meldet (Test tis). Logic Pro liest den
 * lokalisierten Namen (seine Kurzbefehl-Dateien heißen "U.S..logikcs" usw.); dass Buchstabenbefehle dort nicht wirken, behebt das allein nicht.
 * Die Konstanten sind echte CFStrings mit Apples Werten. CoreFoundation wird erst zur Laufzeit gesucht, die Bibliothek bindet sie nicht
 * (die Klasse der konstanten Strings löst dyld über -U auf). */
#include <dlfcn.h>
#include <pthread.h>
extern int __CFConstantStringClassReference[] __attribute__((weak_import));
typedef struct { const void *isa; unsigned long flags; const char *s; long n; } ck_cfstr;
#define CK_STR(id, text) static const ck_cfstr id __attribute__((section("__DATA,__cfstring"), used)) = { __CFConstantStringClassReference, 0x7c8, text, sizeof text - 1 }
#define CK_CONST(name, text) CK_STR(ck_s_##name, text); const void *const name = &ck_s_##name
CK_CONST(kTISPropertyBundleID, "TSMInputSourcePropertyBundleID");
CK_CONST(kTISPropertyIconImageURL, "TISPropertyIconImageURL");
CK_CONST(kTISPropertyIconRef, "TISPropertyIconRef");
CK_CONST(kTISPropertyInputModeID, "TSMInputSourcePropertyInputMode");
CK_CONST(kTISPropertyInputSourceCategory, "TISPropertyInputSourceCategory");
CK_CONST(kTISPropertyInputSourceID, "TISPropertyInputSourceID");
CK_CONST(kTISPropertyInputSourceIsASCIICapable, "TISPropertyInputSourceIsASCIICapable");
CK_CONST(kTISPropertyInputSourceIsEnableCapable, "TISPropertyInputSourceIsEnableCapable");
CK_CONST(kTISPropertyInputSourceIsEnabled, "TSMInputSourcePropertyIsEnabled");
CK_CONST(kTISPropertyInputSourceIsSelectCapable, "TISPropertyInputSourceIsSelectCapable");
CK_CONST(kTISPropertyInputSourceIsSelected, "TSMInputSourcePropertyIsSelected");
CK_CONST(kTISPropertyInputSourceLanguages, "TISPropertyInputSourceLanguages");
CK_CONST(kTISPropertyInputSourceType, "TISPropertyInputSourceType");
CK_CONST(kTISPropertyLocalizedName, "TSMInputSourcePropertyLocalizedName");
CK_CONST(kTISPropertyUnicodeKeyLayoutData, "TISPropertyUnicodeKeyLayoutData");
CK_CONST(kTISCategoryInkInputSource, "TISCategoryInkInputSource");
CK_CONST(kTISCategoryKeyboardInputSource, "TISCategoryKeyboardInputSource");
CK_CONST(kTISCategoryPaletteInputSource, "TISCategoryPaletteInputSource");
CK_CONST(kTISTypeCharacterPalette, "TISTypeCharacterPalette");
CK_CONST(kTISTypeInk, "TISTypeInk");
CK_CONST(kTISTypeKeyboardInputMethodModeEnabled, "TISTypeKeyboardInputMethodModeEnabled");
CK_CONST(kTISTypeKeyboardInputMethodWithoutModes, "TISTypeKeyboardInputMethodWithoutModes");
CK_CONST(kTISTypeKeyboardInputMode, "TISTypeKeyboardInputMode");
CK_CONST(kTISTypeKeyboardLayout, "TISTypeKeyboardLayout");
CK_CONST(kTISTypeKeyboardViewer, "TISTypeKeyboardViewer");
CK_CONST(kTISNotifyEnabledKeyboardInputSourcesChanged, "com.apple.Carbon.TISNotifyEnabledKeyboardInputSourcesChanged");
CK_CONST(kTISNotifySelectedKeyboardInputSourceChanged, "com.apple.Carbon.TISNotifySelectedKeyboardInputSourceChanged");
CK_STR(ck_id, "com.apple.keylayout.US");
CK_STR(ck_name, "U.S.");
CK_STR(ck_bundle, "com.apple.keyboardlayout.all");
CK_STR(ck_lang, "en");

/* kTISPropertyUnicodeKeyLayoutData ist ein CFData mit einem Platzhalter statt Apples 'uchr'-Tabelle; UCKeyTranslate unten wertet ihn nicht aus,
 * sondern nimmt immer die US-Belegung (ANSI). Logic Pro baut damit seine Tabelle Tastencode -> Zeichen; mit NULL warf das eine Ausnahme. */
static const char ck_uchr_tag[] = "clokeos-uchr-us";
static const void *ck_source;
static void ck_source_init(void) {
  const void *(*dict)(const void *, const void **, const void **, long, const void *, const void *) = dlsym(RTLD_DEFAULT, "CFDictionaryCreate");
  const void *(*data)(const void *, const void *, long) = dlsym(RTLD_DEFAULT, "CFDataCreate");
  const void *(*array)(const void *, const void **, long, const void *) = dlsym(RTLD_DEFAULT, "CFArrayCreate");
  const void **yes = dlsym(RTLD_DEFAULT, "kCFBooleanTrue");
  if (!dict || !data || !array || !yes) return;
  const void *lang = &ck_lang;
  const void *kv[][2] = {
    { kTISPropertyInputSourceID, &ck_id }, { kTISPropertyLocalizedName, &ck_name }, { kTISPropertyBundleID, &ck_bundle },
    { kTISPropertyInputSourceCategory, kTISCategoryKeyboardInputSource }, { kTISPropertyInputSourceType, kTISTypeKeyboardLayout },
    { kTISPropertyInputSourceIsASCIICapable, *yes }, { kTISPropertyInputSourceIsSelected, *yes }, { kTISPropertyInputSourceIsEnabled, *yes },
    { kTISPropertyInputSourceIsSelectCapable, *yes }, { kTISPropertyInputSourceIsEnableCapable, *yes },
    { kTISPropertyInputSourceLanguages, array(0, &lang, 1, dlsym(RTLD_DEFAULT, "kCFTypeArrayCallBacks")) },
    { kTISPropertyUnicodeKeyLayoutData, data(0, ck_uchr_tag, sizeof ck_uchr_tag) },
  };
  enum { N = sizeof kv / sizeof *kv };
  const void *k[N], *v[N];
  for (int i = 0; i < N; i++) k[i] = kv[i][0], v[i] = kv[i][1];
  ck_source = dict(0, k, v, N, dlsym(RTLD_DEFAULT, "kCFTypeDictionaryKeyCallBacks"), dlsym(RTLD_DEFAULT, "kCFTypeDictionaryValueCallBacks"));
}
static const void *ck_source_copy(void) {
  static pthread_once_t once = PTHREAD_ONCE_INIT;
  pthread_once(&once, ck_source_init);
  const void *(*retain)(const void *) = dlsym(RTLD_DEFAULT, "CFRetain");
  return ck_source && retain ? retain(ck_source) : 0;
}
const void *TISCopyCurrentKeyboardInputSource(void) { return ck_source_copy(); }
const void *TISCopyCurrentKeyboardLayoutInputSource(void) { return ck_source_copy(); }
const void *TISCopyCurrentASCIICapableKeyboardInputSource(void) { return ck_source_copy(); }
const void *TISCopyCurrentASCIICapableKeyboardLayoutInputSource(void) { return ck_source_copy(); }
const void *TISCopyInputSourceForLanguage(const void *lang) { (void)lang; return ck_source_copy(); }
const void *TISCopyInputMethodKeyboardLayoutOverride(void) { return 0; }
const void *TISGetInputSourceProperty(const void *source, const void *key) {
  const void *(*get)(const void *, const void *) = dlsym(RTLD_DEFAULT, "CFDictionaryGetValue");
  return source && key && get ? get(source, key) : 0;
}
/* Liste: unsere eine Quelle, wenn alle verlangten Eigenschaften passen */
const void *TISCreateInputSourceList(const void *want, unsigned char all) {
  (void)all;
  const void *(*array)(const void *, const void **, long, const void *) = dlsym(RTLD_DEFAULT, "CFArrayCreate");
  long (*count)(const void *) = dlsym(RTLD_DEFAULT, "CFDictionaryGetCount");
  void (*pairs)(const void *, const void **, const void **) = dlsym(RTLD_DEFAULT, "CFDictionaryGetKeysAndValues");
  unsigned char (*equal)(const void *, const void *) = dlsym(RTLD_DEFAULT, "CFEqual");
  void (*release)(const void *) = dlsym(RTLD_DEFAULT, "CFRelease");
  const void *src = ck_source_copy(), *list;
  if (!src || !array || !count || !pairs || !equal || !release) return 0;
  long n = want ? count(want) : 0, fits = 1;
  const void *k[n + 1], *v[n + 1];
  if (n) pairs(want, k, v);
  for (long i = 0; i < n; i++) {
    const void *have = TISGetInputSourceProperty(src, k[i]);
    if (!have || !equal(have, v[i])) fits = 0;
  }
  list = array(0, &src, fits, dlsym(RTLD_DEFAULT, "kCFTypeArrayCallBacks"));
  release(src);
  return list;
}
const void *TISCreateASCIICapableInputSourceList(void) { return TISCreateInputSourceList(0, 0); }
int32_t TISSelectInputSource(const void *s) { (void)s; return 0; }
int32_t TISEnableInputSource(const void *s) { (void)s; return 0; }
int32_t TISDisableInputSource(const void *s) { (void)s; return -50; }     /* paramErr: die einzige Quelle bleibt an */
int32_t TISDeselectInputSource(const void *s) { (void)s; return -50; }
unsigned char LMGetKbdType(void) { return 40; }   /* ANSI */

/* US-Belegung: je Tastencode (0…127) das Zeichen ohne und mit Umschalt; Funktionstasten mit Apples Steuerzeichen (F-Tasten 0x10) */
static const unsigned short ck_us[128][2] = {
  [0] = {'a', 'A'}, [1] = {'s', 'S'}, [2] = {'d', 'D'}, [3] = {'f', 'F'}, [4] = {'h', 'H'}, [5] = {'g', 'G'}, [6] = {'z', 'Z'}, [7] = {'x', 'X'},
  [8] = {'c', 'C'}, [9] = {'v', 'V'}, [10] = {0xa7, 0xb1}, [11] = {'b', 'B'}, [12] = {'q', 'Q'}, [13] = {'w', 'W'}, [14] = {'e', 'E'},
  [15] = {'r', 'R'}, [16] = {'y', 'Y'}, [17] = {'t', 'T'}, [18] = {'1', '!'}, [19] = {'2', '@'}, [20] = {'3', '#'}, [21] = {'4', '$'},
  [22] = {'6', '^'}, [23] = {'5', '%'}, [24] = {'=', '+'}, [25] = {'9', '('}, [26] = {'7', '&'}, [27] = {'-', '_'}, [28] = {'8', '*'},
  [29] = {'0', ')'}, [30] = {']', '}'}, [31] = {'o', 'O'}, [32] = {'u', 'U'}, [33] = {'[', '{'}, [34] = {'i', 'I'}, [35] = {'p', 'P'},
  [36] = {'\r', '\r'}, [37] = {'l', 'L'}, [38] = {'j', 'J'}, [39] = {'\'', '"'}, [40] = {'k', 'K'}, [41] = {';', ':'}, [42] = {'\\', '|'},
  [43] = {',', '<'}, [44] = {'/', '?'}, [45] = {'n', 'N'}, [46] = {'m', 'M'}, [47] = {'.', '>'}, [48] = {'\t', '\t'}, [49] = {' ', ' '},
  [50] = {'`', '~'}, [51] = {8, 8}, [52] = {3, 3}, [53] = {27, 27}, [65] = {'.', '.'}, [67] = {'*', '*'}, [69] = {'+', '+'}, [71] = {27, 27},
  [75] = {'/', '/'}, [76] = {3, 3}, [78] = {'-', '-'}, [81] = {'=', '='}, [82] = {'0', '0'}, [83] = {'1', '1'}, [84] = {'2', '2'},
  [85] = {'3', '3'}, [86] = {'4', '4'}, [87] = {'5', '5'}, [88] = {'6', '6'}, [89] = {'7', '7'}, [91] = {'8', '8'}, [92] = {'9', '9'},
  [64] = {16, 16}, [79] = {16, 16}, [80] = {16, 16}, [90] = {16, 16}, [96] = {16, 16}, [97] = {16, 16}, [98] = {16, 16}, [99] = {16, 16},
  [100] = {16, 16}, [101] = {16, 16}, [103] = {16, 16}, [105] = {16, 16}, [106] = {16, 16}, [107] = {16, 16}, [109] = {16, 16},
  [111] = {16, 16}, [113] = {16, 16}, [114] = {5, 5}, [115] = {1, 1}, [116] = {11, 11}, [117] = {127, 127}, [118] = {16, 16},
  [119] = {4, 4}, [120] = {16, 16}, [121] = {12, 12}, [122] = {16, 16}, [123] = {28, 28}, [124] = {29, 29}, [125] = {31, 31}, [126] = {30, 30},
};
/* modifierKeyState = (Modifier >> 8) & 0xff: 0x02 Umschalt, 0x04 Feststell, 0x10 Control; Wahl (0x08) ändert hier nichts */
int32_t UCKeyTranslate(const void *layout, uint16_t code, uint16_t action, uint32_t mods, uint32_t kbdType, uint32_t options,
                       uint32_t *deadKeyState, unsigned long maxLen, unsigned long *actualLen, uint16_t *out) {
  (void)layout; (void)kbdType; (void)options;
  if (deadKeyState) *deadKeyState = 0;
  if (actualLen) *actualLen = 0;
  if (action == 1) return 0;   /* kUCKeyActionUp: kein Zeichen */
  uint16_t c = code < 128 ? ck_us[code][(mods & 0x02) ? 1 : 0] : 0;
  if ((mods & 0x04) && c >= 'a' && c <= 'z') c -= 32;
  if ((mods & 0x10) && ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z'))) c &= 0x1f;
  if (c && maxLen > 0 && out) { out[0] = c; if (actualLen) *actualLen = 1; }
  return 0;
}

/* Time Manager (CoreServices, Carbon): InsTime/InsXTime/PrimeTime/RmvTime. Logic Pro treibt damit seinen Sequenzer
 * ("SeqTimer", "SeqTimer 2"): ohne laufende Aufgaben ruft es nach PrepareForStart nie MDCA::Start, die Wiedergabe beginnt nicht.
 * TMTask ist wie bei Apple auf 2 Bytes gepackt (tmAddr bei 0xa, tmCount 0x12, tmWakeUp 0x1a, tmReserved 0x22).
 * Jede installierte Aufgabe bekommt einen eigenen Faden; PrimeTime(t, n) feuert einmal nach n ms (n > 0) bzw. -n µs (n < 0),
 * bei InsXTime-Aufgaben ohne Drift relativ zur vorigen Frist. Der Rückruf läuft auf dem Faden der Aufgabe und darf PrimeTime/RmvTime rufen. */
#include <pthread.h>
#include <string.h>
#include <stdio.h>
#include <time.h>
#pragma pack(push, 2)
typedef struct TMTask { void *qLink; short qType; void (*tmAddr)(struct TMTask *); long tmCount, tmWakeUp, tmReserved; } TMTask;
#pragma pack(pop)
enum { kTMTaskActive = 0x8000, kTMTaskExtended = 0x4000, TM_MAX = 32 };
typedef struct { TMTask *t; pthread_t th; pthread_cond_t c; uint64_t deadline, last; int armed, quit, extended, alive; } tm_entry;
static pthread_mutex_t tm_lk = PTHREAD_MUTEX_INITIALIZER;
static tm_entry tm_tab[TM_MAX];
static mach_timebase_info_data_t tm_tb;
static uint64_t tm_ns2abs(uint64_t ns) { return ns * tm_tb.denom / tm_tb.numer; }
static uint64_t tm_abs2ns(uint64_t a) { return a * tm_tb.numer / tm_tb.denom; }
static tm_entry *tm_find(TMTask *t) { for (int i = 0; i < TM_MAX; i++) if (tm_tab[i].t == t && !tm_tab[i].quit) return &tm_tab[i]; return NULL; }
static void *tm_thread(void *arg) {
  tm_entry *e = arg;
  pthread_mutex_lock(&tm_lk);
  while (!e->quit) {
    if (!e->armed) { pthread_cond_wait(&e->c, &tm_lk); continue; }
    uint64_t now = mach_absolute_time();
    if (now < e->deadline) {
      uint64_t ns = tm_abs2ns(e->deadline - now);
      struct timespec ts = { (time_t)(ns / 1000000000ull), (long)(ns % 1000000000ull) };
      pthread_cond_timedwait_relative_np(&e->c, &tm_lk, &ts);
      continue;
    }
    e->armed = 0; e->last = e->deadline;
    TMTask *t = e->t; t->qType &= ~kTMTaskActive;
    pthread_mutex_unlock(&tm_lk);
    if (t->tmAddr) t->tmAddr(t);
    pthread_mutex_lock(&tm_lk);
  }
  e->alive = 0;   /* erst jetzt darf der Eintrag neu vergeben werden */
  pthread_mutex_unlock(&tm_lk);
  return NULL;
}
static short tm_install(TMTask *t, int extended) {
  if (!t) return -50;   /* paramErr */
  if (!tm_tb.denom) mach_timebase_info(&tm_tb);
  pthread_mutex_lock(&tm_lk);
  tm_entry *e = tm_find(t);
  if (!e) for (int i = 0; i < TM_MAX && !e; i++) if (!tm_tab[i].t && !tm_tab[i].alive) e = &tm_tab[i];
  if (!e) { pthread_mutex_unlock(&tm_lk); return -108; }   /* memFullErr */
  if (!e->t) {
    memset(e, 0, sizeof *e); e->t = t; e->alive = 1; pthread_cond_init(&e->c, NULL);
    pthread_attr_t a; pthread_attr_init(&a); pthread_attr_setdetachstate(&a, PTHREAD_CREATE_DETACHED);
    pthread_create(&e->th, &a, tm_thread, e); pthread_attr_destroy(&a);
  }
  e->extended = extended; e->armed = 0; e->last = 0;
  t->qType = (short)(extended ? kTMTaskExtended : 0); t->tmWakeUp = 0;
  pthread_mutex_unlock(&tm_lk);
  return 0;
}
short InsTime(TMTask *t) { if (getenv("CLOKE_TM_TRACE")) fprintf(stderr, "[TimeMgr] InsTime %p\n", (void *)t); return tm_install(t, 0); }
short InsXTime(TMTask *t) { if (getenv("CLOKE_TM_TRACE")) fprintf(stderr, "[TimeMgr] InsXTime %p\n", (void *)t); return tm_install(t, 1); }
/* CLOKE_TM_TRACE=1: die ersten 40 PrimeTime-Aufrufe je Prozess (Aufgabe, count, tmWakeUp vorher) auf stderr */
static int tm_trace_n = -1;
short PrimeTime(TMTask *t, long count) {
  if (tm_trace_n < 0) tm_trace_n = getenv("CLOKE_TM_TRACE") ? 0 : 1 << 30;
  if (tm_trace_n < 40) { tm_trace_n++; fprintf(stderr, "[TimeMgr] PrimeTime %p count %ld qType %#x wakeUp %ld t=%llu\n", (void *)t, count, (unsigned)(unsigned short)t->qType, t->tmWakeUp, (unsigned long long)tm_abs2ns(mach_absolute_time()) / 1000); }
  pthread_mutex_lock(&tm_lk);
  tm_entry *e = tm_find(t);
  if (!e) { pthread_mutex_unlock(&tm_lk); return -50; }
  uint64_t delay = tm_ns2abs(count >= 0 ? (uint64_t)count * 1000000ull : (uint64_t)(-count) * 1000ull);
  uint64_t now = mach_absolute_time();
  /* erweiterte Aufgabe, schon einmal gelaufen: Frist ab der vorigen Frist (kein Aufsummieren der Verspätung) */
  uint64_t base = (e->extended && e->last && t->tmWakeUp) ? e->last : now;
  e->deadline = base + delay; e->armed = 1;
  t->tmWakeUp = (long)(e->deadline ? e->deadline : 1); t->qType |= kTMTaskActive;
  pthread_cond_signal(&e->c);
  pthread_mutex_unlock(&tm_lk);
  return 0;
}
short RmvTime(TMTask *t) {
  pthread_mutex_lock(&tm_lk);
  tm_entry *e = tm_find(t);
  if (e) {
    long left = 0;   /* Restzeit in tmCount: negativ in µs */
    if (e->armed) { uint64_t now = mach_absolute_time(); if (e->deadline > now) left = -(long)(tm_abs2ns(e->deadline - now) / 1000); }
    t->tmCount = left; t->qType &= ~kTMTaskActive;
    e->armed = 0; e->quit = 1; e->t = NULL;   /* der Faden endet; der Eintrag ist danach wieder frei */
    pthread_cond_signal(&e->c);
  }
  pthread_mutex_unlock(&tm_lk);
  return 0;
}

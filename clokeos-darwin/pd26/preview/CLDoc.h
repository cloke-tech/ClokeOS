// CLDoc.h - ClokeOS: ein Dokument (PDF, Buch, Office-Datei, Schrift …), das clokeos-pdf in einem eigenen Prozess offen hält (ohne ARC)
//
// Aufträge gehen der Reihe nach an den Prozess, die Antworten kommen auf dem Hauptfaden zurück. Befehle: clsession.c
#import <AppKit/AppKit.h>
#include <pthread.h>
#include "clpipe.h"

typedef enum { CLDocOpening, CLDocReady, CLDocLocked, CLDocFailed } CLDocState;

@class CLDocTile;
@protocol CLDocClient                   // wer Bilder von Seiten bestellt
- (void)tileDrawn:(CLDocTile *)tile;
@end

@interface CLDocTile : NSObject {       // ein Stück einer Seite
@public
    id<CLDocClient> client;             // nicht behalten; meldet sich vor seinem Ende mit want:nil ab
    int page, w, h;                     // so groß ist die ganze Seite in Bildpunkten
    int x, y, tw, th;                   // der Ausschnitt darin
    int version;                        // Stand der Seite, von dem das Bild ist
    CGImageRef image;
}
@end

@interface CLDoc : NSObject {
    NSString *_path;
    cl_pipe _pipe;
    pthread_mutex_t _lock;
    pthread_cond_t _wake;
    NSMutableArray *_asks, *_wanted;
    BOOL _closed, _pdf;
    CLDocState _state;
    NSArray *_sizes;
    CFMutableSetRef _clients;           // wer angemeldet ist; nur auf dem Hauptfaden
}
@property (nonatomic, copy) void (^changed)(void);              // Zustand oder Seiten sind anders
- (instancetype)initWithPath:(NSString *)path;
- (NSString *)path;
- (CLDocState)state;
- (BOOL)isPDF;
- (int)pages;
- (NSSize)sizeOfPage:(int)page;
- (void)unlock:(NSString *)password;
// CLDocTile ohne Bild, das Wichtigste zuerst; ersetzt alles, was dieser Kunde bestellt hat und noch nicht dran war
- (void)want:(NSArray *)tiles for:(id<CLDocClient>)client first:(BOOL)first;
// fields: Befehl und Felder; lines: die Antwort ohne die Zählzeile, leer bei "error", nil: der Prozess ist weg
- (void)ask:(NSArray *)fields done:(void (^)(NSArray *lines, NSString *answer))done;
- (void)reloadPages;
// eine Seite am Stück als Bildpunkte (BGRA, gehören danach dem Empfänger), NULL: ging nicht; clear: ohne weißes Papier darunter
- (void)drawPage:(int)page width:(int)w height:(int)h clear:(BOOL)clear done:(void (^)(uint8_t *px))done;
- (void)close;                          // danach meldet sich nichts mehr
@end

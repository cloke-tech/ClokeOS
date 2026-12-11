/* Klassen, die Swift-Dispatch-Code als ObjC-Klassen anspricht; PureDarwins libdispatch hat keine (nur Platzhalter) */
#import <Foundation/Foundation.h>   /* NSObject als Oberklasse; die Klasse selbst liefert zur Laufzeit Darlings Foundation */
#ifndef CLOKE_PD_DISPATCH   /* PureDarwin 26.5: dessen libdispatch hat die Klassen selbst (sonst doppelt) */
#define C(n) @interface n : NSObject @end @implementation n @end
C(OS_dispatch_data) C(OS_dispatch_group) C(OS_dispatch_queue) C(OS_dispatch_source)
#endif

/* Helfer für overlay/Bridging.swift: NSURL-Aufrufe mit NSURLResourceKey-Feldern, ohne die Schlüsseltypen in Swift benennen zu müssen */
#import <Foundation/Foundation.h>
NSDictionary *clk_url_resource_values(NSURL *url, NSArray *keys, NSError **err) { return [url resourceValuesForKeys:keys error:err]; }
BOOL clk_url_set_resource_values(NSURL *url, NSDictionary *values, NSError **err) { return [url setResourceValues:values error:err]; }
NSData *clk_url_bookmark(NSURL *url, NSUInteger options, NSArray *keys, NSURL *relative, NSError **err) {
  return [url bookmarkDataWithOptions:options includingResourceValuesForKeys:keys relativeToURL:relative error:err];
}
NSDirectoryEnumerator *clk_fm_enumerator(NSFileManager *fm, NSURL *url, NSArray *keys, NSUInteger options, BOOL (^handler)(NSURL *, NSError *)) {
  return [fm enumeratorAtURL:url includingPropertiesForKeys:keys options:options errorHandler:handler];
}

/* CharacterSet.urlHostAllowed usw.: Apples CF hat diese Funktionen, Darlings nicht; Darlings Foundation hat die NSCharacterSet-Methoden
 * (macapps/fndurlcomponents.m) */
#define URLSET(n) CFCharacterSetRef _CFURLComponentsGetURL##n##AllowedCharacterSet(void) { return (CFCharacterSetRef)[NSCharacterSet URL##n##AllowedCharacterSet]; }
URLSET(User) URLSET(Password) URLSET(Host) URLSET(Path) URLSET(Query) URLSET(Fragment)

/* NSMutableURLRequest für URLRequest._bridgeToObjectiveC (overlay/Bridging.swift): Darlings Foundation hat nur ein knappes NSURLRequest (URL)
 * und keine veränderliche Klasse. Hier nur, was die Brücke setzt und liest. */
@implementation NSMutableURLRequest {
  NSString *_clkMethod; NSDictionary *_clkHeaders; NSData *_clkBody; NSURLRequestCachePolicy _clkPolicy; NSTimeInterval _clkTimeout;
}
- (instancetype)initWithURL:(NSURL *)u cachePolicy:(NSURLRequestCachePolicy)p timeoutInterval:(NSTimeInterval)t {
  if ((self = [self initWithURL:u])) { _clkPolicy = p; _clkTimeout = t; }
  return self;
}
- (void)dealloc { [_clkMethod release]; [_clkHeaders release]; [_clkBody release]; [super dealloc]; }
- (NSURL *)URL { return [super URL]; }
- (NSURLRequestCachePolicy)cachePolicy { return _clkPolicy; }
- (NSTimeInterval)timeoutInterval { return _clkTimeout ? _clkTimeout : 60.0; }
- (NSString *)HTTPMethod { return _clkMethod ? _clkMethod : @"GET"; }
- (void)setHTTPMethod:(NSString *)m { [_clkMethod release]; _clkMethod = [m copy]; }
- (NSDictionary *)allHTTPHeaderFields { return _clkHeaders; }
- (void)setAllHTTPHeaderFields:(NSDictionary *)h { [_clkHeaders release]; _clkHeaders = [h copy]; }
- (NSData *)HTTPBody { return _clkBody; }
- (void)setHTTPBody:(NSData *)b { [_clkBody release]; _clkBody = [b copy]; }
@end

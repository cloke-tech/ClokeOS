// CoreLocation für ClokeOS: Werte und Rechnungen sind echt, eine Ortungsquelle gibt es nicht. Der Manager meldet deshalb "nicht erlaubt",
// statt Orte zu erfinden.
#import <CoreLocation/CoreLocation.h>
#include <math.h>
NSErrorDomain const kCLErrorDomain = @"kCLErrorDomain";
const CLLocationDistance CLLocationDistanceMax = DBL_MAX, kCLDistanceFilterNone = -1; const NSTimeInterval CLTimeIntervalMax = DBL_MAX;
const CLLocationAccuracy kCLLocationAccuracyBestForNavigation = -2, kCLLocationAccuracyBest = -1, kCLLocationAccuracyNearestTenMeters = 10, kCLLocationAccuracyHundredMeters = 100,
    kCLLocationAccuracyKilometer = 1000, kCLLocationAccuracyThreeKilometers = 3000, kCLLocationAccuracyReduced = 6380000;
const CLLocationCoordinate2D kCLLocationCoordinate2DInvalid = { -180, -180 };
BOOL CLLocationCoordinate2DIsValid(CLLocationCoordinate2D c) { return fabs(c.latitude) <= 90 && fabs(c.longitude) <= 180; }
CLLocationCoordinate2D CLLocationCoordinate2DMake(CLLocationDegrees a, CLLocationDegrees b) { return (CLLocationCoordinate2D){ a, b }; }

@implementation CLLocation { CLLocationCoordinate2D _c; double _alt, _h, _v, _course, _speed; NSDate *_t; }
@synthesize coordinate = _c, altitude = _alt, horizontalAccuracy = _h, verticalAccuracy = _v, course = _course, speed = _speed, timestamp = _t;
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithLatitude:(double)a longitude:(double)b { return [self initWithCoordinate:(CLLocationCoordinate2D){ a, b } altitude:0 horizontalAccuracy:0 verticalAccuracy:-1 timestamp:[NSDate date]]; }
- (instancetype)initWithCoordinate:(CLLocationCoordinate2D)c altitude:(double)a horizontalAccuracy:(double)h verticalAccuracy:(double)v timestamp:(NSDate *)t { return [self initWithCoordinate:c altitude:a horizontalAccuracy:h verticalAccuracy:v course:-1 speed:-1 timestamp:t]; }
- (instancetype)initWithCoordinate:(CLLocationCoordinate2D)c altitude:(double)a horizontalAccuracy:(double)h verticalAccuracy:(double)v course:(double)k speed:(double)s timestamp:(NSDate *)t {
    if ((self = [super init])) { _c = c; _alt = a; _h = h; _v = v; _course = k; _speed = s; _t = [t copy]; } return self;
}
- (instancetype)initWithCoder:(NSCoder *)d {
    return [self initWithCoordinate:(CLLocationCoordinate2D){ [d decodeDoubleForKey:@"lat"], [d decodeDoubleForKey:@"lon"] } altitude:[d decodeDoubleForKey:@"alt"] horizontalAccuracy:[d decodeDoubleForKey:@"h"]
        verticalAccuracy:[d decodeDoubleForKey:@"v"] course:[d decodeDoubleForKey:@"course"] speed:[d decodeDoubleForKey:@"speed"] timestamp:[NSDate dateWithTimeIntervalSinceReferenceDate:[d decodeDoubleForKey:@"t"]]];
}
- (void)encodeWithCoder:(NSCoder *)e {
    [e encodeDouble:_c.latitude forKey:@"lat"]; [e encodeDouble:_c.longitude forKey:@"lon"]; [e encodeDouble:_alt forKey:@"alt"]; [e encodeDouble:_h forKey:@"h"]; [e encodeDouble:_v forKey:@"v"];
    [e encodeDouble:_course forKey:@"course"]; [e encodeDouble:_speed forKey:@"speed"]; [e encodeDouble:_t.timeIntervalSinceReferenceDate forKey:@"t"];
}
- (id)copyWithZone:(NSZone *)z { return self; }
- (double)ellipsoidalAltitude { return _alt; } - (double)courseAccuracy { return -1; } - (double)speedAccuracy { return -1; } - (CLFloor *)floor { return nil; }
- (CLLocationDistance)distanceFromLocation:(const CLLocation *)o {      // Großkreis auf der Kugel mit mittlerem Erdradius
    double r = M_PI / 180, a = _c.latitude * r, b = o.coordinate.latitude * r, x = sin((b - a) / 2), y = sin((o.coordinate.longitude - _c.longitude) * r / 2), q = x * x + cos(a) * cos(b) * y * y;
    return 2 * 6371008.8 * asin(fmin(1, sqrt(q)));
}
- (NSString *)description { return [NSString stringWithFormat:@"<%+.8f,%+.8f> +/- %.2fm @ %@", _c.latitude, _c.longitude, _h, _t]; }
@end

@implementation CLLocationManager
@synthesize delegate = _delegate, desiredAccuracy = _acc, distanceFilter = _filter, activityType = _activity, pausesLocationUpdatesAutomatically = _pauses, allowsBackgroundLocationUpdates = _bg, showsBackgroundLocationIndicator = _ind;
+ (BOOL)locationServicesEnabled { return NO; } + (BOOL)headingAvailable { return NO; } + (BOOL)significantLocationChangeMonitoringAvailable { return NO; }
+ (BOOL)isMonitoringAvailableForClass:(Class)c { return NO; } + (BOOL)isRangingAvailable { return NO; } + (CLAuthorizationStatus)authorizationStatus { return kCLAuthorizationStatusDenied; }
- (instancetype)init { if ((self = [super init])) { _acc = kCLLocationAccuracyBest; _filter = kCLDistanceFilterNone; _pauses = YES; } return self; }
- (void)setDelegate:(id<CLLocationManagerDelegate>)d { _delegate = d; [self ukStatus]; }
- (CLAuthorizationStatus)authorizationStatus { return kCLAuthorizationStatusDenied; } - (CLAccuracyAuthorization)accuracyAuthorization { return CLAccuracyAuthorizationReducedAccuracy; }
- (void)ukStatus {
    dispatch_async(dispatch_get_main_queue(), ^{ id<CLLocationManagerDelegate> d = self->_delegate;
        if ([d respondsToSelector:@selector(locationManagerDidChangeAuthorization:)]) [d locationManagerDidChangeAuthorization:self];
        else if ([d respondsToSelector:@selector(locationManager:didChangeAuthorizationStatus:)]) [d locationManager:self didChangeAuthorizationStatus:kCLAuthorizationStatusDenied]; });
}
- (void)requestWhenInUseAuthorization {} - (void)requestAlwaysAuthorization {}
- (void)requestLocation {
    dispatch_async(dispatch_get_main_queue(), ^{ id<CLLocationManagerDelegate> d = self->_delegate;
        if ([d respondsToSelector:@selector(locationManager:didFailWithError:)]) [d locationManager:self didFailWithError:[NSError errorWithDomain:kCLErrorDomain code:kCLErrorDenied userInfo:nil]]; });
}
- (void)startUpdatingLocation { [self requestLocation]; } - (void)stopUpdatingLocation {} - (CLLocation *)location { return nil; }
- (void)startMonitoringSignificantLocationChanges { [self requestLocation]; } - (void)stopMonitoringSignificantLocationChanges {}
- (void)startUpdatingHeading {} - (void)stopUpdatingHeading {} - (CLHeading *)heading { return nil; }
- (void)startMonitoringForRegion:(CLRegion *)r {} - (void)stopMonitoringForRegion:(CLRegion *)r {} - (NSSet *)monitoredRegions { return [NSSet set]; }
- (void)startMonitoringVisits {} - (void)stopMonitoringVisits {}
@end

@implementation CLPlacemark - (id)copyWithZone:(NSZone *)z { return self; } @end
@implementation CLGeocoder - (BOOL)isGeocoding { return NO; } - (void)cancelGeocode {}
static void none(CLGeocodeCompletionHandler h) { dispatch_async(dispatch_get_main_queue(), ^{ h(nil, [NSError errorWithDomain:kCLErrorDomain code:kCLErrorNetwork userInfo:nil]); }); }
- (void)reverseGeocodeLocation:(CLLocation *)l completionHandler:(CLGeocodeCompletionHandler)h { none(h); }
- (void)reverseGeocodeLocation:(CLLocation *)l preferredLocale:(NSLocale *)o completionHandler:(CLGeocodeCompletionHandler)h { none(h); }
- (void)geocodeAddressString:(NSString *)s completionHandler:(CLGeocodeCompletionHandler)h { none(h); }
@end

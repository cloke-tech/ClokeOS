// Contacts für ClokeOS: nur Postanschriften und ihre Schreibweise (kein Adressbuch)
#import <Contacts/Contacts.h>
@implementation CNPostalAddress { @public NSString *_f[8]; }
+ (BOOL)supportsSecureCoding { return YES; } - (void)encodeWithCoder:(NSCoder *)c { for (int i = 0; i < 8; i++) [c encodeObject:_f[i] forKey:[NSString stringWithFormat:@"f%d", i]]; }
- (instancetype)init { if ((self = [super init])) for (int i = 0; i < 8; i++) _f[i] = @""; return self; }
- (instancetype)initWithCoder:(NSCoder *)c { if ((self = [self init])) for (int i = 0; i < 8; i++) _f[i] = [c decodeObjectOfClass:NSString.class forKey:[NSString stringWithFormat:@"f%d", i]] ?: @""; return self; }
static id copyTo(CNPostalAddress *a, Class k) { CNPostalAddress *n = [k new]; for (int i = 0; i < 8; i++) n->_f[i] = a->_f[i]; return n; }
- (id)copyWithZone:(NSZone *)z { return copyTo(self, CNPostalAddress.class); } - (id)mutableCopyWithZone:(NSZone *)z { return copyTo(self, CNMutablePostalAddress.class); }
- (NSString *)street { return _f[0]; } - (NSString *)subLocality { return _f[1]; } - (NSString *)city { return _f[2]; } - (NSString *)subAdministrativeArea { return _f[3]; }
- (NSString *)state { return _f[4]; } - (NSString *)postalCode { return _f[5]; } - (NSString *)country { return _f[6]; } - (NSString *)ISOCountryCode { return _f[7]; }
@end
@implementation CNMutablePostalAddress @dynamic street, subLocality, city, subAdministrativeArea, state, postalCode, country, ISOCountryCode;
#define SET(N, I) - (void)set##N:(NSString *)v { _f[I] = [v copy] ?: @""; }
SET(Street, 0) SET(SubLocality, 1) SET(City, 2) SET(SubAdministrativeArea, 3) SET(State, 4) SET(PostalCode, 5) SET(Country, 6) SET(ISOCountryCode, 7)
@end
@implementation CNPostalAddressFormatter @synthesize style = _style;
+ (NSString *)stringFromPostalAddress:(CNPostalAddress *)a style:(CNPostalAddressFormatterStyle)s {
    BOOL us = [a.ISOCountryCode.lowercaseString isEqual:@"us"]; NSMutableArray *l = [NSMutableArray array];
    NSString *o = us ? [NSString stringWithFormat:@"%@ %@ %@", a.city, a.state, a.postalCode] : [NSString stringWithFormat:@"%@ %@", a.postalCode, a.city];
    for (NSString *x in [NSArray arrayWithObjects:a.street, o, a.country, nil]) { NSString *t = [x stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]; if (t.length) [l addObject:t]; }
    return [l componentsJoinedByString:@"\n"];
}
- (NSString *)stringFromPostalAddress:(CNPostalAddress *)a { return [CNPostalAddressFormatter stringFromPostalAddress:a style:_style]; } - (NSString *)stringForObjectValue:(id)o { return [o isKindOfClass:CNPostalAddress.class] ? [self stringFromPostalAddress:o] : nil; }
@end

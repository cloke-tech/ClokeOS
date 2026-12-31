/* Zwischen softlayers.m (Eigenschaften, Malen) und caanim.m (Animationen) */
#import <QuartzCore/CALayer.h>
NSMutableDictionary *ClkProps(id o);                          /* gespeicherte Eigenschaften einer Ebene oder Animation */
id ClkProp(id o, NSString *key);                              /* Wert oder Vorgabe */
void ClkSetProp(id o, NSString *key, id value);
id ClkDefault(Class c, NSString *key);                        /* Vorgabe einer Klasse, nil ohne */
void ClkAddProp(Class c, const char *name, char type);        /* Zugriffsmethoden eintragen, vorhandene ersetzen; type wie add_prop */
void ClkTouched(CALayer *l);                                  /* Ansicht der Ebene neu zeichnen lassen */
NSDictionary *ClkAnimated(CALayer *l);                        /* gerade animierte Werte, nil ohne */
void ClkImplicit(CALayer *l, NSString *key);                  /* vor dem Setzen: Standardübergang */
BOOL ClkLayoutNeeded(CALayer *l);                             /* Anordnen der Unterebenen, siehe caanim.m */
BOOL ClkLayoutBelow(CALayer *l);
void ClkMarkLayout(CALayer *l);
void ClkLayout(CALayer *l);
void ClkResized(CALayer *l);
void ClkSublayersSet(CALayer *l);
CFTypeID CGColorGetTypeID(void);
CFTypeID CGPathGetTypeID(void);
/* transform3d.m; Cocotrons Header kennt sie nicht */
CATransform3D CATransform3DMakeScale(CGFloat x, CGFloat y, CGFloat z);
CATransform3D CATransform3DMakeRotation(CGFloat angle, CGFloat x, CGFloat y, CGFloat z);
CATransform3D CATransform3DMakeTranslation(CGFloat x, CGFloat y, CGFloat z);
CATransform3D CATransform3DConcat(CATransform3D a, CATransform3D b);
bool CATransform3DEqualToTransform(CATransform3D a, CATransform3D b);

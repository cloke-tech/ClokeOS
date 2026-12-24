# ClokeOS: versionForClassName: liefert wie bei Apple die Version der Klasse im Prozess (Schlüsselarchive speichern keine), statt in eine
# Debug-Falle (brk) zu laufen. Logic Pros MACore-Klassen fragen danach beim Laden eines Projekts.
/^- \(NSInteger\)versionForClassName:\(NSString \*\)className$/,/^\}$/{
s/^    DEBUG_BREAK\(\);$/    Class cls = NSClassFromString(className);\n    if (cls != Nil)\n        return [cls version];/
}
# Sicheres Laden (requiresSecureCoding): wie bei Apple genügt eine Unterklasse einer erlaubten Klasse (NSMutableDictionary bei erlaubtem
# NSDictionary, Logics Kanalzug-Einstellungen), und die einfachen Property-List-Typen sind immer erlaubt.
/^#import <Foundation\/NSURL\.h>$/a\
static BOOL ClkClassAllowed(NSSet *allowed, Class c) {\
    if (allowed == nil || [allowed containsObject:c]) return YES;\
    for (Class a in allowed) if ([c isSubclassOfClass:a]) return YES;\
    static NSString *const plain[] = { @"NSString", @"NSNumber", @"NSData", @"NSDate", @"NSArray", @"NSDictionary" };\
    for (int i = 0; i < 6; i++) if ([c isSubclassOfClass:NSClassFromString(plain[i])]) return YES;\
    return NO;\
}
s/!\[allowedClassSet containsObject:class\]/!ClkClassAllowed(allowedClassSet, class)/

# ClokeOS: localTimeZone nahm nur die Umgebungsvariable TZ und stürzte ohne sie mit strlen(NULL) ab (Logic Pro nach dem Bounce beim Schreiben der
# Wellenform-Übersicht). Es gilt die Standardzone, die CFTimeZone aus TZ oder /etc/localtime ermittelt.
/^\+ \(NSTimeZone \*\)localTimeZone$/,/^\}$/c\
+ (NSTimeZone *)localTimeZone\
{\
    return [self defaultTimeZone];\
}
# ClokeOS: Zeitzonen sind unveränderlich, copy gibt sie selbst zurück. Vorher eine Ausnahme "requires a subclass implementation" ([tz copy] in
# NSDatePicker setTimeZone:, Kopien von Kalendern und Formatierern)
/^- \(id\)copyWithZone:\(NSZone \*\)zone$/,/^\}$/c\
- (id)copyWithZone:(NSZone *)zone\
{\
    return [self retain];\
}

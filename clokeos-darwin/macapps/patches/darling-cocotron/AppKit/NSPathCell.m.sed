# kein Platzhaltertext im Nib: ein leerer NSAttributedString statt eines Absturzes mit nil
s/initWithString: string\]/initWithString: string ?: @""]/
# setObjectValue: warf auch nach einer angenommenen URL oder Zeichenkette (es fehlten die return)
/^- \(void\) setObjectValue: \(id<NSCopying>\) valueX/,/^\}/{
s/^    if \(\[\(id\) value isKindOfClass: \[NSURL class\]\]\)/    if (!value || ([(id) value isKindOfClass: [NSString class]] \&\& ![(NSString *) value length])) { [self setURL: nil]; return; }\
    if ([(id) value isKindOfClass: [NSURL class]]) {/
s/^        \[self setURL: \(id\) value\];/&\
        return;\
    }/
s/^    else if \(\[\(id\) value isKindOfClass: \[NSString class\]\]\)/    if ([(id) value isKindOfClass: [NSString class]]) {/
s/^        \[self setURL: \[NSURL fileURLWithPath: \(id\) value\]\];/&\
        return;\
    }/
}

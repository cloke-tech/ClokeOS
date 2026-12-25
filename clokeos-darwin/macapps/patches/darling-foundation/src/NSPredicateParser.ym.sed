# "$x.eigenschaft": der Pfad hängt am linken Ausdruck (Variable, Funktion), statt dessen keyPath zu verlangen (Ausnahme; Logic Pros Klangpaket-Abfrage
# SUBQUERY(items, $items, $items.uniqueID BEGINSWITH …) brach damit die Aktualisierung der Klangbibliothek ab)
/^static NSExpression \*concatKeypathExpressions\(NSExpression \*lhs, NSExpression \*rhs\)$/,/^\}$/{
s/^    NSString \*keyPath;$/    NSString *keyPath;\
    BOOL clkPath = [lhs isKindOfClass:[NSKeyPathExpression class]];\
    if ((clkPath \&\& ![[lhs operand] isKindOfClass:[NSSelfExpression class]]) || (!clkPath \&\& ![lhs isKindOfClass:[NSSelfExpression class]])) {\
        NSString *clkTail = clkPath ? [NSString stringWithFormat:@"%@.%@", [[[lhs arguments] objectAtIndex:0] keyPath], [rhs keyPath]] : [rhs keyPath];\
        NSExpression *clkSpec = [[[NSKeyPathSpecifierExpression alloc] initWithObject:clkTail] autorelease];\
        return [[[NSKeyPathExpression alloc] initWithOperand:(clkPath ? [lhs operand] : lhs) andKeyPath:clkSpec] autorelease];\
    }/
}
# SUBQUERY(sammlung, $x, prädikat) fehlte in der Grammatik. foundation.sh erzeugt daraus mit bison NSPredicateParser.tab.c;
# das neue Token steht zuletzt, damit die Nummern des fertigen Lexers gültig bleiben.
s/^%token <string> IDENTIFIER$/&\
\
%token SUBQUERY/
s/^\| IDENTIFIER LPAREN RPAREN  .*$/&\
| SUBQUERY LPAREN Expression COMMA Variable COMMA Predicate RPAREN { $$ = [NSExpression expressionForSubquery:$3 usingIteratorVariable:$5 predicate:$7]; }/

# nil ist eine Konstante mit Wert nil (nicht NSNull); lowercase()/uppercase() sind erlaubt, now() heißt "now" ohne Doppelpunkt;
# FUNCTION(ziel, 'selektor', argumente…) ruft eine Methode des Ziels
s/^        nullExpression = .*$/        nullExpression = [[NSConstantValueExpression alloc] initWithObject:nil];/
s/@"exp:", @"floor:",/@"exp:", @"lowercase:", @"uppercase:", @"floor:",/
s/^    if \(!\[name hasSuffix:@":"\]\)$/    if ([name isEqualToString:@"now"]) return @selector(now);\
&/
/^static NSFunctionExpression \*binaryFunc\(SEL selector, NSExpression \*lhs, NSExpression \*rhs\)$/i\
static SEL selectorFromIdentifier(NSString *name);\
static NSExpression *clkCall(NSString *name, NSArray *args)\
{\
    if ([name caseInsensitiveCompare:@"FUNCTION"] == NSOrderedSame \&\& [args count] >= 2)\
        return [[[NSFunctionExpression alloc] initWithTarget:[args objectAtIndex:0] selectorName:[[args objectAtIndex:1] constantValue] arguments:[args subarrayWithRange:NSMakeRange(2, [args count] - 2)]] autorelease];\
    return [[[NSFunctionExpression alloc] initWithSelector:selectorFromIdentifier(name) argumentArray:args] autorelease];\
}\

s/^(\| IDENTIFIER LPAREN ExpressionList RPAREN \{ \$\$ = ).*$/\1clkCall($1, $3); }/
s/^    static NSFunctionExpression \*binaryFunc\(.*\);$/&\
    static NSExpression *clkCall(NSString *name, NSArray *args);/

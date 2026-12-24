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

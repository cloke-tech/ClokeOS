# "@count" ohne Punkt ist ein Sammlungsoperator und braucht valueForKeyPath: (valueForKey: fragt jedes Element einzeln)
s/ rangeOfString:@"\."\]\.location == NSNotFound\)$/ rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@".@"]].location == NSNotFound)/
# Hängt der Pfad an einer Variablen oder Funktion ("$x.pfad", "SUBQUERY(…).@count"), ist der Ausdruck für die Außenwelt ein Funktionsaufruf
s/^- \(NSExpression \*\)pathExpression$/- (NSExpressionType)expressionType\
{\
    return [[self operand] isKindOfClass:[NSSelfExpression self]] ? NSKeyPathExpressionType : NSFunctionExpressionType;\
}\
\
&/

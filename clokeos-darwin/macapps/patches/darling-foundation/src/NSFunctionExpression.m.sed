# predicateFormat: rechts stand noch einmal der linke Operand ("n + n" statt "n + 1")
s/^        NSExpression \*right = \[\[self arguments\] objectAtIndex:0\];$/        NSExpression *right = [[self arguments] objectAtIndex:1];/

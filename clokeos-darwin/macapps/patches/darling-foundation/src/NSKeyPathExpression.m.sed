# "@count" ohne Punkt ist ein Sammlungsoperator und braucht valueForKeyPath: (valueForKey: fragt jedes Element einzeln)
s/ rangeOfString:@"\."\]\.location == NSNotFound\)$/ rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@".@"]].location == NSNotFound)/

# Apple zeigt Gleitkommazahlen mit 16 (double) bzw. 7 (float) Stellen: @(0.1) -> "0.1".
# Darling nimmt 17 bzw. 8 Stellen und zeigt "0.10000000000000001".
s/DBL_DIG \+ 2/DBL_DIG + 1/g
s/FLT_DIG \+ 2/FLT_DIG + 1/g

# Vorrat kleiner Zahlen: Darling macht aus jeder Zahl von -1 bis 12 einen SInt32, am Mac behält sie ihre Art (@(0) als NSInteger ist "q").
# Nur noch SInt32 aus dem Vorrat nehmen.
/^\tcase kCFNumberSInt(8|16|64)Type: +\{int(8|16|64)_t +val = .*valToBeCached = /d

# CFNumberGetType auf einem Wahrheitswert: am Mac kCFNumberCharType
s/^CFNumberType CFNumberGetType\(CFNumberRef number\) \{$/&\
    if ((CFTypeRef) number == kCFBooleanTrue || (CFTypeRef) number == kCFBooleanFalse) return kCFNumberCharType;/

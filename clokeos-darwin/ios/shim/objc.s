// libobjc.I.dylib: PureDarwins libobjc plus die Funktionen, die Programme ab iOS 16 zusätzlich erwarten (Aufrufvereinbarung wie objc_retain/objc_release)
.macro rr n
.globl _objc_retain_x\n
_objc_retain_x\n: mov x0, x\n
    b _objc_retain
.globl _objc_release_x\n
_objc_release_x\n: mov x0, x\n
    b _objc_release
.endm
.text
.p2align 2
.irp n, 1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,19,20,21,22,23,24,25,26,27,28
rr \n
.endr
.globl _objc_retain_x0
_objc_retain_x0: b _objc_retain
.globl _objc_release_x0
_objc_release_x0: b _objc_release
// ohne Markierung im Aufrufer legt objc_autoreleaseReturnValue das Objekt in den Pool; dann ist ein normales Behalten richtig
.globl _objc_claimAutoreleasedReturnValue
_objc_claimAutoreleasedReturnValue: b _objc_retainAutoreleasedReturnValue
.subsections_via_symbols

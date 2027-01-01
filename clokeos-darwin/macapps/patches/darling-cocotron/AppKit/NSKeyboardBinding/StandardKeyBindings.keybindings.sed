# ClokeOS: Die Rücktaste liefert wie am Mac 0x7F; ohne Eintrag landete sie als Steuerzeichen im Text
s|^	"0x0008" = "deleteBackward:";.*$|&\
	"0x007F" = "deleteBackward:";\
	"shift,0x007F" = "deleteBackward:";\
	"alt,0x007F" = "deleteWordBackward:";\
	"command,0x007F" = "deleteToBeginningOfParagraph:";|

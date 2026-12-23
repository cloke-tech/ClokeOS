# ClokeOS: opacity ist bei Apple float, nicht CGFloat. Programme übergeben sie in s0; als double gelesen wurde aus 1.0 praktisch 0, die Ebene
# verschwand, und umgekehrt las ein Programm aus unserem 1.0 eine 0.
s/^@property CGFloat opacity;$/@property float opacity;/

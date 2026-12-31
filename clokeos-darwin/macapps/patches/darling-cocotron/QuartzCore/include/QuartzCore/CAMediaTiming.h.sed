# bei Apple float: auf arm64 liegt der Wert sonst im falschen Format im Register
s/^@property CGFloat (repeatCount|speed);$/@property float \1;/

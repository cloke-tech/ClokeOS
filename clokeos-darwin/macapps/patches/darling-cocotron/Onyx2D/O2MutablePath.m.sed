# O2PathAddArc kürzte Anfang und Ende auf 0…2 pi: ein Vollkreis von 0 bis 2 pi ergab gar keinen Pfad. Neu nach dem Verhalten von
# CGPathAddArc (compat-Test arc): In Drehrichtung zählt der ganze Winkel, auch über eine Umdrehung hinaus; liegt das Ende auf der falschen
# Seite, wird es um ganze Umdrehungen dahinter gelegt. Auch ein leerer Bogen setzt den Anfangspunkt.
/^void O2PathAddArc\(O2MutablePathRef self/,/^\}$/c\
void O2PathAddArc(O2MutablePathRef self, const O2AffineTransform *matrix, O2Float x, O2Float y, O2Float radius, O2Float startRadian,\
                  O2Float endRadian, BOOL clockwise)\
{\
    double sweep = clockwise ? startRadian - endRadian : endRadian - startRadian;\
    if (!isfinite(sweep)) return;\
    if (sweep < 0) {\
        sweep = fmod(sweep, M_PI * 2);\
        if (sweep < -1e-9) sweep += M_PI * 2; else sweep = 0;\
    }\
    if (clockwise \&\& startRadian == 0 \&\& endRadian == M_PI * 2) sweep = endRadian;   // so auch bei Apple\
    int n = (int) ceil(MIN(sweep, 1e4) / M_PI_2 - 1e-9), i;\
    double step = n > 0 ? (clockwise ? -sweep : sweep) / n : 0, h = 4.0 / 3 * tan(step / 4), a = startRadian;\
    double px = x + radius * cos(a), py = y + radius * sin(a);\
    if (O2PathIsEmpty(self))\
        O2PathMoveToPoint(self, matrix, px, py);\
    else\
        O2PathAddLineToPoint(self, matrix, px, py);\
    for (i = 0; i < n; i++) {\
        double b = startRadian + step * (i + 1), qx = x + radius * cos(b), qy = y + radius * sin(b);\
        O2PathAddCurveToPoint(self, matrix, px - h * radius * sin(a), py + h * radius * cos(a), qx + h * radius * sin(b), qy - h * radius * cos(b), qx, qy);\
        a = b; px = qx; py = qy;\
    }\
}

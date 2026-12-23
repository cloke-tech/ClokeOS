# ClokeOS: Lage einer Bildmaske für O2Context_builtin.m.sed
s/^id O2ClipPhaseObject\(O2ClipPhase \*self\) \{$/void O2ClipPhaseGetMaskGeometry(O2ClipPhase *self, O2Rect *rect, O2AffineTransform *transform) {\
    *rect = self->_rect;\
    *transform = self->_transform;\
}\
\
&/

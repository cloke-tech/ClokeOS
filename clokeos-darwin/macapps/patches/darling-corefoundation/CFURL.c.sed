# ClokeOS: PureDarwins FSPathMakeRef fragt CFURLGetFSRef nach Zusatzangaben, und CFURLGetFSRef besteht aus FSPathMakeRef: endlose Rekursion.
# Der innere Aufruf desselben Threads meldet deshalb „weiß ich nicht“ (compat-Test pfd).
s/^Boolean CFURLGetFSRef\(CFURLRef urlref, FSRefPtr fsref\)$/static pthread_key_t clkFSRefKey;\
static void clkFSRefKeyInit(void) { pthread_key_create(\&clkFSRefKey, NULL); }\
&/
s/^    rv = FSPathMakeRef_ptr\(\(uint8_t\*\) buf, fsref, NULL\) == 0;$/    static pthread_once_t once = PTHREAD_ONCE_INIT;\
    pthread_once(\&once, clkFSRefKeyInit);\
    if (pthread_getspecific(clkFSRefKey)) rv = false;\
    else {\
        pthread_setspecific(clkFSRefKey, \&once);\
    &\
        pthread_setspecific(clkFSRefKey, NULL);\
    }/

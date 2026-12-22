# ClokeOS: addObserver:/removeObserver: gaben die globale KVO-Sperre nicht zurück, wenn dazwischen eine Ausnahme flog (z. B. "not registered as
# an observer"). NSApp fängt sie ab, das Programm lief weiter, und der nächste fremde Thread in KVO wartete für immer: Logic Pros Hauptthread
# hielt die Sperre und wartete auf _queuelock, ein Arbeiter hielt _queuelock und wartete auf KVO. Jetzt mit @try/@finally.
s/^    \[__NSKeyValueObserverRegisterationLock lock\];$/&\
    @try {/
s/^    \[__NSKeyValueObserverRegisterationLock unlock\];$/    } @catch (id clk_e) {\
        fprintf(stderr, "[clokeos-kvo] Ausnahme in %s: %s\\n", sel_getName(_cmd), [[clk_e description] UTF8String]);\
        @throw;\
    } @finally {\
        [__NSKeyValueObserverRegisterationLock unlock];\
    }/
# Benachrichtigung beim Anmelden läuft ohne Sperre; auch nach einer Ausnahme daraus muss der Aufrufer sie wieder halten
s/^        _NSKeyValueNotifyObserver\(observer, self, nil, keyPath, changeDetails, context, NO\);$/        @try {\
    &\
        } @finally {/
s/^        \[__NSKeyValueObserverRegisterationLock lock\];$/    &\
        }/

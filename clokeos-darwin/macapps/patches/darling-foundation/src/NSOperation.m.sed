# ClokeOS: Jedes addOperation: und jede fertige Operation reihte einen eigenen Lauf von _schedulerRun ein, der alle wartenden Operationen
# unter _queuelock sortiert. Kommen Operationen schneller als sie laufen, wächst das quadratisch, und addOperation: im Hauptthread hängt
# an _queuelock (Logic Pro, Zeitgeber beim Bounce). Ein ausstehender Lauf reicht: Er sieht alles, was vor seinem Beginn dazukam.
/^@interface _NSOperationQueueInternal/,/^@end/s/^    dispatch_queue_t _schedule_queue;/&\
    _Atomic(int) _schedPending;/
/^- \(void\)_queueSchedulerRun/,/^\}/{
s/^    \[self retain\];/    if (__c11_atomic_exchange(\&_internal->_schedPending, 1, __ATOMIC_SEQ_CST)) return;\
&/
s/^        \[self _schedulerRun\];/        __c11_atomic_store(\&_internal->_schedPending, 0, __ATOMIC_SEQ_CST);\
&/
}
# Die letzte Referenz auf eine fertige Operation nicht unter _queuelock freigeben: Ihr dealloc meldet KVO-Beobachter ab (globale Sperre) und
# ruft beliebigen Code des Programms; zusammen mit addOperation: aus einem KVO-Rückruf blockierten sich zwei Threads gegenseitig.
/^- \(void\)_removeFinishedOperation:/,/^\}/{
s/^    pthread_mutex_lock\(&_queuelock\);/    NSOperation *clk_op = [opi->_operation retain];\
&/
s/^    pthread_mutex_unlock\(&_queuelock\);/&\
    [clk_op release];/
}

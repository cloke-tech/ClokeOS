#!/usr/bin/env python3
"""Im Linux-Baum unter tux ausführen: test_locks.py <Datei>. Prüft fcntl-Sperren (POSIX, OFD) und SQLite im WAL-Modus."""
import fcntl,os,struct,sys,errno
p=sys.argv[1]; F='hhqqi4x'; GET,SET,OSET=5,6,37
fl=lambda t,s,l:struct.pack(F,t,0,s,l,0)
def call(fd,c,a):
    try: return struct.unpack(F,fcntl.fcntl(fd,c,a))
    except OSError as e: return errno.errorcode[e.errno]
fd=os.open(p,os.O_RDWR|os.O_CREAT); r=[]
r.append(call(fd,GET,fl(1,10,5))[0]==2); call(fd,SET,fl(1,10,5)); me=os.getpid()
k=os.fork()
if not k:
    f=os.open(p,os.O_RDWR); g=call(f,GET,fl(0,0,0)); x=call(f,SET,fl(1,12,1)); print(g,x,me,flush=True)
    os._exit(not(g==(1,0,10,5,me) and x in('EAGAIN','EACCES')))
r.append(os.waitpid(k,0)[1]==0); call(fd,SET,fl(2,10,5))
f3=os.open(p,os.O_RDWR); a=call(fd,OSET,fl(1,0,1)); b=call(f3,OSET,fl(1,0,1)); print('ofd',a,b); r.append(b=='EAGAIN')
import sqlite3
os.path.exists(p+'.db') and os.unlink(p+'.db')
c=sqlite3.connect(p+'.db'); print(c.execute('pragma journal_mode=wal').fetchone()); c.execute('create table t(a)'); c.executemany('insert into t values(?)',[(i,) for i in range(1000)]); c.commit()
d=sqlite3.connect(p+'.db'); r.append(d.execute('select sum(a) from t').fetchone()[0]==499500)
print('ERGEBNIS',r)

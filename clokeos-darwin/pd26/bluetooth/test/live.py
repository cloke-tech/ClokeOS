# live.py - der simulierte Controller mit Kopfhörern für eine VM: live.py ORDNER [PORT]
# In der VM: pdbluetoothd -H tcp:10.0.2.2:PORT. Bedient wird er über ORDNER/live, Zeile für Zeile Python:
#   echo 'pods.turn(50)' | nc -U ORDNER/live     box.reach = False    pods.press(0x46)    sim.call(pods)    stat(pods)
import asyncio, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from sim import *
O = os.path.abspath(sys.argv[1]); PORT = int(sys.argv[2]) if len(sys.argv) > 2 else 9320

def stat(p):
    return dict(handle=p.handle, enc=p.enc, state=getattr(p, 'state', ''), packets=getattr(p, 'packets', 0), lost=getattr(p, 'lost', 0), volume=getattr(p, 'volume', 0),
                conf=p.conf.hex() if getattr(p, 'conf', None) else '', gap=round(max([b - a for a, b in zip(p.times[-200:], p.times[-199:])] or [0]) * 1000), commands=len(getattr(p, 'commands', [])), paged=p.paged)
def save(p, name): open(os.path.join(O, name), 'wb').write(bytes(p.sbc)); return len(p.sbc)

async def main():
    sim = Sim(PORT); await sim.serve()
    pods = Headphones(sim, 'aa:bb:cc:00:00:01', 'AirPods Pro', 0x2014); box = Headphones(sim, 'aa:bb:cc:00:00:02', 'Living Room', 1, airpods=False, caps=(0x2f, 0xff, 2, 35))
    maxi = Headphones(sim, 'aa:bb:cc:00:00:04', 'AirPods Max', 0x201f); maxi.level = {1: (62, 2)}; phone = Peer(sim, 'aa:bb:cc:00:00:03', 'Some Phone', 0x5a020c, iocap=1)
    pads = Peer(sim, 'aa:bb:cc:00:00:05', 'Car Kit', 0x240408, iocap=1); sim.peers = [pods, box, maxi, phone, pads]; names = dict(globals(), sim=sim, pods=pods, box=box, maxi=maxi, phone=phone, car=pads)
    async def talk(r, w):
        while l := (await r.readline()).decode().strip():
            try:
                try: v = eval(l, names)
                except SyntaxError: exec(l, names); v = 'ok'
                if asyncio.iscoroutine(v): v = await v
            except Exception as e: v = repr(e)
            w.write((str(v) + '\n').encode())
        w.close()
    try: os.unlink(O + '/live')
    except OSError: pass
    os.umask(0o077); await asyncio.start_unix_server(talk, O + '/live'); print('bereit', flush=True)
    seen = 0
    while True:
        await asyncio.sleep(1)
        for f in sim.faults[seen:]: print('Beanstandung:', f, flush=True)
        seen = len(sim.faults)
asyncio.run(main())

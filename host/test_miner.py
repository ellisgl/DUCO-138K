"""Host client against a fake board (pty) and a fake pool (socket)."""
import argparse
import hashlib
import os
import pty
import socket
import struct
import sys
import threading
import time
import tty

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import duco_miner  # noqa: E402
from sha1_ref import a76, digest  # noqa: E402


def fake_board(ack, nb):
    m, s = pty.openpty()
    tty.setraw(m)
    tty.setraw(s)

    def run():
        while True:
            if os.read(m, 1) != b"J":
                continue
            f = b""
            while len(f) < 44:
                f += os.read(m, 44 - len(f))
            if f[40:] == bytes(4):               # probe
                os.write(m, ack)
                continue
            last, t = f[:40].decode(), struct.unpack(">I", f[40:])[0]
            # stray hit first: the host must reject it and keep waiting
            os.write(m, ack + b"N" + (5000).to_bytes(nb, "big") + b"\x03")
            for n in range(0, 20000):
                if a76(last, n) == t:
                    os.write(m, b"N" + (n & ~1).to_bytes(nb, "big") + bytes([1 << (n & 1)]))
                    break
            else:
                os.write(m, b"D")
    threading.Thread(target=run, daemon=True).start()
    return os.ttyname(s)


def fake_pool(results, jobs, diffs):
    srv = socket.create_server(("127.0.0.1", 0))

    def run():
        c, _ = srv.accept()
        c.sendall(b"3.0")                        # no newline, like the real server may do
        for i, n in enumerate(jobs):
            last = hashlib.sha1(b"p%d" % i).hexdigest()
            req = c.recv(256).decode().strip()
            results.append(("req", req))
            c.sendall(f"{last},{digest(last, n)},{diffs[i]}\n".encode())
            results.append(("res", c.recv(256).decode().strip(), n))
            c.sendall(b"GOOD\n" if i != 1 else b"BAD,test\n")
    threading.Thread(target=run, daemon=True).start()
    return srv.getsockname()[1]


os.environ["DUCO_KEY"] = "k"


def session(ack, nb, jobs, diffs, good, bad):
    res, st, stop = [], duco_miner.Stats(), threading.Event()
    a = argparse.Namespace(user="u", diff="LOW", rig="r", baud=115200,
                           pool="127.0.0.1:%d" % fake_pool(res, jobs, diffs))
    t = threading.Thread(target=duco_miner.mine, args=(fake_board(ack, nb), a, st, stop), daemon=True)
    t.start()
    end = time.time() + 30
    while time.time() < end and t.is_alive() and st.good + st.bad < len(jobs):
        time.sleep(0.05)
    stop.set()
    assert (st.good, st.bad) == (good, bad), (st.good, st.bad)
    assert all(r[1] == "JOB,u,LOW,k" for r in res if r[0] == "req" and r[1]), res
    assert all(int(r[1].split(",")[0]) == r[2] for r in res if r[0] == "res" and r[1]), res
    return t


J = [0, 7, 1234, 2001]
session(b"A\x02", 4, J, [200] * 4, 3, 1)                    # old 9-digit bitstream
session(b"A\xa2", 5, J, [200, 200, 99_999_999, 200], 3, 1)  # 10 digits
# over the limit: must stop, not reconnect
t = session(b"A\x02", 4, J, [200, 200, 12_662_501, 200], 1, 1)
t.join(2)
assert not t.is_alive()
print("host test PASS")

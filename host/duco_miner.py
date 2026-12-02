#!/usr/bin/env python3
"""Duino-Coin (DUCO-S1) miner for the Tang Console 138K FPGA core.

  duco_miner.py PORT [PORT ...] --user NAME       mine ($DUCO_KEY = mining key)
  duco_miner.py PORT [PORT ...] --selftest        known answers, no network
  duco_miner.py PORT [PORT ...] --bench           nonces per second on the board
"""
import argparse
import hashlib
import json
import os
import random
import socket
import sys
import threading
import time
import urllib.request

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from duco_board import Board, BoardError, OverLimit  # noqa: E402
from sha1_ref import digest  # noqa: E402

SOFTWARE = "Tang138K FPGA 1.0"
GET_POOL = "https://server.duinocoin.com/getPool"
lock = threading.Lock()
boards = {}


def log(tag, msg):
    with lock:
        print(time.strftime("%H:%M:%S"), f"[{tag}]", msg, flush=True)


def get_pool():
    req = urllib.request.Request(GET_POOL, headers={"User-Agent": "Mozilla/5.0"})
    r = json.load(urllib.request.urlopen(req, timeout=15))
    if not r.get("success"):
        raise OSError("getPool failed: %s" % r)
    return r["ip"], int(r["port"])


class PoolConn:
    def __init__(self, addr):
        self.s = socket.create_connection(addr, timeout=30)
        self.s.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        self.buf = b""
        self.version = self.line()

    def line(self):
        """One reply; the server's greeting may come without a newline."""
        while b"\n" not in self.buf:
            self.s.settimeout(0.3 if self.buf else 30)
            try:
                d = self.s.recv(512)
            except TimeoutError:
                if self.buf:
                    break
                raise
            if not d:
                raise OSError("pool closed the connection")
            self.buf += d
        out, _, self.buf = self.buf.partition(b"\n")
        return out.decode("utf-8", "replace").strip()

    def send(self, msg):
        self.s.sendall(msg.encode() + b"\n")

    def close(self):
        self.s.close()


class Stats:
    def __init__(self):
        self.good = self.bad = self.failed = self.blocks = 0


def mine(port, a, stats, stop):
    key = os.environ.get("DUCO_KEY", "None")
    board = conn = None
    delay = 5
    misses = 0
    while not stop.is_set():
        try:
            if board is None:
                board = boards[port] = Board(port, a.baud)
            if conn is None:
                addr = (a.pool.split(":")[0], int(a.pool.split(":")[1])) if a.pool else get_pool()
                conn = PoolConn(addr)
                log(port, f"connected to {addr[0]}:{addr[1]}, server {conn.version}")
            conn.send(f"JOB,{a.user},{a.diff},{key}")
            job = conn.line().split(",")
            if len(job) != 3:
                raise OSError("no job from the pool: " + ",".join(job))
            last, expected, diff = job[0], job[1], int(job[2])
            nonce, dt = board.solve(last, expected, diff)
            if nonce is None:
                # the answer was in range, so the FPGA missed it
                stats.failed += 1
                misses += 1
                log(port, f"FPGA ERROR: missed a solvable job (diff {diff}, last {last}, "
                          f"expected {expected})")
                if misses == 3:
                    log(port, "three misses in a row: stopping (too hot? run --selftest)")
                    return
                conn.close()
                conn = None
                continue
            misses = 0
            rate = nonce / dt if dt > 0 else 0
            conn.send(f"{nonce},{rate:.2f},{SOFTWARE},{a.rig}")
            t = time.monotonic()
            fb = conn.line().split(",")
            ping = (time.monotonic() - t) * 1000
            if fb[0] in ("GOOD", "BLOCK"):
                stats.good += 1
                stats.blocks += fb[0] == "BLOCK"
            else:
                stats.bad += 1
            log(port, f"{','.join(fb)}  diff {diff}  nonce {nonce}  {dt * 1000:.1f} ms "
                      f"({rate / 1e6:.2f} MH/s)  ping {ping:.0f} ms  "
                      f"ok {stats.good} rejected {stats.bad} failed {stats.failed}")
            delay = 5
        except OverLimit as e:              # retrying would only reset our difficulty
            log(port, f"stopping: {e}")
            conn.close()
            return
        except (OSError, ValueError, BoardError) as e:
            log(port, f"{e}; retrying in {delay} s")
            # OSError covers both the socket and pyserial
            for x in (board, conn):
                if x:
                    try:
                        x.close()
                    except OSError:
                        pass
            board = conn = None
            stop.wait(delay)
            delay = min(delay * 2, 120)


def selftest(port, baud):
    b = Board(port, baud)
    rng = random.Random(7)
    cases = [0, 1, 9, 10, 11, 99, 100, 101, 999, 1000, 9999, 10000, 99999, 100000,
             999999, 1000000, 9999999, 10000000, 99999999]
    cases += [rng.randrange(10**rng.randrange(1, 9)) for _ in range(200)]
    if b.digits >= 10:
        cases += [10**9 - 1, 10**9, 10**9 + 1, 1234567891]
    bad = 0
    for i, n in enumerate(cases):
        last = hashlib.sha1(b"job%d" % i).hexdigest()
        got, _dt = b.solve(last, digest(last, n))
        if got != n:
            bad += 1
            log(port, f"nonce {n}: got {got}")
    log(port, f"selftest {len(cases) - bad}/{len(cases)} ok, {b.lanes} lane(s), {b.digits} digits, "
              f"{b.false_hits} false hits")
    return bad


def bench(port, baud):
    """Two jobs far apart, so serial and start-up time cancel out."""
    b = Board(port, baud)
    last = hashlib.sha1(b"bench").hexdigest()
    n1, n2 = 100_000_000, 900_000_000
    (g1, t1), (g2, t2) = (b.solve(last, digest(last, n)) for n in (n1, n2))
    ok = (g1, g2) == (n1, n2)
    log(port, f"{(n2 - n1) / (t2 - t1) / 1e6:.1f} MH/s, {b.lanes} lane(s), "
              f"answers {'ok' if ok else 'WRONG %s %s' % (g1, g2)}, {b.false_hits} false hits")
    return not ok


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("ports", nargs="+")
    p.add_argument("--user")
    p.add_argument("--diff", default="EXTREME", help="start difficulty: LOW, MEDIUM, NET, EXTREME ...")
    p.add_argument("--rig", default="Tang138K")
    p.add_argument("--pool", help="host:port (default: ask getPool)")
    p.add_argument("--baud", type=int, default=115200)
    p.add_argument("--selftest", action="store_true")
    p.add_argument("--bench", action="store_true")
    a = p.parse_args()
    if a.selftest or a.bench:
        sys.exit(any([(selftest if a.selftest else bench)(x, a.baud) for x in a.ports]))
    if not a.user:
        p.error("--user is required to mine")
    stats, stop = Stats(), threading.Event()
    ts = [threading.Thread(target=mine, args=(x, a, stats, stop), daemon=True) for x in a.ports]
    for t in ts:
        t.start()
    try:
        while any(t.is_alive() for t in ts):
            time.sleep(0.5)
    except KeyboardInterrupt:
        pass
    stop.set()
    for b in boards.values():               # don't leave the FPGA hashing
        try:
            b.abort()
        except OSError:
            pass
    log("main", f"accepted {stats.good}, rejected {stats.bad}, failed {stats.failed}, blocks {stats.blocks}")


if __name__ == "__main__":
    main()

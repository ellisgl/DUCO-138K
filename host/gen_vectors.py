"""Vectors for sim/tb_core.v and tb_top.v: two jobs, a76 for nonces 0..9999."""
import os
import random
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from sha1_ref import a76, digest, target_a76  # noqa: E402

out = sys.argv[1] if len(sys.argv) > 1 else "sim/vectors"
os.makedirs(out, exist_ok=True)
rng = random.Random(1234)
jobs = [("%040x" % rng.getrandbits(160), n) for n in (0, 9998)]
with open(f"{out}/jobs.hex", "w") as j, open(f"{out}/win.hex", "w") as w, open(f"{out}/a76.hex", "w") as a:
    for lh, n in jobs:
        j.write(lh.encode().hex() + "%08x\n" % target_a76(digest(lh, n)))
        w.write("%010x\n" % n)
        for i in range(10000):
            a.write("%08x\n" % a76(lh, i))

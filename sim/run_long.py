"""First and last 64 nonces, and a carry-heavy window, of every 5..10 digit range."""
import concurrent.futures as cf, os, random, subprocess, sys, tempfile
here = os.path.dirname(os.path.abspath(__file__)); root = os.path.dirname(here)
sys.path.insert(0, root + "/host")
from sha1_ref import a76, digest, target_a76
src = [here + "/tb_long.v", here + "/sdpb_sim.v"] + [f"{root}/rtl/{f}.v" for f in
       ("vdelay", "sha1_stage", "bin2bcd", "sha1_front", "sha1_lane", "duco_core")]

def run(c):
    n, length, first = c
    base = 10 ** (length - 1)
    lh = "%040x" % random.Random(first).getrandbits(160)
    win = first + 37
    with tempfile.TemporaryDirectory() as d:
        open(d + "/long_job.hex", "w").write(lh.encode().hex() + "%08x" % target_a76(digest(lh, win)))
        open(d + "/long_win.hex", "w").write("%010x" % win)
        open(d + "/long_a76.hex", "w").write("\n".join("%08x" % a76(lh, first + i) for i in range(64)))
        subprocess.run(["iverilog", "-g2012", f"-Ptb_long.N={n}", f"-Ptb_long.LEN={length}",
                        f"-Ptb_long.START=34'd{(first - base) // n}", "-o", d + "/t.vvp"] + src, check=True)
        return subprocess.run(["vvp", "-n", d + "/t.vvp"], cwd=d, capture_output=True, text=True).stdout

cases = [(n, l, f) for n in (1, 2) for l in range(5, 11)
         for f in (10 ** (l - 1), 10 ** l - 64, 5 * 10 ** (l - 1) - 32)]
with cf.ThreadPoolExecutor(4) as ex:
    out = list(ex.map(run, cases))
bad = [o for o in out if "PASS" not in o]
print("".join(bad) + f"long windows: {len(out) - len(bad)}/{len(out)} PASS")
sys.exit(bool(bad))

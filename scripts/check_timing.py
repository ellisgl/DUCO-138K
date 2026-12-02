#!/usr/bin/env python3
"""Pass/fail timing check of a Gowin place-and-route report.

  check_timing.py [impl/pnr/duco_tr_content.html]

Prints the core clock's constraint, Fmax and worst setup slack; exits 1 if any
clock has negative setup or hold slack, or if the report is missing.
"""
import re
import sys

path = sys.argv[1] if len(sys.argv) > 1 else "impl/pnr/duco_tr_content.html"
try:
    t = re.sub(r"\s+", " ", re.sub(r"<[^>]+>", " ", open(path).read()))
except OSError as e:
    sys.exit(f"no timing report: {e}")

fmax = re.search(r"Max Frequency Summary: .*? 1 (\S+) ([\d.]+)\(MHz\) ([\d.]+)\(MHz\)", t)
tns = re.findall(r"(\S+) (Setup|Hold) (-?[\d.]+) (\d+)", t[t.find("Total Negative Slack Summary"):
                                                          t.find("Timing Details")])
slack = re.search(r"Setup Paths Table .*? Data Delay 1 (-?[\d.]+) ", t)
if not fmax or not tns:
    sys.exit(f"{path}: could not parse the timing summary")
clk, target, achieved = fmax.groups()
print(f"{clk}: constraint {target} MHz, Fmax {achieved} MHz, "
      f"worst setup slack {slack.group(1) if slack else '?'} ns")
bad = [f"{c} {kind}: TNS {v} ns on {n} endpoints" for c, kind, v, n in tns
       if float(v) < 0 or int(n) > 0]
for b in bad:
    print("FAIL", b)
print("timing MET" if not bad else "timing NOT met")
sys.exit(1 if bad else 0)

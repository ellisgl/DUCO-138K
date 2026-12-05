# DUCO-138K

Fully unrolled Duino-Coin (DUCO-S1) miner for the Sipeed Tang Console 138K
(GW5AST-138, device version B). DUCO-S1 is a **single** SHA-1:
find `n` in `0..100*diff` with `SHA1(last_hash + decimal(n)) == expected_hash`.

Default build: 2 lanes at 125 MHz, one nonce per clock per lane: 250.3 MH/s measured.
Nonces up to 10 digits (difficulty below 100 million). 30.4k registers (22%), 33% CLS,
no block RAM. Fmax 127.74 MHz. `MHZ=100` gives 200 MH/s and `MHZ=50` gives 100 MH/s.
The [release](#releases) bitstreams are v1.1.0, from before the schedule logic was
reduced: same speed, about twice the registers.

**Cooling:** 138k-miner, about twice this size, got very hot at 100 MHz without a
heatsink. This design's temperature at 125 MHz has not been measured, so watch it on
long uncooled runs; `make build MHZ=50` or `LANES=1` are the lighter options.
The core stops switching between jobs. The client stops after
three missed solvable jobs in a row (a sign of overheating) and on jobs above the
board's digit limit.

## Pool rules: read before mining

This is an **unofficial miner**, and FPGA mining is not something Duino-Coin
documents or endorses. Mining with it is at your own risk; ask the Duino-Coin team
first if you care about your account.

- **Unofficial miners can get you banned.** The official
  [README](https://github.com/revoxhere/duino-coin) says: "using outdated and/or
  unofficial miners may produce warnings or a ban."
- **The Kolka system balances rewards.** Each extra worker on an account earns less
  than the previous one: 80% of the previous PC worker, per the
  [FAQ](https://github.com/revoxhere/duino-coin/wiki/FAQ).
- **Fast hardware gets high difficulty.** The FAQ says Kolka gives GPU miners "an
  enormously high difficulty". In our runs the pool started at 1 million, then
  raised it to about 12.5 million at 100 MH/s and about 24.5 million at 200 MH/s.
  More hashrate does not necessarily mean more DUCO.
- **Difficulty tiers** (`--diff`): `LOW`, `MEDIUM` (default), `NET`. `EXTREME` exists
  but is "not used anywhere officially". The pool adjusts the difficulty anyway.
- **Don't evade the assigned difficulty.** Reconnecting resets the difficulty to the
  starting level, so a miner that fails jobs and reconnects can look like it is
  dodging hard work. This client therefore stops instead of reconnecting when a job
  is beyond the board's digit limit, or after three missed jobs in a row.
- **Identify honestly.** The client reports itself as `Tang138K FPGA 1.0`, not as an
  official miner.

## Account: `duco.conf`

`run_miner.sh` reads your Duino-Coin account from `duco.conf` in the project root.
It is git-ignored; keep it readable only by you (`chmod 600 duco.conf`).

```sh
# Duino-Coin account
DUCO_USER=your_username
# Only if you set a mining key on your wallet; otherwise leave as None.
DUCO_KEY=None
```

Without the file, set `DUCO_USER` (and `DUCO_KEY`) in the environment instead.
The key is passed to the client through the environment, not the command line,
so it does not show up in `ps`.

## Releases

Each [GitHub release](https://github.com/ellisgl/DUCO-138K/releases) has ready-built
bitstreams (2 lanes, 10 digits) with a `SHA256SUMS` file. v1.1.0:

| File | Clock | Hashrate | Fmax | Setup slack |
|---|---|---|---|---|
| `duco_2lane_50mhz_10digit.fs` | 50 MHz | 100.0 MH/s | 74.49 MHz | +6.576 ns |
| `duco_2lane_100mhz_10digit.fs` | 100 MHz | 200.3 MH/s | 105.58 MHz | +0.529 ns |
| `duco_2lane_125mhz_10digit.fs` | 125 MHz | 250.2 MH/s | 125.05 MHz | +0.003 ns |

Start with 50 MHz if the board has no cooling. Load one into SRAM, without flashing it:

```sh
sha256sum -c SHA256SUMS
openFPGALoader -b tangconsole duco_2lane_50mhz_10digit.fs
python3 host/duco_miner.py /dev/ttyUSB1 --selftest
```

CI only runs the simulations and host tests, because the Gowin toolchain needs a
login to download. Release bitstreams are therefore built locally from the tagged
commit (`make build MHZ=50|100|125`). Each one must meet timing (`make timing`) and
pass `--selftest` and `--bench` on a board before it is attached:

```sh
git tag -a vX.Y.Z -m "DUCO-138K vX.Y.Z" && git push origin vX.Y.Z
sha256sum duco_2lane_*mhz_10digit.fs > SHA256SUMS
gh release create vX.Y.Z duco_2lane_*mhz_10digit.fs SHA256SUMS --notes-file notes.md
```

## Usage

```sh
make test sim sim-top         # client, core sim (incl. 5-10 digit windows), UART sim
make build                    # default: 2 lanes, 10 digits, 125 MHz
make build MHZ=100            # or make build-100 / build-125 / build-50
make load                     # latest build to SRAM; LOADARGS="--busdev-num 1:79" picks a board
make load FS=build/duco_2lane_100mhz_10digit.fs   # a saved bitstream
python3 host/duco_miner.py /dev/ttyUSB1 --selftest   # or --bench
./run_miner.sh /dev/ttyUSB1 --diff MEDIUM            # account from duco.conf
```

Build options: `MHZ` = 50, 100 or 125 (sets the PLL divider and the timing
constraint), `LANES` = 1 or 2, `DIGITS` = 9 or 10. A successful build is also saved
as `build/duco_<LANES>lane_<MHZ>mhz_<DIGITS>digit.fs`; an older file with that name
is kept, renamed with its date. Check timing (`make timing`) before loading: the
125 MHz build has little margin.

Build logs (`build/gowin.log`) have the wall-clock time and the time since the build
started on every line. `make build` deletes the old bitstream first, so a failed
build never leaves a stale one for `make load`.

## Mining flow

The pool hands out one job at a time; the FPGA searches every nonce in order and
the host checks each candidate in software before submitting it.

```mermaid
flowchart TD
  conf(["duco.conf → DUCO_USER, DUCO_KEY"]):::calc
  pool["GET server.duinocoin.com/getPool → node ip:port"]:::net
  conn["TCP connect ← server version"]:::net
  req["→ JOB,user,diff,key"]:::pool
  job["← last_hash, expected_hash, difficulty"]:::pool
  lim{"100 × diff < 10^digits ?"}:::dec
  stop(["stop: job beyond the board's digit limit"]):::err
  send["→ FPGA 'J' + last_hash + a76 target<br/>(a76 = rotl2(H4 − IV4) of expected_hash)"]:::calc
  pre["FPGA: rounds 0–9 once per job"]:::hw
  len["for digit count 1..10:<br/>constant schedule C, then every nonce of that length"]:::hw
  hash["2 lanes × 1 nonce/clock<br/>SHA-1 rounds 10–75, compare a76"]:::hw
  cand["← 'N' + nonce + lane mask (32-bit match)"]:::hw
  done["← 'D' (all nonces below 10^digits tried)"]:::hw
  verify{"host: SHA1(last_hash + nonce) == expected_hash ?"}:::dec
  fp(["false 32-bit match — keep waiting"]):::muted
  abort["→ FPGA 'X' (stop hashing)"]:::calc
  submit["→ nonce,hashrate,Tang138K FPGA 1.0,rig"]:::pool
  fb{"← GOOD / BLOCK / BAD"}:::dec
  ok(["accepted"]):::win
  bad(["rejected (logged)"]):::muted
  miss["FPGA ERROR: missed a solvable job<br/>(3 in a row → stop)"]:::err

  conf --> pool --> conn --> req --> job --> lim
  lim -->|no| stop
  lim -->|yes| send --> pre --> len --> hash
  hash -->|candidate| cand --> verify
  hash -->|range exhausted| done --> miss --> conn
  verify -->|no| fp --> hash
  verify -->|yes| abort --> submit --> fb
  fb -->|GOOD / BLOCK| ok --> req
  fb -->|BAD| bad --> req

  classDef net fill:#eef2ff,stroke:#6366f1,color:#1e1b4b;
  classDef pool fill:#e0f2fe,stroke:#0284c7,color:#082f49;
  classDef calc fill:#eef2f7,stroke:#64748b,color:#0f172a;
  classDef hw fill:#ccfbf1,stroke:#0d9488,color:#042f2e;
  classDef dec fill:#ffffff,stroke:#334155,color:#0f172a;
  classDef win fill:#dcfce7,stroke:#16a34a,color:#052e16;
  classDef err fill:#fee2e2,stroke:#dc2626,color:#450a0a;
  classDef muted fill:#e2e8f0,stroke:#94a3b8,color:#334155;
```

## Design

- Rounds 0-9 depend only on `last_hash`: run once per job by a sequential unit.
- The schedule is linear over XOR, so `W = V ^ C`. `C` (text, padding, length) is
  computed once per digit count and shared by both lanes.
- `V` depends only on the nonce's digits, and SHA-1's expansion diffuses slowly:
  every bit of `V` is the XOR of at most 11 of the 40 digit bits (3 on average).
  So no 16-word schedule window is pipelined: only the digits travel, 40 bits per
  round, and each lane XORs the digit bits it needs into `C`.
- Look-ahead rounds: one 32-bit carry chain per register. The round constant `K` is
  added carry-save in the LUT level that computes `f`, so there is no `K + W` adder.
- Early exit: `H4 = IV4 + rotl30(a76)`, so rounds 76-79 are not built. Hits match
  32 bits; the host checks the full digest.
- Nonces are counted directly in decimal: a 10-digit counter steps by `LANES` each
  clock, with registered "lower digits are all 9" flags for the carry. A binary
  counter alongside it only works out the nonce of a hit. The core walks digit counts
  1..10, so one job covers every nonce below 10^10, in order.
- The two lanes' nonces differ only in bit 0 of the last digit, so they share the
  digit pipeline except for that bit column. `LANES` must be 1 or 2.
- `syn_preserve` on the stage registers stops synthesis retiming the final rounds
  into two adders per clock.

UART (115200 8N1) protocol: see `rtl/duco_top.v`. The job ack reports lanes and digits;
the client also works with bitstreams from before the 10-digit core.

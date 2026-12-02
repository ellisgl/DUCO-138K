#!/usr/bin/env bash
# run_core.sh <lanes> <BRAM_MIN>
cd "$(dirname "$0")"
iverilog -g2012 -DNL=$1 -DBM=$2 -o tb_$1_$2.vvp tb_core.v sdpb_sim.v ../rtl/{vdelay,sha1_stage,bin2bcd,sha1_front,sha1_lane,duco_core}.v \
  && vvp -n tb_$1_$2.vvp | tee /dev/stderr | grep -q PASS

#!/usr/bin/env bash
# run_core.sh <lanes>
cd "$(dirname "$0")"
iverilog -g2012 -DNL=$1 -o tb_$1.vvp tb_core.v ../rtl/{sha1_stage,sha1_front,sha1_lane,duco_core}.v \
  && vvp -n tb_$1.vvp | tee /dev/stderr | grep -q PASS

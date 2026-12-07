#!/bin/bash
# Mo phong bang Icarus Verilog (mien phi) - chay tu bat ky dau:
#   ./fpga/sim/run_iverilog.sh                 # dung fpga/mem/test_image.mem
# Tao anh test moi truoc bang: python fpga/python/make_test_vector.py --image <anh>
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
FPGA="$(cd "$HERE/.." && pwd)"
OUT="${OUT:-$HERE/build}"
MEM="${MEM:-$FPGA/mem}"
mkdir -p "$OUT"
iverilog -g2005 -o "$OUT/tb_lprnet.vvp" "$FPGA/tb/tb_lprnet.v" "$FPGA"/rtl/*.v
cd "$MEM"
vvp -n "$OUT/tb_lprnet.vvp"

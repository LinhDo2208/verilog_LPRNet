#!/bin/bash
# Mo phong bang Icarus Verilog (mien phi) - chay tu bat ky dau:
#   ./fpga/sim/run_iverilog.sh            # 1 anh : fpga/mem/test_image.mem   (make_test_vector.py)
#   ./fpga/sim/run_iverilog.sh multi      # nhieu anh + do chinh xac: test_set_*.mem (make_test_set.py)
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
FPGA="$(cd "$HERE/.." && pwd)"
OUT="${OUT:-$HERE/build}"
MEM="${MEM:-$FPGA/mem}"
TB=tb_lprnet
[ "$1" = "multi" ] && TB=tb_lprnet_multi
mkdir -p "$OUT"
iverilog -g2005 -s $TB -o "$OUT/$TB.vvp" "$FPGA/tb/$TB.v" "$FPGA"/rtl/*.v
cd "$MEM"
vvp -n "$OUT/$TB.vvp"

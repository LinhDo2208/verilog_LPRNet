#!/usr/bin/env bash
# =============================================================================
# run_iverilog.sh - Chay nhanh cac testbench bang Icarus Verilog (khong can Vivado)
#
#   cd fpga/tb
#   ./run_iverilog.sh                      # chay 6 testbench rieng tung module (nhanh)
#   ./run_iverilog.sh tb_lprnet_conv_engine  # chay 1 testbench
#   ./run_iverilog.sh tb_lprnet_core         # ca core (~1,6 trieu chu ky, vai phut)
#   ./run_iverilog.sh all                    # tat ca, ke ca tb_lprnet_core va tb_lprnet
#   WAVE=1 ./run_iverilog.sh tb_lprnet_pool_engine   # ghi them file .vcd de xem bang GTKWave
#
# Cai dat: sudo apt install iverilog   (Windows: ban cai iverilog + gtkwave)
# Mo phong chay trong fpga/mem de doc duoc cac file .mem.
# =============================================================================
set -e
TB_DIR="$(cd "$(dirname "$0")" && pwd)"
RTL_DIR="$TB_DIR/../rtl"
MEM_DIR="$TB_DIR/../mem"
OUT_DIR="${OUT_DIR:-$TB_DIR/../sim_out}"
mkdir -p "$OUT_DIR"

UNIT="tb_lprnet_mem tb_lprnet_op_rom tb_lprnet_conv_engine tb_lprnet_pool_engine tb_lprnet_head tb_lprnet_axi_top"
case "${1:-unit}" in
    unit) LIST="$UNIT" ;;
    all)  LIST="$UNIT tb_lprnet_core tb_lprnet" ;;
    *)    LIST="$1" ;;
esac

# file RTL can cho tung testbench
rtl_for() {
    case "$1" in
        tb_lprnet_mem)          echo "$RTL_DIR/lprnet_mem.v" ;;
        tb_lprnet_op_rom)       echo "$RTL_DIR/lprnet_op_rom.v" ;;
        tb_lprnet_conv_engine)  echo "$RTL_DIR/lprnet_conv_engine.v" ;;
        tb_lprnet_pool_engine)  echo "$RTL_DIR/lprnet_pool_engine.v" ;;
        tb_lprnet_head)         echo "$RTL_DIR/lprnet_head.v" ;;
        *)                      echo "$RTL_DIR"/*.v ;;
    esac
}

FAIL=0
for tb in $LIST; do
    echo "=================== $tb"
    EXTRA=""
    if [ -n "$WAVE" ]; then
        # module phu ghi VCD (khong sua file testbench)
        cat > "$OUT_DIR/dump_$tb.v" <<EOF
module dump_$tb; initial begin \$dumpfile("$OUT_DIR/$tb.vcd"); \$dumpvars(0, $tb); end endmodule
EOF
        EXTRA="$OUT_DIR/dump_$tb.v -s dump_$tb"
    fi
    iverilog -g2005 -o "$OUT_DIR/$tb.vvp" -s "$tb" $EXTRA "$TB_DIR/$tb.v" $(rtl_for "$tb")
    (cd "$MEM_DIR" && vvp -n "$OUT_DIR/$tb.vvp") | tee "$OUT_DIR/$tb.log" | grep -v -- "-MON\]" || true
    if grep -q "KET QUA: PASS\|\[TB\] PASS" "$OUT_DIR/$tb.log"; then echo ">>> $tb: PASS"; else echo ">>> $tb: FAIL"; FAIL=1; fi
    [ -n "$WAVE" ] && echo ">>> waveform: $OUT_DIR/$tb.vcd  (gtkwave $OUT_DIR/$tb.vcd)"
done
echo "Log day du (ca dong -MON): $OUT_DIR/<ten_testbench>.log"
exit $FAIL

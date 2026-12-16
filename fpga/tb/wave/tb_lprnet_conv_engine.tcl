# Tu dong them tin hieu vao cua so waveform cua Vivado (xsim) cho tb_lprnet_conv_engine.
# sim_only.tcl goi file nay sau launch_simulation; cung co the go tay trong Tcl Console:
#   source ../tb/wave/tb_lprnet_conv_engine.tcl
# Moi lenh duoc boc trong catch: tin hieu nao khong tim thay chi in WARNING.
proc lw {args} { if {[catch {eval add_wave $args} e]} { puts "WARNING: $e" } }
proc ld {name} { if {[catch {add_wave_divider $name} e]} { puts "WARNING: $e" } }
set T /tb_lprnet_conv_engine

ld "Dieu khien"
lw $T/clk
lw $T/rst
lw $T/start
lw $T/busy
lw $T/done
ld "Bo dem vong lap (S0)"
lw -radix unsigned $T/dut/oh
lw -radix unsigned $T/dut/ow
lw -radix unsigned $T/dut/og
lw -radix unsigned $T/dut/ky
lw -radix unsigned $T/dut/kx
lw -radix unsigned $T/dut/cw
ld "Doc bo nho"
lw -radix unsigned $T/fm_raddr
lw -radix hex $T/fm_rdata
lw -radix unsigned $T/w_addr
lw -radix unsigned $T/p_addr
ld "Pipeline"
lw $T/dut/v1
lw $T/dut/v5
lw $T/dut/res_v
lw $T/dut/q1_v
lw $T/dut/q2_v
lw $T/dut/q3_v
lw $T/dut/wr_hi
ld "Ghi ket qua"
lw $T/fm_we
lw -radix unsigned $T/fm_waddr
lw -radix hex $T/fm_wdata
lw -radix unsigned $T/n_wr
lw -radix unsigned $T/total_err


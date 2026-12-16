# Tu dong them tin hieu vao cua so waveform cua Vivado (xsim) cho tb_lprnet_core.
# sim_only.tcl goi file nay sau launch_simulation; cung co the go tay trong Tcl Console:
#   source ../tb/wave/tb_lprnet_core.tcl
# Moi lenh duoc boc trong catch: tin hieu nao khong tim thay chi in WARNING.
proc lw {args} { if {[catch {eval add_wave $args} e]} { puts "WARNING: $e" } }
proc ld {name} { if {[catch {add_wave_divider $name} e]} { puts "WARNING: $e" } }
set T /tb_lprnet_core

ld "Dieu khien"
lw $T/clk
lw $T/rst
lw $T/start
lw $T/busy
lw $T/done
lw -radix unsigned $T/cycles
ld "Nap anh"
lw $T/img_we
lw -radix unsigned $T/img_addr
lw -radix hex $T/img_bgr
ld "FSM lenh"
lw -radix unsigned $T/dut/cst
lw -radix unsigned $T/dut/op_idx
lw -radix unsigned $T/dut/op_type
lw $T/dut/op_src
lw $T/dut/op_dst
lw $T/dut/conv_busy
lw $T/dut/pool_busy
lw $T/dut/head_busy
ld "Bo nho feature map"
lw $T/dut/fa_we
lw $T/dut/fb_we
lw -radix unsigned $T/dut/f_raddr
ld "SS / ket qua"
lw -radix unsigned $T/dut/ss0
lw -radix unsigned $T/dut/ss1
lw -radix unsigned $T/dut/ss2
lw -radix unsigned $T/dut/ss3
lw -radix unsigned $T/dec_len
lw -radix unsigned $T/logit_raddr
lw -radix dec $T/logit_rdata


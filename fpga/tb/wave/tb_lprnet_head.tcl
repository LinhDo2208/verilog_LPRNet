# Tu dong them tin hieu vao cua so waveform cua Vivado (xsim) cho tb_lprnet_head.
# sim_only.tcl goi file nay sau launch_simulation; cung co the go tay trong Tcl Console:
#   source ../tb/wave/tb_lprnet_head.tcl
# Moi lenh duoc boc trong catch: tin hieu nao khong tim thay chi in WARNING.
proc lw {args} { if {[catch {eval add_wave $args} e]} { puts "WARNING: $e" } }
proc ld {name} { if {[catch {add_wave_divider $name} e]} { puts "WARNING: $e" } }
set T /tb_lprnet_head

ld "Dieu khien"
lw $T/clk
lw $T/rst
lw $T/start
lw $T/busy
lw $T/done
lw -radix unsigned $T/dut/st
ld "Phep chia R = Kfix / SS"
lw -radix unsigned $T/dut/g
lw -radix unsigned $T/ss0
lw -radix unsigned $T/ss1
lw -radix unsigned $T/ss2
lw -radix unsigned $T/ss3
lw -radix unsigned $T/dut/bitc
lw -radix unsigned $T/dut/R0
lw -radix unsigned $T/dut/R1
lw -radix unsigned $T/dut/R2
lw -radix unsigned $T/dut/R3
ld "Vong MAC"
lw -radix unsigned $T/dut/w
lw -radix unsigned $T/dut/cg
lw -radix unsigned $T/dut/h
lw -radix unsigned $T/dut/gw
lw -radix unsigned $T/gc_raddr
lw -radix unsigned $T/hw_addr
ld "Logits / argmax / CTC"
lw $T/lg_we
lw -radix unsigned $T/lg_waddr
lw -radix dec $T/lg_wdata
lw -radix dec $T/dut/best
lw -radix unsigned $T/dut/bidx
lw -radix unsigned $T/dec_len
lw -radix unsigned $T/total_err


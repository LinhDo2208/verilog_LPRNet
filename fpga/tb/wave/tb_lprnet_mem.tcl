# Tu dong them tin hieu vao cua so waveform cua Vivado (xsim) cho tb_lprnet_mem.
# sim_only.tcl goi file nay sau launch_simulation; cung co the go tay trong Tcl Console:
#   source ../tb/wave/tb_lprnet_mem.tcl
# Moi lenh duoc boc trong catch: tin hieu nao khong tim thay chi in WARNING.
proc lw {args} { if {[catch {eval add_wave $args} e]} { puts "WARNING: $e" } }
proc ld {name} { if {[catch {add_wave_divider $name} e]} { puts "WARNING: $e" } }
set T /tb_lprnet_mem

ld "fmap RAM"
lw $T/clk
lw $T/f_we
lw -radix unsigned $T/f_waddr
lw -radix hex $T/f_wdata
lw -radix unsigned $T/f_raddr
lw -radix hex $T/f_rdata
ld "SDP RAM"
lw $T/s_we
lw -radix unsigned $T/s_waddr
lw -radix hex $T/s_wdata
lw -radix unsigned $T/s_raddr
lw -radix hex $T/s_rdata
ld "ROM tham so"
lw -radix unsigned $T/r_addr
lw -radix hex $T/r_data
lw -radix unsigned $T/errors
lw -radix unsigned $T/total_err


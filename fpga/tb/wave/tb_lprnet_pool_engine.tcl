# Tu dong them tin hieu vao cua so waveform cua Vivado (xsim) cho tb_lprnet_pool_engine.
# sim_only.tcl goi file nay sau launch_simulation; cung co the go tay trong Tcl Console:
#   source ../tb/wave/tb_lprnet_pool_engine.tcl
# Moi lenh duoc boc trong catch: tin hieu nao khong tim thay chi in WARNING.
proc lw {args} { if {[catch {eval add_wave $args} e]} { puts "WARNING: $e" } }
proc ld {name} { if {[catch {add_wave_divider $name} e]} { puts "WARNING: $e" } }
set T /tb_lprnet_pool_engine

ld "Dieu khien"
lw $T/clk
lw $T/rst
lw $T/start
lw $T/gc_mode
lw $T/busy
lw $T/done
ld "Bo dem vong lap"
lw -radix unsigned $T/dut/oh
lw -radix unsigned $T/dut/ow
lw -radix unsigned $T/dut/cwo
lw -radix unsigned $T/dut/ky
lw -radix unsigned $T/dut/kx
lw -radix unsigned $T/dut/sub
ld "Doc / ghi"
lw -radix unsigned $T/fm_raddr
lw -radix hex $T/fm_rdata
lw $T/out_we
lw -radix unsigned $T/out_waddr
lw -radix hex $T/out_wdata_max
lw -radix hex $T/out_wdata_gc
ld "Tong binh phuong SS"
lw $T/ss_valid
lw -radix unsigned $T/ss_add
lw -radix unsigned $T/ss_rtl
lw -radix unsigned $T/ss_exp
lw -radix unsigned $T/total_err


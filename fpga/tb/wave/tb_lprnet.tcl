# Tu dong them tin hieu vao cua so waveform cua Vivado (xsim) cho tb_lprnet.
# sim_only.tcl goi file nay sau launch_simulation; cung co the go tay trong Tcl Console:
#   source ../tb/wave/tb_lprnet.tcl
# Moi lenh duoc boc trong catch: tin hieu nao khong tim thay chi in WARNING.
proc lw {args} { if {[catch {eval add_wave $args} e]} { puts "WARNING: $e" } }
proc ld {name} { if {[catch {add_wave_divider $name} e]} { puts "WARNING: $e" } }
set T /tb_lprnet

ld "Clock / reset"
lw $T/clk
lw $T/aresetn
ld "AXI"
lw $T/awvalid
lw $T/awready
lw -radix hex $T/awaddr
lw $T/wvalid
lw $T/wready
lw $T/bvalid
lw $T/arvalid
lw $T/arready
lw -radix hex $T/araddr
lw $T/rvalid
lw -radix hex $T/rdata
ld "Core"
lw $T/dut/busy
lw $T/dut/done
lw -radix unsigned $T/dut/u_core/op_idx
lw -radix unsigned $T/dut/u_core/op_type
lw -radix unsigned $T/dut/cycles


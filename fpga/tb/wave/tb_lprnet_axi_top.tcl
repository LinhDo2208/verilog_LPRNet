# Tu dong them tin hieu vao cua so waveform cua Vivado (xsim) cho tb_lprnet_axi_top.
# sim_only.tcl goi file nay sau launch_simulation; cung co the go tay trong Tcl Console:
#   source ../tb/wave/tb_lprnet_axi_top.tcl
# Moi lenh duoc boc trong catch: tin hieu nao khong tim thay chi in WARNING.
proc lw {args} { if {[catch {eval add_wave $args} e]} { puts "WARNING: $e" } }
proc ld {name} { if {[catch {add_wave_divider $name} e]} { puts "WARNING: $e" } }
set T /tb_lprnet_axi_top

ld "Clock / reset"
lw $T/clk
lw $T/aresetn
ld "Kenh ghi AW / W / B"
lw $T/awvalid
lw $T/awready
lw -radix hex $T/awaddr
lw $T/wvalid
lw $T/wready
lw -radix hex $T/wdata
lw $T/bvalid
lw $T/bready
lw $T/bresp
ld "Kenh doc AR / R"
lw $T/arvalid
lw $T/arready
lw -radix hex $T/araddr
lw $T/rvalid
lw $T/rready
lw -radix hex $T/rdata
ld "Ben trong"
lw $T/dut/start
lw $T/dut/img_we
lw -radix unsigned $T/dut/img_addr
lw -radix hex $T/dut/img_bgr
lw $T/dut/busy
lw $T/dut/done
lw $T/irq
lw -radix unsigned $T/dut/u_core/op_idx


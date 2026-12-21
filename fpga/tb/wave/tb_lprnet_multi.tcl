# Tu dong them tin hieu vao cua so waveform cua Vivado (xsim) cho tb_lprnet_multi.
# sim_only.tcl goi file nay khi chay: -tclargs multi wave
# Hoac go tay trong Tcl Console (mo phong dang dung o 1 ns), roi bam Run All:
#   source <duong_dan>/fpga/tb/wave/tb_lprnet_multi.tcl
# Chi them it tin hieu (khong them bus 1024 bit) de file waveform cua N anh khong qua lon.
proc lw {args} { if {[catch {eval add_wave $args} e]} { puts "WARNING: $e" } }
proc ld {name} { if {[catch {add_wave_divider $name} e]} { puts "WARNING: $e" } }
set T /tb_lprnet_multi

ld "Anh dang chay"
lw -radix unsigned $T/k
lw -radix unsigned $T/n
lw -radix unsigned $T/n_ok
lw -radix unsigned $T/n_match
ld "Core"
lw $T/clk
lw $T/dut/busy
lw $T/dut/done
lw $T/irq
lw -radix unsigned $T/dut/u_core/op_idx
lw -radix unsigned $T/dut/u_core/op_type
lw -radix unsigned $T/dut/cycles
lw -radix unsigned $T/cyc
lw -radix unsigned $T/len

# Tu dong them tin hieu vao cua so waveform cua Vivado (xsim) cho tb_lprnet_op_rom.
# sim_only.tcl goi file nay sau launch_simulation; cung co the go tay trong Tcl Console:
#   source ../tb/wave/tb_lprnet_op_rom.tcl
# Moi lenh duoc boc trong catch: tin hieu nao khong tim thay chi in WARNING.
proc lw {args} { if {[catch {eval add_wave $args} e]} { puts "WARNING: $e" } }
proc ld {name} { if {[catch {add_wave_divider $name} e]} { puts "WARNING: $e" } }
set T /tb_lprnet_op_rom

ld "Bang lenh"
lw -radix unsigned $T/idx
lw -radix unsigned $T/op_type
lw $T/src
lw $T/dst
lw $T/in_signed
lw -radix unsigned $T/hin
lw -radix unsigned $T/win
lw -radix unsigned $T/cinw
lw -radix unsigned $T/hout
lw -radix unsigned $T/wout
lw -radix unsigned $T/outw
lw -radix unsigned $T/kh
lw -radix unsigned $T/kw
lw -radix unsigned $T/sd
lw -radix unsigned $T/wbase
lw -radix unsigned $T/pbase
lw -radix unsigned $T/goff
lw -radix unsigned $T/grp
lw -radix unsigned $T/errors


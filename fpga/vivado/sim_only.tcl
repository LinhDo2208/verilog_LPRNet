# =============================================================================
# sim_only.tcl - Tao project nho CHI de mo phong (khong can block design / PS)
#
#   cd fpga/vivado
#   vivado -mode batch -source sim_only.tcl          (tb_lprnet: ca he thong qua AXI)
#   vivado -mode gui   -source sim_only.tcl          (mo GUI de xem waveform)
#   vivado -mode batch -source sim_only.tcl -tclargs multi
#        -> NHIEU ANH + DO CHINH XAC (testbench tb_lprnet_multi)
#   vivado -mode gui   -source sim_only.tcl -tclargs <ten_testbench> [wave]
#        -> chay 1 testbench rieng, vd: tb_lprnet_conv_engine, tb_lprnet_pool_engine,
#           tb_lprnet_head, tb_lprnet_mem, tb_lprnet_op_rom, tb_lprnet_axi_top,
#           tb_lprnet_core (xem fpga/tb/HUONG_DAN_TESTBENCH.md)
#        -> "wave": voi testbench lon (tb_lprnet, tb_lprnet_core) them san cac tin hieu
#           trong fpga/tb/wave/<ten_testbench>.tcl vao waveform TRUOC khi chay.
#
# Truoc do tao du lieu test:
#   1 anh     : python ../python/make_test_vector.py --image <anh da cat>
#   nhieu anh : python ../python/make_test_set.py --image_dir <thu muc anh> --num 10
# =============================================================================
set script_dir [file dirname [file normalize [info script]]]
set fpga_dir   [file normalize "$script_dir/.."]
set proj_dir   "$script_dir/lprnet_sim"
set tb_top     tb_lprnet
set want_wave  0
if {[llength $argv] > 0} {
    set a0 [lindex $argv 0]
    if {$a0 eq "multi"} { set tb_top tb_lprnet_multi } else { set tb_top $a0 }
}
if {[llength $argv] > 1 && [lindex $argv 1] eq "wave"} { set want_wave 1 }
if {![file exists "$fpga_dir/tb/$tb_top.v"]} {
    puts "ERROR: khong co testbench $fpga_dir/tb/$tb_top.v"
    return
}
# testbench lon (chay ca mang, ~1,6 trieu chu ky/anh) khong ghi lai moi tin hieu
set big_tb [expr {[lsearch -exact {tb_lprnet tb_lprnet_multi tb_lprnet_core} $tb_top] >= 0}]
puts "INFO: testbench = $tb_top"

create_project lprnet_sim $proj_dir -part xczu7ev-ffvc1156-2-e -force
set_property target_language Verilog [current_project]

add_files -norecurse [glob $fpga_dir/rtl/*.v]
add_files -fileset sim_1 -norecurse [glob $fpga_dir/tb/*.v]
set mems [glob $fpga_dir/mem/*.mem]
add_files -fileset sim_1 -norecurse $mems
set_property file_type {Memory Initialization Files} [get_files $mems]
set_property top $tb_top [get_filesets sim_1]
if {$big_tb && $want_wave} {
    # dung o 1 ns, them tin hieu vao waveform, roi moi chay -> waveform co du lich su
    set_property -name {xsim.simulate.runtime} -value {1ns} -objects [get_filesets sim_1]
} else {
    set_property -name {xsim.simulate.runtime} -value {all} -objects [get_filesets sim_1]
}
if {!$big_tb} {
    # testbench nho: ghi lai MOI tin hieu -> keo tha bat ky tin hieu nao vao waveform sau khi chay
    set_property -name {xsim.simulate.log_all_signals} -value {true} -objects [get_filesets sim_1]
}
update_compile_order -fileset sim_1

# xsim.simulate.runtime = all -> chay toi $finish cua testbench
launch_simulation

# them san cac tin hieu quan trong vao cua so waveform (chi co tac dung o che do GUI)
set wave_file "$fpga_dir/tb/wave/$tb_top.tcl"
if {[file exists $wave_file] && (!$big_tb || $want_wave)} {
    if {[catch {source $wave_file} err]} { puts "WARNING: khong them duoc waveform: $err" }
}
if {$big_tb && $want_wave} { run all }
puts "INFO: Xem cac dong \[TB\] / \[CONV\] / \[POOL\] / \[HEAD\] / \[CORE\] ... KET QUA: PASS/FAIL o tren"
puts "INFO: (hoac trong $proj_dir/lprnet_sim.sim/sim_1/behav/xsim/simulate.log)"

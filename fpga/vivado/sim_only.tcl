# =============================================================================
# sim_only.tcl - Tao project nho CHI de mo phong (khong can block design / PS)
#
#   cd fpga/vivado
#   vivado -mode batch -source sim_only.tcl          (chay xsim, in ket qua ra console)
#   vivado -mode gui   -source sim_only.tcl          (mo GUI de xem waveform)
#   vivado -mode batch -source sim_only.tcl -tclargs multi
#        -> NHIEU ANH + DO CHINH XAC (testbench tb_lprnet_multi)
#
# Truoc do tao du lieu test:
#   1 anh     : python ../python/make_test_vector.py --image <anh da cat>
#   nhieu anh : python ../python/make_test_set.py --image_dir <thu muc anh> --num 10
# =============================================================================
set script_dir [file dirname [file normalize [info script]]]
set fpga_dir   [file normalize "$script_dir/.."]
set proj_dir   "$script_dir/lprnet_sim"
set tb_top     tb_lprnet
if {[llength $argv] > 0 && [lindex $argv 0] eq "multi"} { set tb_top tb_lprnet_multi }
puts "INFO: testbench = $tb_top"

create_project lprnet_sim $proj_dir -part xczu7ev-ffvc1156-2-e -force
set_property target_language Verilog [current_project]

add_files -norecurse [glob $fpga_dir/rtl/*.v]
add_files -fileset sim_1 -norecurse [glob $fpga_dir/tb/*.v]
set mems [glob $fpga_dir/mem/*.mem]
add_files -fileset sim_1 -norecurse $mems
set_property file_type {Memory Initialization Files} [get_files $mems]
set_property top $tb_top [get_filesets sim_1]
set_property -name {xsim.simulate.runtime} -value {all} -objects [get_filesets sim_1]
update_compile_order -fileset sim_1

# xsim.simulate.runtime = all -> chay toi $finish cua testbench (~10-20 phut MOI ANH tuy may)
launch_simulation
puts "INFO: Xem dong \[TB\] / \[MULTI\] ...  o tren (hoac trong $proj_dir/lprnet_sim.sim/sim_1/behav/xsim/simulate.log)"

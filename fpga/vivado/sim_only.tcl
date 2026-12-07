# =============================================================================
# sim_only.tcl - Tao project nho CHI de mo phong (khong can block design / PS)
#
#   cd fpga/vivado
#   vivado -mode batch -source sim_only.tcl          (chay xsim, in ket qua ra console)
#   vivado -mode gui   -source sim_only.tcl          (mo GUI de xem waveform)
#
# Truoc do tao anh test:  python ../python/make_test_vector.py --image <anh da cat>
# =============================================================================
set script_dir [file dirname [file normalize [info script]]]
set fpga_dir   [file normalize "$script_dir/.."]
set proj_dir   "$script_dir/lprnet_sim"

create_project lprnet_sim $proj_dir -part xczu7ev-ffvc1156-2-e -force
set_property target_language Verilog [current_project]

add_files -norecurse [glob $fpga_dir/rtl/*.v]
add_files -fileset sim_1 -norecurse $fpga_dir/tb/tb_lprnet.v
set mems [glob $fpga_dir/mem/*.mem]
add_files -fileset sim_1 -norecurse $mems
set_property file_type {Memory Initialization Files} [get_files $mems]
set_property top tb_lprnet [get_filesets sim_1]
set_property -name {xsim.simulate.runtime} -value {all} -objects [get_filesets sim_1]
update_compile_order -fileset sim_1

# xsim.simulate.runtime = all -> chay toi $finish cua testbench (~10-20 phut tuy may)
launch_simulation
puts "INFO: Xem dong \[TB\] ... PASS/FAIL o tren (hoac trong $proj_dir/lprnet_sim.sim/sim_1/behav/xsim/simulate.log)"

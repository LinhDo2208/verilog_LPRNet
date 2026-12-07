# =============================================================================
# build.tcl - Synthesis + Implementation + Bitstream + XSA cho project LPRNet
#
#   vivado -mode batch -source build.tcl
# (hoac duoc goi tu create_project.tcl -tclargs build)
#
# Dau ra trong fpga/vivado/output/:
#   lprnet.bit  lprnet.hwh   -> dung cho PYNQ (2 file phai cung ten)
#   lprnet_zcu104.xsa        -> dung cho Vitis (chuong trinh bare-metal)
#   timing_summary.rpt, utilization.rpt, utilization_hier.rpt, power.rpt
#   (doc tom tat bang: python ../python/report_resources.py)
# =============================================================================
set script_dir [file dirname [file normalize [info script]]]
set proj_name  lprnet_zcu104
set proj_dir   "$script_dir/$proj_name"
set out_dir    "$script_dir/output"

if {[current_project -quiet] eq ""} {
    open_project $proj_dir/$proj_name.xpr
}
file mkdir $out_dir

set jobs 4
reset_run synth_1
launch_runs synth_1 -jobs $jobs
wait_on_run synth_1
if {[get_property PROGRESS [get_runs synth_1]] ne "100%"} { error "Synthesis loi - xem log trong $proj_dir" }

launch_runs impl_1 -to_step write_bitstream -jobs $jobs
wait_on_run impl_1
if {[get_property PROGRESS [get_runs impl_1]] ne "100%"} { error "Implementation loi - xem log trong $proj_dir" }

open_run impl_1
report_timing_summary -file $out_dir/timing_summary.rpt
report_utilization    -file $out_dir/utilization.rpt
report_utilization -hierarchical -hierarchical_depth 4 -file $out_dir/utilization_hier.rpt
report_power          -file $out_dir/power.rpt
set wns [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -setup]]
puts "INFO: WNS = $wns ns (am = khong dat timing 100 MHz)"

set bit [lindex [glob -nocomplain $proj_dir/$proj_name.runs/impl_1/*.bit] 0]
file copy -force $bit $out_dir/lprnet.bit
set hwh [lindex [glob -nocomplain $proj_dir/$proj_name.gen/sources_1/bd/system/hw_handoff/*.hwh \
                                   $proj_dir/$proj_name.srcs/sources_1/bd/system/hw_handoff/*.hwh] 0]
if {$hwh ne ""} { file copy -force $hwh $out_dir/lprnet.hwh }
write_hw_platform -fixed -include_bit -force -file $out_dir/lprnet_zcu104.xsa

puts "INFO: Xong. File trong $out_dir : lprnet.bit lprnet.hwh lprnet_zcu104.xsa"

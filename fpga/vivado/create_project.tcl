# =============================================================================
# create_project.tcl - Tao project Vivado cho LPRNet tren ZCU104
#
# Cach chay (tu thu muc fpga/vivado):
#   vivado -mode batch -source create_project.tcl            (chi tao project)
#   vivado -mode batch -source create_project.tcl -tclargs build   (tao + build bitstream + xsa)
# Hoac trong Vivado GUI: Tools -> Run Tcl Script... -> chon file nay.
#
# Ket qua:
#   fpga/vivado/lprnet_zcu104/lprnet_zcu104.xpr   project
#   Block design "system": Zynq UltraScale+ MPSoC + SmartConnect + lprnet_axi_top
#   Dia chi AXI cua bo tang toc: 0xA000_0000 (64 KB), clock PL 100 MHz
# =============================================================================
set script_dir [file dirname [file normalize [info script]]]
set fpga_dir   [file normalize "$script_dir/.."]
set proj_name  lprnet_zcu104
set proj_dir   "$script_dir/$proj_name"
set part       xczu7ev-ffvc1156-2-e

create_project $proj_name $proj_dir -part $part -force

# Board file ZCU104 (neu Vivado co cai board files)
set bp [get_board_parts -quiet -latest_file_version {*zcu104*}]
if {$bp ne ""} {
    set_property board_part [lindex $bp 0] [current_project]
    puts "INFO: dung board part [lindex $bp 0]"
} else {
    puts "WARNING: khong tim thay board file ZCU104 - van dung part $part (PS se dung cau hinh mac dinh)"
}
set_property target_language Verilog [current_project]

# ---------------- nguon RTL + file trong so (.mem)
add_files -norecurse [glob $fpga_dir/rtl/*.v]
set mems [list $fpga_dir/mem/lprnet_weights.mem $fpga_dir/mem/lprnet_params.mem \
               $fpga_dir/mem/lprnet_head_w.mem  $fpga_dir/mem/lprnet_head_p.mem]
add_files -norecurse $mems
set_property file_type {Memory Initialization Files} [get_files $mems]

# ---------------- mo phong
add_files -fileset sim_1 -norecurse [glob $fpga_dir/tb/*.v]
set tmems [glob $fpga_dir/mem/test_*.mem]
add_files -fileset sim_1 -norecurse $tmems
set_property file_type {Memory Initialization Files} [get_files $tmems]
set_property top tb_lprnet [get_filesets sim_1]   ;# doi thanh tb_lprnet_multi de chay nhieu anh
set_property top_lib xil_defaultlib [get_filesets sim_1]
set_property -name {xsim.simulate.runtime} -value {all} -objects [get_filesets sim_1]
update_compile_order -fileset sources_1
update_compile_order -fileset sim_1

# ---------------- Block design
create_bd_design "system"
set ps [create_bd_cell -type ip -vlnv xilinx.com:ip:zynq_ultra_ps_e zynq_ultra_ps_e_0]
if {$bp ne ""} {
    apply_bd_automation -rule xilinx.com:bd_rule:zynq_ultra_ps_e -config {apply_board_preset "1"} $ps
}
set_property -dict [list \
    CONFIG.PSU__USE__M_AXI_GP0 {1} \
    CONFIG.PSU__USE__M_AXI_GP1 {0} \
    CONFIG.PSU__USE__M_AXI_GP2 {0} \
    CONFIG.PSU__FPGA_PL0_ENABLE {1} \
    CONFIG.PSU__CRL_APB__PL0_REF_CTRL__FREQMHZ {100} \
    CONFIG.PSU__USE__IRQ0 {1} \
] $ps

create_bd_cell -type module -reference lprnet_axi_top lprnet_0

apply_bd_automation -rule xilinx.com:bd_rule:axi4 -config [list \
    Clk_master {/zynq_ultra_ps_e_0/pl_clk0 (100 MHz)} Clk_slave {Auto} Clk_xbar {Auto} \
    Master {/zynq_ultra_ps_e_0/M_AXI_HPM0_FPD} Slave {/lprnet_0/s_axi} \
    ddr_seg {Auto} intc_ip {New AXI SmartConnect} master_apm {0}] [get_bd_intf_pins lprnet_0/s_axi]

connect_bd_net [get_bd_pins lprnet_0/irq_done] [get_bd_pins zynq_ultra_ps_e_0/pl_ps_irq0]

assign_bd_address
set seg [get_bd_addr_segs -of_objects [get_bd_addr_spaces zynq_ultra_ps_e_0/Data] -filter {NAME =~ *lprnet*}]
if {$seg ne ""} {
    set_property range  64K          $seg
    set_property offset 0xA0000000   $seg
}
validate_bd_design
regenerate_bd_layout
save_bd_design

set bd_file [get_files system.bd]
generate_target all $bd_file
set wrapper [make_wrapper -files $bd_file -top]
add_files -norecurse $wrapper
set_property top system_wrapper [current_fileset]
update_compile_order -fileset sources_1

puts "INFO: Da tao project $proj_dir/$proj_name.xpr"

# ---------------- build (tuy chon)
if {[llength $argv] > 0 && [lindex $argv 0] eq "build"} {
    source $script_dir/build.tcl
}

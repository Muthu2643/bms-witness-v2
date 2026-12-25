# Module 1: Arty A7-35T MicroBlaze Base Hardware Platform (Vivado 2026.2)
# Build in a space-free, non-OneDrive path to avoid Vivado Windows path/sync crashes
set work_dir  [file normalize [pwd]]
set build_dir [file normalize "C:/bms_build"]
file mkdir $build_dir
if {$work_dir ne $build_dir} {
    file copy -force [file join $work_dir "arty_a7_35t.xdc"] [file join $build_dir "arty_a7_35t.xdc"]
}

set proj_name "arty_bms_hw"
set proj_dir  [file join $build_dir $proj_name]
set part_name "xc7a35ticsg324-1L"

create_project $proj_name $proj_dir -part $part_name -force
add_files -fileset constrs_1 -norecurse [file join $build_dir "arty_a7_35t.xdc"]

create_bd_design "design_1"

# 1. MicroBlaze Soft CPU (128 KB local BRAM, AXI interconnect, 100 MHz Clocking Wizard)
set mb_vlnv [lindex [get_ipdefs *xilinx.com:ip:microblaze:*] 0]
create_bd_cell -type ip -vlnv $mb_vlnv microblaze_0

apply_bd_automation -rule xilinx.com:bd_rule:microblaze -config { \
    preset "Microcontroller" \
    local_mem "128KB" \
    ecc "None" \
    cache "None" \
    debug_module "Debug Only" \
    axi_periph "Enabled" \
    axi_intc "0" \
    clk "New Clocking Wizard (100 MHz)" \
} [get_bd_cells microblaze_0]

# Ensure single-ended 100 MHz clock and active-low reset match Arty A7-35T (E3, C2)
set_property -dict [list \
    CONFIG.PRIM_SOURCE {Single_ended_clock_capable_pin} \
    CONFIG.PRIM_IN_FREQ {100.000} \
    CONFIG.RESET_TYPE {ACTIVE_LOW} \
] [get_bd_cells clk_wiz_1]

# Replace auto-created clock/reset ports with exact XDC port names (CLK100MHZ, ck_rst)
foreach p [get_bd_ports -quiet] {
    delete_bd_objs $p
}

set clk_port [create_bd_port -dir I -type clk -freq_hz 100000000 CLK100MHZ]
set rst_port [create_bd_port -dir I -type rst ck_rst]
set_property CONFIG.POLARITY ACTIVE_LOW $rst_port

connect_bd_net $clk_port [get_bd_pins clk_wiz_1/clk_in1]
connect_bd_net $rst_port [get_bd_pins clk_wiz_1/resetn]
connect_bd_net $rst_port [get_bd_pins rst_clk_wiz_1_100M/ext_reset_in]

# 2. AXI UARTLite (115200 baud, 8N1) -> USB-UART
set uart_vlnv [lindex [get_ipdefs *xilinx.com:ip:axi_uartlite:*] 0]
create_bd_cell -type ip -vlnv $uart_vlnv axi_uartlite_0
set_property -dict [list CONFIG.C_BAUDRATE {115200} CONFIG.C_DATA_BITS {8} CONFIG.C_USE_PARITY {0}] [get_bd_cells axi_uartlite_0]

apply_bd_automation -rule xilinx.com:bd_rule:axi4 -config { \
    Clk_master {/clk_wiz_1/clk_out1 (100 MHz)} \
    Clk_slave {Auto} \
    Clk_xbar {Auto} \
    Master {/microblaze_0 (Periph)} \
    Slave {/axi_uartlite_0/S_AXI} \
    ddr_seg {Auto} \
    intc_ip {New AXI Interconnect} \
    master_apm {0} \
} [get_bd_intf_pins axi_uartlite_0/S_AXI]

make_bd_intf_pins_external -name uart_rtl [get_bd_intf_pins axi_uartlite_0/UART]

# 3. AXI GPIO Inputs: sw_btn[1:0] (SW0 + BTN0)
set gpio_vlnv [lindex [get_ipdefs *xilinx.com:ip:axi_gpio:*] 0]
create_bd_cell -type ip -vlnv $gpio_vlnv axi_gpio_in
set_property -dict [list CONFIG.C_GPIO_WIDTH {2} CONFIG.C_ALL_INPUTS {1}] [get_bd_cells axi_gpio_in]

apply_bd_automation -rule xilinx.com:bd_rule:axi4 -config { \
    Clk_master {/clk_wiz_1/clk_out1 (100 MHz)} \
    Clk_slave {Auto} \
    Clk_xbar {Auto} \
    Master {/microblaze_0 (Periph)} \
    Slave {/axi_gpio_in/S_AXI} \
    ddr_seg {Auto} \
    intc_ip {Auto} \
    master_apm {0} \
} [get_bd_intf_pins axi_gpio_in/S_AXI]

set sw_btn_port [create_bd_port -dir I -from 1 -to 0 sw_btn]
connect_bd_net $sw_btn_port [get_bd_pins axi_gpio_in/gpio_io_i]

# 4. AXI GPIO Outputs: led0_rgb[2:0] (Red, Green, Blue)
create_bd_cell -type ip -vlnv $gpio_vlnv axi_gpio_led
set_property -dict [list CONFIG.C_GPIO_WIDTH {3} CONFIG.C_ALL_OUTPUTS {1}] [get_bd_cells axi_gpio_led]

apply_bd_automation -rule xilinx.com:bd_rule:axi4 -config { \
    Clk_master {/clk_wiz_1/clk_out1 (100 MHz)} \
    Clk_slave {Auto} \
    Clk_xbar {Auto} \
    Master {/microblaze_0 (Periph)} \
    Slave {/axi_gpio_led/S_AXI} \
    ddr_seg {Auto} \
    intc_ip {Auto} \
    master_apm {0} \
} [get_bd_intf_pins axi_gpio_led/S_AXI]

set led_port [create_bd_port -dir O -from 2 -to 0 led0_rgb]
connect_bd_net $led_port [get_bd_pins axi_gpio_led/gpio_io_o]

# 5. Validate, Wrap, Build Bitstream, Export XSA
validate_bd_design
save_bd_design

set bd_file [get_files design_1.bd]
set_property synth_checkpoint_mode None $bd_file
make_wrapper -files $bd_file -top
add_files -norecurse [file join [file dirname $bd_file] hdl design_1_wrapper.v]
set_property top design_1_wrapper [current_fileset]
update_compile_order -fileset sources_1

launch_runs impl_1 -to_step write_bitstream -jobs 1
wait_on_run impl_1

set xsa_out [file join $build_dir "arty_bms.xsa"]
write_hw_platform -fixed -include_bit -force -file $xsa_out
if {$work_dir ne $build_dir} {
    file copy -force $xsa_out [file join $work_dir "arty_bms.xsa"]
}
puts "SUCCESS: Module 1 complete -> $xsa_out generated!"

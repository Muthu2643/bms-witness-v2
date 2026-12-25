# v2.0 Hardware Platform: MicroBlaze + Pure-RTL BMS Witness IP + On-Chip XADC (Vivado 2026.2)
# Build in C:/bms_build_v2 with single-threaded in-process flow (avoids Windows helper crash & low-RAM OOM).
set_param general.maxThreads 1

set work_dir  [file normalize [pwd]]
set build_dir [file normalize "C:/bms_build_v2"]
file mkdir $build_dir
file mkdir [file join $build_dir "rtl"]

if {$work_dir ne $build_dir} {
    file copy -force [file join $work_dir "arty_a7_35t_v2.xdc"] [file join $build_dir "arty_a7_35t_v2.xdc"]
    foreach f [glob -directory [file join $work_dir "rtl"] "*.v" "*.mem"] {
        if {[file tail $f] ne "tb_bms_v2.v"} {
            file copy -force $f [file join $build_dir "rtl" [file tail $f]]
        }
    }
}

set proj_name "arty_bms_v2_hw"
set proj_dir  [file join $build_dir $proj_name]
set part_name "xc7a35ticsg324-1L"

create_project $proj_name $proj_dir -part $part_name -force
add_files -fileset constrs_1 -norecurse [file join $build_dir "arty_a7_35t_v2.xdc"]

# Add pure Verilog RTL modules and quantized TinyML .mem weight files
set rtl_files [list \
    [file join $build_dir "rtl" "sha256_rtl_core.v"] \
    [file join $build_dir "rtl" "hw_safety_trip.v"] \
    [file join $build_dir "rtl" "hw_witness_gate.v"] \
    [file join $build_dir "rtl" "tinyml_dsp_accel.v"] \
    [file join $build_dir "rtl" "axi_bms_witness_ip.v"] \
]
add_files -norecurse $rtl_files
foreach mf [glob -directory [file join $build_dir "rtl"] "*.mem"] {
    add_files -norecurse $mf
}
update_compile_order -fileset sources_1

create_bd_design "design_1"

# 1. MicroBlaze Thin Bridge (128 KB BRAM, 100 MHz Clocking Wizard)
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

set_property -dict [list \
    CONFIG.PRIM_SOURCE {Single_ended_clock_capable_pin} \
    CONFIG.PRIM_IN_FREQ {100.000} \
    CONFIG.RESET_TYPE {ACTIVE_LOW} \
] [get_bd_cells clk_wiz_1]

foreach p [get_bd_ports -quiet] {
    delete_bd_objs $p
}

set clk_port [create_bd_port -dir I -type clk -freq_hz 100000000 CLK100MHZ]
set rst_port [create_bd_port -dir I -type rst ck_rst]
set_property CONFIG.POLARITY ACTIVE_LOW $rst_port

connect_bd_net $clk_port [get_bd_pins clk_wiz_1/clk_in1]
connect_bd_net $rst_port [get_bd_pins clk_wiz_1/resetn]
connect_bd_net $rst_port [get_bd_pins rst_clk_wiz_1_100M/ext_reset_in]

# 2. AXI UARTLite (115200 baud, 8N1)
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

# 3. On-Chip XADC (1 MSPS internal die temperature bus -> hardware trip monitor)
set xadc_vlnv [lindex [get_ipdefs *xilinx.com:ip:xadc_wiz:*] 0]
create_bd_cell -type ip -vlnv $xadc_vlnv xadc_wiz_0
set_property -dict [list \
    CONFIG.ENABLE_TEMP_BUS {true} \
    CONFIG.CHANNEL_ENABLE_TEMPERATURE {true} \
    CONFIG.SEQUENCER_MODE {Continuous} \
    CONFIG.XADC_STARUP_SELECTION {channel_sequencer} \
] [get_bd_cells xadc_wiz_0]

apply_bd_automation -rule xilinx.com:bd_rule:axi4 -config { \
    Clk_master {/clk_wiz_1/clk_out1 (100 MHz)} \
    Clk_slave {Auto} \
    Clk_xbar {Auto} \
    Master {/microblaze_0 (Periph)} \
    Slave {/xadc_wiz_0/s_axi_lite} \
    ddr_seg {Auto} \
    intc_ip {Auto} \
    master_apm {0} \
} [get_bd_intf_pins xadc_wiz_0/s_axi_lite]

set const_vlnv [lindex [get_ipdefs *xilinx.com:ip:xlconstant:*] 0]
create_bd_cell -type ip -vlnv $const_vlnv xlconstant_0
set_property -dict [list CONFIG.CONST_WIDTH {1} CONFIG.CONST_VAL {0}] [get_bd_cells xlconstant_0]
connect_bd_net [get_bd_pins xlconstant_0/dout] [get_bd_pins xadc_wiz_0/vp_in]
connect_bd_net [get_bd_pins xlconstant_0/dout] [get_bd_pins xadc_wiz_0/vn_in]

# 4. Custom Pure-RTL BMS Witness IP (TinyML + Safety Trip + Witness Gate + SHA-256)
create_bd_cell -type module -reference axi_bms_witness_ip axi_bms_witness_ip_0

apply_bd_automation -rule xilinx.com:bd_rule:axi4 -config { \
    Clk_master {/clk_wiz_1/clk_out1 (100 MHz)} \
    Clk_slave {Auto} \
    Clk_xbar {Auto} \
    Master {/microblaze_0 (Periph)} \
    Slave {/axi_bms_witness_ip_0/s_axi} \
    ddr_seg {Auto} \
    intc_ip {Auto} \
    master_apm {0} \
} [get_bd_intf_pins axi_bms_witness_ip_0/s_axi]

# Wire XADC live 12-bit temperature bus + physical board pins directly to RTL IP
connect_bd_net [get_bd_pins xadc_wiz_0/temp_out] [get_bd_pins axi_bms_witness_ip_0/xadc_temp_raw]

set sw0_port  [create_bd_port -dir I sw0]
set btn0_port [create_bd_port -dir I btn0]
set led_port  [create_bd_port -dir O -from 2 -to 0 led0_rgb]
set trip_port [create_bd_port -dir O trip_pin_out]

connect_bd_net $sw0_port  [get_bd_pins axi_bms_witness_ip_0/sw0_force_lie]
connect_bd_net $btn0_port [get_bd_pins axi_bms_witness_ip_0/btn0_reset]
connect_bd_net $led_port  [get_bd_pins axi_bms_witness_ip_0/led0_rgb]
connect_bd_net $trip_port [get_bd_pins axi_bms_witness_ip_0/trip_pin_out]

# Lower fabric clock from 100 MHz to 80 MHz (12.5 ns period) so TinyML MAC tree meets WNS > 0 cleanly
set_property -dict [list CONFIG.CLKOUT1_REQUESTED_OUT_FREQ {80.000}] [get_bd_cells clk_wiz_1]

# 5. Validate, Wrap, In-Process Synth -> Place -> Route -> Reports -> Bitstream -> XSA
validate_bd_design
save_bd_design

set bd_file [get_files design_1.bd]
set_property synth_checkpoint_mode None $bd_file
generate_target all $bd_file
make_wrapper -files $bd_file -top
add_files -norecurse [file join [file dirname $bd_file] hdl design_1_wrapper.v]
set_property top design_1_wrapper [current_fileset]
update_compile_order -fileset sources_1

# Run single-process synth/impl directly (bypasses parallel_synth_helper_nanogen.exe crash)
synth_design -top design_1_wrapper -part $part_name
opt_design
place_design
route_design

report_utilization    -file [file join $build_dir "utilization_v2.rpt"]
report_timing_summary -file [file join $build_dir "timing_v2.rpt"]
report_power          -file [file join $build_dir "power_v2.rpt"]

set bit_out [file join $build_dir "arty_bms_v2.bit"]
write_bitstream -force $bit_out

set xsa_out [file join $build_dir "arty_bms_v2.xsa"]
if {[catch {write_hw_platform -fixed -include_bit -force -file $xsa_out} err]} {
    puts "Note: retrying write_hw_platform without -include_bit ($err)"
    write_hw_platform -fixed -force -file $xsa_out
}
if {$work_dir ne $build_dir} {
    file copy -force $xsa_out [file join $work_dir "arty_bms_v2.xsa"]
}
puts "SUCCESS: v2.0 Vivado Build Complete -> $xsa_out & $bit_out!"

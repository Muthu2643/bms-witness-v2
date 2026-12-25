## Clock signal (100 MHz, Pin E3 - clk_wiz_1 auto-derives clock constraint)
set_property -dict { PACKAGE_PIN E3 IOSTANDARD LVCMOS33 } [get_ports { CLK100MHZ }];

## Active-low Reset (ck_rst, Pin C2)
set_property -dict { PACKAGE_PIN C2 IOSTANDARD LVCMOS33 } [get_ports { ck_rst }];

## USB-UART (J10: A9 = RX into FPGA, D10 = TX out of FPGA)
set_property -dict { PACKAGE_PIN A9  IOSTANDARD LVCMOS33 } [get_ports { uart_rtl_rxd }];
set_property -dict { PACKAGE_PIN D10 IOSTANDARD LVCMOS33 } [get_ports { uart_rtl_txd }];

## Hardware Security Controls: SW0 (A8 = Force Lie), BTN0 (D9 = Hardware Lock Reset)
set_property -dict { PACKAGE_PIN A8 IOSTANDARD LVCMOS33 } [get_ports { sw0 }];
set_property -dict { PACKAGE_PIN D9 IOSTANDARD LVCMOS33 } [get_ports { btn0 }];

## RGB LED0 driven directly by RTL hw_witness_gate: [0]=Red (G6), [1]=Green (F6), [2]=Blue (E1)
set_property -dict { PACKAGE_PIN G6 IOSTANDARD LVCMOS33 } [get_ports { led0_rgb[0] }];
set_property -dict { PACKAGE_PIN F6 IOSTANDARD LVCMOS33 } [get_ports { led0_rgb[1] }];
set_property -dict { PACKAGE_PIN E1 IOSTANDARD LVCMOS33 } [get_ports { led0_rgb[2] }];

## Dedicated Hardware Fault-Trip LED (LD4 = Pin H5 on Arty A7-35T)
set_property -dict { PACKAGE_PIN H5 IOSTANDARD LVCMOS33 } [get_ports { trip_pin_out }];

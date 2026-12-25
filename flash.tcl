# Flash bitstream and run MicroBlaze ELF via xsdb
connect
after 500
puts [targets]
targets -set -nocase -filter {name =~ "*xc7a35t*"}
fpga -file C:/bms_build/arty_bms_hw/arty_bms_hw.runs/impl_1/design_1_wrapper.bit
after 500
targets -set -filter {name =~ "MicroBlaze*#0"}
rst -processor
dow C:/bms_build/vitis_ws/bms_witness_app/build/bms_witness_app.elf
con
exit

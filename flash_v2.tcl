# Flash v2.0 Bitstream + MicroBlaze ELF onto Digilent Arty A7-35T via XSDB
connect
targets -set -nocase -filter {name =~ "*xc7a35t*"}
fpga -file C:/bms_build_v2/arty_bms_v2.bit
targets -set -nocase -filter {name =~ "*microblaze*#0"}
rst -processor
dow C:/bms_build_v2/vitis_ws/bms_witness_v2_app/build/bms_witness_v2_app.elf
con
exit

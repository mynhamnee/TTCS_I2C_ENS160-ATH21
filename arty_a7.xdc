# Digilent Arty A7-35T, active-low reset, external I2C pull-ups to 3.3 V
set_property -dict {PACKAGE_PIN E3 IOSTANDARD LVCMOS33} [get_ports clk]
create_clock -name sys_clk -period 10.000 [get_ports clk]
set_property -dict {PACKAGE_PIN C2 IOSTANDARD LVCMOS33} [get_ports reset_n]
# JA1 SDA, JA2 SCL
set_property -dict {PACKAGE_PIN G13 IOSTANDARD LVCMOS33} [get_ports sda]
set_property -dict {PACKAGE_PIN B11 IOSTANDARD LVCMOS33} [get_ports scl]
set_property -dict {PACKAGE_PIN H5 IOSTANDARD LVCMOS33} [get_ports {led[0]}]
set_property -dict {PACKAGE_PIN J5 IOSTANDARD LVCMOS33} [get_ports {led[1]}]
set_property -dict {PACKAGE_PIN T9 IOSTANDARD LVCMOS33} [get_ports {led[2]}]
set_property -dict {PACKAGE_PIN T10 IOSTANDARD LVCMOS33} [get_ports {led[3]}]

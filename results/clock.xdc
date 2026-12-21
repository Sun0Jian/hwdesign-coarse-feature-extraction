# Primary clock for the handwritten feature_stream IP.
# This create_clock command is shared by Vivado XDC and nextpnr's SDC reader.
create_clock -period 10.000 [get_ports clk]

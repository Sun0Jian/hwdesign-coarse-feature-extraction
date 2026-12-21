# Optional Vivado out-of-context timing of the handwritten pipeline.
# Only paths clocked by clk at both ends are checked here.
set root [file normalize [file join [file dirname [info script]] ..]]
cd $root
set out [file join $root build xc7]
file mkdir $out
set part xc7z020clg400-1
read_verilog -sv rtl/feature_stream.sv
read_xdc results/clock.xdc
synth_design -top feature_stream -part $part -generic PIPE=1 -mode out_of_context
set clocks [get_clocks -of_objects [get_ports clk]]
if {[llength $clocks] != 1 || [get_property PERIOD $clocks] != 10.0} {
    error "Expected exactly one 10 ns clock on clk"
}
opt_design
place_design
route_design
report_route_status -file [file join $out route_status.rpt]
report_timing_summary -delay_type min_max -report_unconstrained -max_paths 5 \
    -file [file join $out timing_summary.rpt]
report_utilization -file [file join $out utilization.rpt]
set clock [get_clocks -of_objects [get_ports clk]]
foreach delay_type {max min} {
    set path [get_timing_paths -from $clock -to $clock -delay_type $delay_type -max_paths 1]
    if {[llength $path] != 1} {error "Missing $delay_type timing path"}
    set slack [get_property SLACK $path]
    puts "$part PIPE=1 $delay_type slack $slack ns"
    if {![string is double -strict $slack] || $slack < 0} {
        error "Internal $delay_type timing did not meet 10 ns"
    }
}

# Run from scripts/run_vitis.sh with a dedicated build directory for each top.
set root [file normalize [file join [file dirname [info script]] ..]]
set top $::env(FE_TOP)
set mode $::env(FE_MODE)
if {$top ni {feature_base feature_pipe}} {error "Unknown kernel"}
if {$mode ni {normal stalls}} {error "Unknown co-simulation mode"}
cd $root
open_project -reset [file join $root build vitis $mode $top]
set_top $top
set inc "-I$root/src -I$root/tests"
add_files [file join $root src features.cpp] -cflags $inc
add_files -tb [file join $root tests kernel_tb.cpp] -cflags "$inc -DFE_TOP=$top"
add_files -tb [file join $root build hls_vectors.txt]
open_solution -reset sol -flow_target vivado
set_part {xc7z020clg400-1}
create_clock -period 10 -name default
csim_design -clean
csynth_design
if {$mode eq "stalls"} {
    cosim_design -rtl verilog -random_stall
} else {
    cosim_design -rtl verilog
}
exit

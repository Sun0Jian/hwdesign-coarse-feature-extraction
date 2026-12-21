# Development and integration record

The [initial plan](initial_plan.md) fixes the feature definition and host contract. The [README](../README.md) describes the implementation and measured scope.

| Step | Acceptance check | Evidence |
|---|---|---|
| 1. Specify the record | A step and its reverse collide. Alternating samples give a different variation. Maximum values fit the allocated fields. | [Python reference](../tests/vectors.py) and [run summary](../results/verification.txt) |
| 2. Establish the baseline | One C++ loop returns the expected status, values and output count on every job. | [C++ testbench](../tests/kernel_tb.cpp) and [native results](../results/verification.txt) |
| 3. Integrate reader, difference, reducer and writer | Unit tests verify each boundary. Both tops reproduce all words using 20-bit accumulators. | [Stage tests](../tests/stages.cpp) and [typed simulation](../results/ap_types.txt) |
| 4. Exercise bounded hardware | Run both ready/valid implementations with and without stalls. Check overlap, reset recovery and final completion. | [RTL](../rtl/feature_stream.sv), [driver](../tests/rtl_tb.cpp) and [transcripts](../results/verification.txt) |
| 5. Evaluate the hardware | Map both cores to the same XC7 library. Replay every test after synthesis. Compare latency, steady period and area. | [Cycles](../results/cycles.csv), [area](../results/resources.csv) and [interpretation](../results/README.md) |
| 6. Evaluate the vendor memory interface | Pending. Run Vitis on both kernels, inspect loop reports and verify memory behavior in ordinary and stalled C/RTL co-simulation. | [Vitis driver](../scripts/run_vitis.sh) and [Tcl flow](../scripts/hls.tcl) |

## Scope relative to the proposal

The original proposal called for measurements from the HLS-generated design. The available build environment had no Vitis installation. To measure actual hardware behavior, I added a synthesizable SystemVerilog implementation with the same arithmetic, block boundaries and record layout. Its explicit queue capacities let the testbench force a blocked pipeline, check recovery and measure which reads overlap writes. A single-store baseline uses the same external stream protocol for comparison.

The SystemVerilog datapath has been synthesized and simulated before and after mapping. The C++ tops have passed software tests. Vendor-generated AXI behavior, HLS loop scheduling and clock closure remain open. These require separate evidence. Neither board deployment nor a scientific prediction model is claimed.

## Possible extensions

- For a regular 3D scalar grid, first define whether variation includes neighbors across tile boundaries. A raster scan can reuse the previous sample, row and plane for the three spatial differences. Measure the additional buffering per grid size before adopting it.
- For a narrow serial input, explore a bit-serial accumulator. Carry and comparison state must persist across bits. Compare area and complete samples per second at the same precision. The current design handles a whole 16-bit sample per input beat.

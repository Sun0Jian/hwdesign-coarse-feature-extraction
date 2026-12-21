# Development and integration record

The final IP is the [SystemVerilog stream core](../rtl/feature_stream.sv), evaluated with `PIPE=0` and `PIPE=1`. The [README](../README.md) defines the delivered hardware and the scope of its measurements.

## Completed milestones

| Step | Acceptance check | Evidence |
|---|---|---|
| 1. Specify the record | A step and its reverse collide. Alternating samples give a different variation. Maximum values fit the allocated fields. | [Python reference](../tests/vectors.py) and [run summary](../results/verification.txt) |
| 2. Check the C++ baseline | One C++ loop returns the expected status, values and output count on every job. | [C++ testbench](../tests/kernel_tb.cpp) and [native results](../results/verification.txt) |
| 3. Integrate the four C++ stages | Unit tests verify each boundary. Both C++ kernels reproduce all words using 20-bit accumulators in CPU simulation. | [Stage tests](../tests/stages.cpp) and [typed simulation](../results/ap_types.txt) |
| 4. Verify the RTL controller and datapath | Run both ready/valid implementations with and without stalls. Check overlap, reset recovery and final completion. | [RTL](../rtl/feature_stream.sv), [driver](../tests/rtl_tb.cpp) and [transcripts](../results/verification.txt) |
| 5. Evaluate the RTL and mapped netlists | Map both cores to the same XC7 library. Replay every test after synthesis. Compare latency, steady period and area. | [Cycles](../results/cycles.csv), [area](../results/resources.csv) and [interpretation](../results/README.md) |
| 6. Test the clock constraint | Route both RTL configurations on ECP5 and check internal register timing at 100 MHz. | [Constraint](../results/clock.xdc) and [routed report](../results/timing/route.rpt) |

## Why the design changed

The [historical plan](initial_plan.md) proposed generating hardware from C++ with Vitis HLS and measuring the design through AXI memory ports. Vitis was unavailable in the build environment. I implemented the stream core directly in SystemVerilog to test whether the pipeline could keep accepting samples while it wrote earlier results. Both RTL variants expose the same ready/valid interface, so the testbench can control input gaps and sink stalls independently of memory latency.

The feature definitions, record layout, block boundaries and limits on N stayed the same. The host interface changed. A controller now sends a count and exchanges samples and records with the core. The controller or an external DMA adapter handles memory transfers. The [C++ implementations](../src/features.cpp) retain the original memory interface directives and provide a separate check of the arithmetic.

For 65,536 samples with no stalls, the [RTL testbench](../tests/rtl_tb.cpp) counted 4,095 cycles with both an input and an output transfer in the pipeline and zero in the baseline. This directly tests the overlap the design set out to achieve. [Measured results](../results/README.md) cover these stream interfaces and the mapped logic.

## Future work

- Synthesize both supplementary HLS kernels in Vitis and run C/RTL co-simulation with and without AXI stalls. Compare achieved loop II, timing estimates and resource use against the original goals. The [optional procedure](testbench.md#future-work) defines these experiments.
- Run the [Vivado XC7Z020 timing flow](../scripts/xc7_timing.tcl) and check internal setup and hold with the same 10 ns constraint. The completed ECP5 route provides timing evidence for that device only.
- For a regular 3D scalar grid, first define whether variation includes neighbors across tile boundaries. A raster scan can reuse the previous sample, row and plane for the three spatial differences. Measure the additional buffering per grid size before adopting it.
- For a narrow serial input, explore a bit-serial accumulator. Carry and comparison state must persist across bits. Compare area and complete samples per second at the same precision. The current design handles a whole 16-bit sample per input beat.

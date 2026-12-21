# Verification plan and acceptance criteria

## Reference and traffic

[tests/vectors.py](../tests/vectors.py) computes each expected result from a 16-element slice using Python integer arithmetic, a floor division, extrema and adjacent differences. A separate sample-by-sample implementation checks that result before writing vectors. Each feature is an integer, so the checker requires an exact match on **all 64 bits**, including the padding. The rounding error in the mean is less than one input unit. There is no numerical tolerance in the tests.

The vector file contains a name, N and status per command, followed by one row of 16 samples and a decimal expected word per valid block. Invalid jobs have no payload. The [reader](../tests/jobs.hpp) requires an END marker so a truncated file cannot pass as normal completion.

| Test set | Blocks | Failure it targets |
|---|---:|---|
| Directed cases over six valid jobs | 13 | Step vs alternating, reversal, a repeated job, opposite constant blocks, extrema in the final sample, upward and downward ramps |
| Random throughput sweep, seed 9143 | 4,369 | Counts and completion for N of 16, 256, 4,096 and 65,536 |
| All 16-position patterns over {0, 16} | 65,536 | Placement of transitions and every possible two-level order |
| Random full-width inputs, seed 6463 | 10,000 | Unsigned subtraction, truncation, extrema and packing |
| Four extreme patterns | 4 | All zero, all 65,535, both phases of maximum-amplitude alternation |

Each full pass has **29 valid jobs, 1,278,752 samples and 79,922 expected records**. The two-level sweep is exhaustive only over that alphabet. Eight invalid counts interrupt the valid jobs. They are 0, 1, 15, 17, 65,535, 65,537, 65,552 and 4,294,967,295. The 65,552 case detects a missing upper bound even when the count is a multiple of 16.

## RTL verification

`make sim` runs the [SystemVerilog core](../rtl/feature_stream.sv) as the baseline and the pipeline. `make synth` maps both configurations to XC7 cells. `make gates` runs the same driver on those netlists and compares the transcripts with the RTL runs. See the [recorded checks](../results/verification.txt) and [cycle counts](../results/cycles.csv).

[rtl_tb.cpp](../tests/rtl_tb.cpp) runs the full suite on each RTL variant, then on each mapped netlist, once with continuous traffic and once with gaps and backpressure. Both designs see the same pseudorandom availability sequence for a given length. A Mersenne Twister seeded with `20261221 + N` offers new input about four cycles in five. A blocked source holds the same valid beat. The sink refuses data for cycles 1–96, then asserts ready about three cycles in four.

- Count handshakes, hold output data and last stable while blocked and compare every valid output to its reference. Check that 16 input beats have arrived for each new record.
- Reject additional input after N even if the source offers a canary. Require exactly N/16 words and assert last only on the final one. Check completion on that transfer and verify return to idle.
- Fail on premature completion, any error during a legal job or a timeout at `4*N + 2048` cycles. Require invalid commands to flag both done and error without data transfer.
- Separately start a 256-sample job, stop the sink for 90 cycles, check propagation back to the source and reset the blocked core. Require an empty idle interface before the regular suite.
- With continuous traffic, check first and last cycle, period, input gaps and simultaneous handshakes against the expected schedules in the [results](../results/README.md). The pipeline must accept one sample per cycle without gaps under these conditions. Require the mapped and RTL transcripts to agree exactly.

## Stage activity and budget checks

`make activity` runs a separate [SystemVerilog test](../tests/stage_tb.sv) with a 5 ns half-period. It drives a ramp from 0 to 65,535 with the sink always ready. It counts input handshakes, both internal FIFO pops and output handshakes. For each zero-based block `b`, the expected mean is `16b + 7`. The expected range and total variation are both 15.

The test timestamps rising edges using `$time`. The [schedule](../results/evaluation.txt) must show inputs every 10 ns and outputs every 160 ns. The first output is due at 190 ns and the last at 655,390 ns after the command. These checks test the cycle schedule in a functional simulator.

`make evaluate` runs the full regression, activity test and ECP5 route. The [checker](../scripts/evaluate.py) compares the internal counters to [cycles.csv](../results/cycles.csv) and checks both Yosys XC7 mappings against the [fixed area limits](../results/README.md#resource-budget). A missed transfer, exceeded resource cap or sub-100 MHz ECP5 internal clock fails the build.

## Routed timing

`make timing` runs [the timing script](../scripts/route.py) separately on `PIPE=0` and `PIPE=1`. It uses nextpnr-ecp5 with the [10 ns clock constraint](../results/clock.xdc) and checks the final JSON timing data against the reported critical path. The threshold for the internal clock is 100 MHz. The completed route is on ECP5, independently of the XC7 resource mapping. The [report](../results/timing/route.rpt) includes the tool versions, source hashes and timing excerpts. The native JSON files contain the full path segments. Intermediate files stay in `build/route/`.

The optional [`make xc7-timing` flow](../scripts/xc7_timing.tcl) uses Vivado to implement the RTL pipeline out of context on `xc7z020clg400-1`. It reads the same constraint and checks the worst setup and hold paths between registers on `clk`. Review `build/xc7/route_status.rpt` and `build/xc7/timing_summary.rpt` after a run. This flow was not run, so the requirement for XC7-specific timing evidence remains unmet.

No Vitis step runs under `make all`, `make evaluate` or `make timing`.

## Supplementary CPU tests

1. `make host` runs [module checks](../tests/stages.cpp) on the reader, pair generator, reducer and writer. They check token order, exact queue consumption, reset of the first difference, the contribution of the last sample, and an unchanged sentinel after the final store. Invalid counts are also passed to both tops with null pointers.
2. [kernel_tb.cpp](../tests/kernel_tb.cpp) invokes one top per executable and checks return status plus every output slot. Unwritten slots must retain a poison value with nonzero padding bits, including the whole buffer on rejected jobs. Reusing the arrays and mixing jobs tests state isolation. The portable host path uses 32-bit accumulators and CPU queues.
3. `make test-ap` runs the same cases through the `ap_uint<20>` and `hls::stream` branch. The [captured run](../results/ap_types.txt) used the C++ simulation headers distributed with hls4ml 1.3.1. This CPU check exercises the limited widths. FIFO occupancy and clock scheduling are tested separately in RTL.

To reproduce step 3 after `make host` with the same headers, run the following from the repository root. Only the simulation headers are needed.

```bash
python -m pip download --no-deps --only-binary=:all: hls4ml==1.3.1 -d build
python -m zipfile -e build/hls4ml-1.3.1-py3-none-any.whl build/aplib
make test-ap AP_INCLUDE="$PWD/build/aplib/hls4ml/templates/vivado/ap_types"
```

## Future work

### Vitis synthesis and C/RTL co-simulation

These optional experiments would evaluate the AXI interfaces and loop scheduling of the [supplementary C++ kernels](../src/features.cpp). They have not been run. All [hardware measurements](../results/README.md) come from the handwritten RTL, its XC7 mapping and its separate ECP5 route.

The [Tcl flow](../scripts/hls.tcl) targets `xc7z020clg400-1` with a 10 ns constraint. To try it on an NYU EDA server, use the [course environment](https://sdrangan.github.io/hwdesign/docs/support/nyuremote/launching.html) and run these commands from the repository root in a path without spaces.

```bash
module load /home/shared/modules/xilinx
make vitis
make vitis-stalls
```

The [driver](../scripts/run_vitis.sh) requests C simulation, synthesis and Verilog co-simulation for each kernel. The second target adds random AXI stalls. The `--quick` vectors retain the directed cases, throughput sweep, upper and lower size limits and eight rejections. They include 10 valid jobs, 70,112 samples and 4,382 expected records.

After both kernels pass in a given mode, the script collects reports under `results/vitis/normal/` or `results/vitis/stalls/`. Inspect the reported II, latency, estimated clock period, resource use and co-simulation status before drawing conclusions about the memory interface.

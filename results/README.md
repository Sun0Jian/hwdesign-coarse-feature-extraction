# Evaluation of the SystemVerilog stream core

## Goal versus result

The hardware under test is [`rtl/feature_stream.sv`](../rtl/feature_stream.sv), with `PIPE=1` for the pipeline and `PIPE=0` for comparison. The throughput goals apply to the pipeline under continuous input and a ready receiver. The clock requirement is **100 MHz (10.000 ns)**. The [constraint file](clock.xdc), [post-route report](timing/route.rpt) and [automated comparison](evaluation.txt) are included with these results.

| Metric | Acceptance requirement | Pipeline measurement | Decision |
|---|---|---|---|
| RTL input throughput | 1 accepted sample/clock, 100 MSamples/s during input at 100 MHz | Consecutive transfers every 10 ns, zero input gaps | **MET** |
| RTL output throughput | 1 record/16 clocks, 6.25 Mrecords/s after startup at 100 MHz | First at 190 ns, then every 160 ns | **MET** |
| RTL job latency | ≤N + 3 cycles, including fill and drain | 19, 259, 4,099 and 65,539 cycles across all four sizes | **MET** |
| ECP5 post-route internal clock | Fmax ≥100 MHz, period ≤10 ns | 113.135 MHz estimated maximum, 8.839 ns critical path | **MET** |
| XC7 LUT1–6 budget | ≤448 primitives | 344, leaving 104 | **MET** |
| XC7 flip-flop budget | ≤364 | 335, leaving 29 | **MET** |
| XC7 CARRY4 budget | ≤86 | 43, leaving 43 | **MET** |
| XC7 BRAM / DSP budget | 0 / 0 | 0 RAMB18, 0 RAMB36 and 0 DSP48 | **MET** |
| Original XC7Z020 clock evidence | Routed setup and hold at 100 MHz on `xc7z020clg400-1` | No XC7 route available | **UNMET** |

**Scope.** MET means the relevant check passed. UNMET refers to missing evidence for the original XC7 clock requirement. Verilator measures transfer times in simulation. Yosys reports XC7 mapped resources. nextpnr estimates register timing from a separate routed ECP5 implementation. [`src/features.cpp`](../src/features.cpp) is supplementary CPU-tested code. Vitis synthesis and C/RTL co-simulation were not run.

## Routed clock test

[`make timing`](../Makefile) uses [Yosys and nextpnr-ecp5](../scripts/route.py) on the same SystemVerilog source for both configurations. The device is a Lattice ECP5 LFE5U-25F, CABGA381, speed grade 6. Both runs used seed 1, one thread and automatic pin placement. The [10 ns constraint](clock.xdc) sets the period on `clk`. The [report](timing/route.rpt) shows the tool accepted 100 MHz, completed routing and evaluated the final paths.

| Native route report | Goal | Register path | Margin to 10 ns | Estimated Fmax | Decision |
|---|---:|---:|---:|---:|---|
| [Baseline](timing/base.json) | ≥100 MHz | 8.433 ns | +1.567 ns | 118.582 MHz | MET |
| [Pipeline](timing/pipe.json) | ≥100 MHz | 8.839 ns | +1.161 ns | 113.135 MHz | MET |

The pipeline’s longest register path runs from the pair FIFO to the output data register. Logic takes about 3.90 ns and routing takes 4.94 ns. The period margin is `10.000 − 8.839 = 1.161 ns`. Both configurations meet the internal frequency target in this run. At a common 100 MHz clock, the pipeline gains throughput by eliminating store gaps, even though the baseline has a higher estimated maximum clock.

The ECP5 mapping used 411 combinational cells and 182 flip-flops for the baseline, and 536 combinational cells and 335 flip-flops for the pipeline. Both used zero DP16KD blocks and zero MULT18X18D multipliers. The XC7 budget uses the separate Yosys LUT1–6 mapping because the two families count logic differently.

The frequency test covers rising-edge register paths only. External delay budgets and board pins were unspecified. The longest input-to-register path in the pipeline was 10.573 ns. An external source launching data every 10 ns would require interface timing analysis and might require an input register. No board I/O rate or XC7 timing closure follows from the internal clock result.

## Functional verification

The [transcript](verification.txt) records the tool versions, checksums and counts. In each traffic mode, each core produced **79,922 correct records from 1,278,752 samples**, rejected eight invalid requests and recovered from a reset under backpressure. Each XC7 netlist replay matched the corresponding RTL transcript. [Testbench details](../plans/testbench.md#rtl-verification) describe the checks.

A step from zero to 16 and an alternating sequence have the same mean and range, yet their variations are 16 and 240. Reversing the step preserves all three features. The summary therefore loses direction. At maximum batch size it reduces 131,072 input bytes to 32,768 output bytes.

## Timing convention and evidence of overlap

[cycles.csv](cycles.csv) reports rising edges after command acceptance, from the first possible input cycle through the final output transfer. A command itself adds one edge. In the clean runs valid and ready are continuously available at the source and sink. An input gap counts a cycle without an input handshake while input remains. The `simultaneous_io` column counts cycles with both an input and an output handshake.

| Unstalled measure | Baseline | Pipeline |
|---|---:|---:|
| First output cycle | 17 | 19 |
| Cycles per subsequent record | 17 | 16 |
| Last output cycle for B = N/16 | N + B | N + 3 |
| Input gaps at N = 65,536 | 4,095 | 0 |
| Overlapping input and output transfers at N = 65,536 | 0 | 4,095 |
| Samples per cycle at N = 65,536 | 0.941176 | 0.999954 |
| Equivalent MSamples/s at a common 100 MHz, including drain | 94.118 | 99.995 |

On cycle 19 of a continuous multi-block job, the pipeline writes the first result, reduces sample 17, forms the pair for sample 18 and accepts sample 19. Its three registered FIFO boundaries delay the first result by two cycles relative to the single-store baseline. Thereafter it saves a cycle per additional block. The schedules tie at 48 samples and the pipeline wins from 64 onward. The testbench checks both the period and simultaneous transfers. A single block has no measurable period, and stalled transfers need not have a constant period. Those CSV fields are blank.

The maximum clean run saves 4,093 of 69,632 cycles, or 5.88%. At equal clock frequency the throughput gain is `69,632 / 65,539 − 1 ≈ 6.25%`. The comparison assumes that both endpoints keep up.

## Stage activity and job latency

The [activity test](../tests/stage_tb.sv) sends 65,536 consecutive samples to `PIPE=1` with the sink always ready. It counts a stage as active when a token transfers on that edge. The [measured counts](evaluation.txt) match the estimates for `B = N/16` blocks.

| Stage | Event counted | Estimated active cycles | Measured active cycles | First edge | Last edge |
|---|---|---:|---:|---:|---:|
| Reader | Accepted input sample | N | 65,536 | 1 | 65,536 |
| Difference | Sample FIFO pop | N | 65,536 | 2 | 65,537 |
| Reducer | Pair FIFO pop | N | 65,536 | 3 | 65,538 |
| Writer | Output handshake | B | 4,096 | 19 | 65,539 |

**Why the job takes N + 3 cycles.** The reader takes sample `i` on edge `i`. The first registered FIFO makes it available to the difference stage on `i + 1`. The second presents the pair to the reducer on `i + 2`. When `i` is the last sample of a block, the reducer enqueues the completed record. The third FIFO presents that record to the writer on `i + 3`.

For block `b`, counting from one, the output edge is `16b + 3`. The first is `16 + 3 = 19`. The last is `19 + 16(B − 1) = N + 3 = 65,539` for the largest job. **The record period is 16 cycles.** The three extra edges occur once per job. Stalls can extend both intervals.

All four stages transferred on the same edge **4,095 times**. Only the final output came after input stopped. The three sample stages overlap for almost the full job. Adding their active cycles would count the same edges several times. The writer can transfer a word on a ready edge, but receives only one per block. Under these conditions, the single-sample datapath sets the rate. More FIFO capacity can absorb temporary stalls. Sustaining more than one sample per edge would require wider input and parallel arithmetic.

The [timestamp check](evaluation.txt) measured the last input at 655,360 ns and the last output at 655,390 ns after the command. The 30 ns difference is the three-cycle drain. The simulated full-job rate is `65,536 / 655.390 µs = 99.995 MSamples/s`. The 100 MSamples/s input target applies while the source is feeding samples.

## Backpressure

| N | Baseline cycles | Pipeline cycles | Pipeline concurrent transfers |
|---:|---:|---:|---:|
| 16 | 97 | 97 | 0 |
| 256 | 405 | 354 | 10 |
| 4,096 | 5,498 | 5,195 | 203 |
| 65,536 | 86,701 | 82,172 | 3,256 |

The initial pause delays both first transfers to cycle 97. For the largest job, the source offered a pending sample but could not transfer it on 4,584 baseline cycles and 39 pipeline cycles. The pipeline also saw 1,417 cycles with a valid output and no sink acceptance. The two counts can overlap. They cannot be added to estimate total delay. These are reproducible stream stalls with one seed per test length. No DRAM controller or AXI bus model is included.

## Resource budget

The [proposal](../plans/initial_plan.md) set no numerical area budget. During evaluation I chose a fixed replication budget. One way to hide the baseline’s output cycle would be to send alternate blocks to two baseline cores. That gives a useful cost ceiling for one pipeline. The [checker](../scripts/evaluate.py) fixes each logic budget at twice the [measured baseline](xc7_base.json), excluding any dispatch or output selection logic. For example, 2 × 224 = 448 LUTs and 2 × 182 = 364 flip-flops. This is an estimate for replication. Only the individual baseline and pipeline were synthesized.

The design uses short register queues, shifts, comparisons and add/subtract operations. The budget reserves all DSPs and block RAM for other IP.

The [Makefile](../Makefile) uses `synth_xilinx -family xc7 -top feature_stream -flatten -noiopad -noclkbuf` with PIPE set to 0 or 1, followed by `check -assert`. The [baseline](xc7_base.json) and [pipeline](xc7_pipe.json) files contain Yosys statistics. [resources.csv](resources.csv) totals the LUT1 through LUT6 primitives, FD flip-flops, carry cells, DSPs and block RAMs.

| Resource | Baseline | Budget per core | Pipeline | Pipeline headroom | Decision |
|---|---:|---:|---:|---:|---|
| LUT1 through LUT6 | 224 | 448 | 344 | 104 | PASS |
| Flip-flops | 182 | 364 | 335 | 29 | PASS |
| CARRY4 | 43 | 86 | 43 | 43 | PASS |
| Block RAM (RAMB18 and RAMB36) | 0 | 0 | 0 | 0 | PASS |
| DSP48 | 0 | 0 | 0 | 0 | PASS |

Flip-flops have the least headroom among the nonzero budgets. The pipeline uses 335/364 FFs (92.0%) and 344/448 LUTs (76.8%). It costs 153 extra FFs and 120 extra LUTs to remove the baseline’s input gaps. The smaller core is a better fit for isolated blocks. LUT counts are raw logic primitives before physical packing. The figures exclude clock buffers, I/O pads and external AXI adapters.

## Measurement limits

The XC7 mapped netlists ran with cell timing disabled. Their functional checks and area counts are independent of the ECP5 route. The [optional Vivado script](../scripts/xc7_timing.tcl) targets the original XC7Z020 with the shared constraint. It has not been run. Clock closure on that device requires its own routed timing report.

The [C++ checks](ap_types.txt) exercise 20-bit arithmetic on the CPU. The proposed AXI memory system, HLS loop II and board operation remain [future work](../plans/testbench.md#future-work).

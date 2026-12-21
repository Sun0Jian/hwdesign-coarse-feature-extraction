# Evaluation of the SystemVerilog stream core

## What was tested

The measurements compare the baseline (`PIPE=0`) and pipeline (`PIPE=1`) of the same handwritten [SystemVerilog core](../rtl/feature_stream.sv). Both configurations use the [ready/valid interface](../plans/modules.md#rtl-interface). The [transcript](verification.txt) records tool versions, source and vector checksums, and transfer counts in each traffic mode. See the [RTL tests](../plans/testbench.md#rtl-verification) for the pass criteria.

Each RTL implementation produced **79,922 correct records from 1,278,752 samples** in each traffic mode, rejected eight invalid requests and recovered after a synchronous reset during backpressure. Each mapped netlist passed the same checks with an identical transcript. These are functional simulations. They cover the tested jobs and stall sequences, without proving all possible input and timing combinations.

The matched examples show why the third feature matters. For eight zeros followed by eight 16s, variation is 16. Alternating the two values gives 240. Both input blocks have mean 8 and range 16. Reversing the step yields the original record. Variation preserves the amount of change here, while losing its direction. At the maximum batch size the 131,072 input bytes produce 32,768 output bytes. Prediction accuracy for a particular physical system requires separate evaluation.

## Goals and results

[`make evaluate`](../Makefile) checks the schedule and resources of the stream core. The [generated report](evaluation.txt) shows the budget, count, remaining capacity and status for every resource in both configurations. The continuous-stream goals apply to `PIPE=1`. The baseline provides the comparison.

| Goal | Acceptance condition | Pipeline result | Decision |
|---|---|---|---|
| Sample throughput | One accepted input per clock until N | Zero input gaps at N = 16, 256, 4,096 and 65,536 | PASS |
| Output rate | One word per 16 accepted samples, period 16 under continuous traffic | 4,096 words in the largest job, period 16 in every multi-block clean run | PASS |
| Pipeline latency | First output on edge 19, final output on edge `N + 3` | Final edges 19, 259, 4,099 and 65,539 | PASS |
| XC7 resource budget | ≤448 LUTs, ≤364 FFs, ≤86 CARRY4s, zero BRAM and DSP | 344 LUTs, 335 FFs, 43 CARRY4s, zero BRAM and DSP | PASS |
| Clock target | Meet setup and hold after routing at 100 MHz (10 ns) | No routed timing report for `xc7z020clg400-1` | UNVERIFIED |

The [initial plan](../plans/initial_plan.md) specified the sample rate and a 100 MHz target. The three-cycle overhead follows from the implemented pipeline. The area budget below was added during evaluation. A clock pass requires separate physical timing evidence.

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
| Projected MSamples/s **if** both run at 100 MHz | 94.118 | 99.995 |

On cycle 19 of a continuous multi-block job, the pipeline writes the first result, reduces sample 17, forms the pair for sample 18 and accepts sample 19. Its three registered FIFO boundaries delay the first result by two cycles relative to the single-store baseline. Thereafter it saves a cycle per additional block. The schedules tie at 48 samples and the pipeline wins from 64 onward. The testbench checks both the period and simultaneous transfers. A single block has no measurable period, and stalled transfers need not have a constant period. Those CSV fields are blank.

The maximum clean run saves 4,093 of 69,632 cycles, or 5.88%. At equal clock frequency, throughput increases by 6.25% because it scales with the inverse cycle count. A slower routed pipeline clock could erase that gain. At this length its clock must exceed about 94.12% of the baseline clock for higher throughput.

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

## Backpressure

| N | Baseline cycles | Pipeline cycles | Pipeline concurrent transfers |
|---:|---:|---:|---:|
| 16 | 97 | 97 | 0 |
| 256 | 405 | 354 | 10 |
| 4,096 | 5,498 | 5,195 | 203 |
| 65,536 | 86,701 | 82,172 | 3,256 |

The initial pause delays both first transfers to cycle 97. For the largest job, the source offered a pending sample but could not transfer it on 4,584 baseline cycles and 39 pipeline cycles. The pipeline also saw 1,417 cycles with a valid output and no sink acceptance. The two counts can overlap. They cannot be added to estimate total delay. These are reproducible stream stalls with one seed per test length. No DRAM controller or AXI bus model is included.

## Resource budget

One way to hide the baseline’s output cycle would be to send alternate blocks to two baseline cores. That gives a useful cost ceiling for one pipeline. The [checker](../scripts/evaluate.py) fixes each logic budget at twice the [measured baseline](xc7_base.json), excluding any dispatch or output selection logic. For example, 2 × 224 = 448 LUTs and 2 × 182 = 364 flip-flops. This is an estimate for replication. Only the individual baseline and pipeline were synthesized.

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

The mapped netlists were simulated with Xilinx cell models and timing disabled. The measured rates are in samples or records per cycle. At the target frequency the largest clean job would sustain `100 × 65,536 / 65,539 = 99.995` million samples per second. The calculation includes pipeline fill and drain. It cannot show that the device meets 10 ns. No placement, routing, timing closure, board performance or memory bandwidth measurement is claimed.

The [supplementary C++ tests](ap_types.txt) check the arithmetic with 20-bit accumulators on the CPU. Vitis synthesis, measurement of HLS loop II and AXI C/RTL co-simulation are [future work](../plans/testbench.md#future-work).

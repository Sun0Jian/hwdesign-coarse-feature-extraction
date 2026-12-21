# Evaluation of the SystemVerilog stream core

## What was tested

The measurements compare the baseline (`PIPE=0`) and pipeline (`PIPE=1`) of the same handwritten [SystemVerilog core](../rtl/feature_stream.sv). Both configurations use the [ready/valid interface](../plans/modules.md#rtl-interface). The [transcript](verification.txt) records tool versions, source and vector checksums, and transfer counts in each traffic mode. See the [RTL tests](../plans/testbench.md#rtl-verification) for the pass criteria.

Each RTL implementation produced **79,922 correct records from 1,278,752 samples** in each traffic mode, rejected eight invalid requests and recovered after a synchronous reset during backpressure. Each mapped netlist passed the same checks with an identical transcript. These are functional simulations. They cover the tested jobs and stall sequences, without proving all possible input and timing combinations.

The matched examples show why the third feature matters. For eight zeros followed by eight 16s, variation is 16. Alternating the two values gives 240. Both input blocks have mean 8 and range 16. Reversing the step yields the original record. Variation preserves the amount of change here, while losing its direction. At the maximum batch size the 131,072 input bytes produce 32,768 output bytes. Prediction accuracy for a particular physical system requires separate evaluation.

## Timing convention and evidence of overlap

[cycles.csv](cycles.csv) reports rising edges after command acceptance, from the first possible input cycle through the final output transfer. A command itself adds one edge. In the clean runs valid and ready are continuously available at the source and sink. An input gap counts a cycle without an input handshake while input remains. The overlap column counts a simultaneous input and output handshake.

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

## Backpressure

| N | Baseline cycles | Pipeline cycles | Pipeline concurrent transfers |
|---:|---:|---:|---:|
| 16 | 97 | 97 | 0 |
| 256 | 405 | 354 | 10 |
| 4,096 | 5,498 | 5,195 | 203 |
| 65,536 | 86,701 | 82,172 | 3,256 |

The initial pause delays both first transfers to cycle 97. For the largest job, the source offered a pending sample but could not transfer it on 4,584 baseline cycles and 39 pipeline cycles. The pipeline also saw 1,417 cycles with a valid output and no sink acceptance. The two counts can overlap. They cannot be added to estimate total delay. These are reproducible stream stalls with one seed per test length. No DRAM controller or AXI bus model is included.

## Synthesis and interpretation

The [Makefile](../Makefile) uses `synth_xilinx -family xc7 -top feature_stream -flatten -noiopad -noclkbuf` with PIPE set to 0 or 1, followed by `check -assert`. The [baseline](xc7_base.json) and [pipeline](xc7_pipe.json) files contain Yosys statistics. [resources.csv](resources.csv) totals the LUT1 through LUT6 primitives, FD flip-flops, carry cells, DSPs and block RAMs.

| Mapped primitives | Baseline | Pipeline | Increase |
|---|---:|---:|---:|
| LUT1 through LUT6 | 224 | 344 | 120 |
| Flip-flops | 182 | 335 | 153 |
| CARRY4 | 43 | 43 | 0 |
| DSP48 / RAMB18 / RAMB36 | 0 / 0 / 0 | 0 / 0 / 0 | 0 |

The pipeline spends more registers and control logic on queuing to sustain continuous input. The simpler version is a better fit when area dominates or the source already sends isolated blocks. A right shift implements division by 16, and no multiplier or full-block storage is required. LUT counts are raw logic primitives before physical packing. The figures exclude clock buffers, I/O pads and external AXI adapters.

## Measurement limits

The mapped netlists were simulated with Xilinx cell models and timing disabled. The measured rates are in samples or records per cycle. Multiplying by 100 MHz gives a throughput projection at the assumed clock. No placement, routing, timing closure, board performance or memory bandwidth measurement is claimed.

The [supplementary C++ tests](ap_types.txt) check the arithmetic with 20-bit accumulators on the CPU. Vitis HLS synthesis, achieved loop II and AXI C/RTL co-simulation are [future work](../plans/testbench.md#future-work).

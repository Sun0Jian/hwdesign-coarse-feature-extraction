# Streaming Coarse Feature Extraction

Jian Sun, NYU Advanced Hardware Design, Fall 2026. Individual project with instructor approval.

**The final hardware is the handwritten SystemVerilog [`feature_stream` core](rtl/feature_stream.sv).** It accepts one unsigned 16-bit sample at a time. Every 16 samples it emits a 64-bit record containing the mean, range and total variation. Variation distinguishes a single step from rapid switching even when the two signals have the same mean and range.

With continuous input and a ready receiver, the pipeline accepted one sample per clock and produced one record every 16 clocks. For 65,536 samples it took **65,539 cycles** versus **69,632 cycles** for the baseline. The extra buffering and control cost 120 LUT primitives and 153 flip-flops.

## Goals and results

The table summarizes the [measured results](results/evaluation.txt) for the handwritten pipeline (`PIPE=1`). N is the number of input samples. Cycle targets assume a continuous source and a ready sink.

| Metric | Goal or budget | Observed result | Status |
|---|---|---|---|
| Input throughput | 1 sample per clock (input II = 1) | 65,536 consecutive transfers, zero gaps | **PASS** |
| Output cadence | 1 record every 16 cycles after startup | First on cycle 19, then every 16 cycles | **PASS** |
| Job latency | `N + 3` cycles | 65,539 cycles at maximum N. All four lengths match | **PASS** |
| LUT1–6 / flip-flops | ≤448 / ≤364 | 344 / 335 | **PASS** |
| CARRY4 / BRAM / DSP | ≤86 / 0 / 0 | 43 / 0 / 0 | **PASS** |
| Physical clock | 100 MHz (10 ns) on XC7Z020 | No post-route timing report | **UNVERIFIED** |

The original plan set no numeric area cap. For this evaluation, the budget is twice the cost of one baseline core. The [results report](results/README.md#resource-budget) explains the choice and the remaining headroom. The [stage measurements](results/README.md#stage-activity-and-job-latency) explain why the pipeline adds only three cycles to the input length.

## Final RTL implementation

Both configurations use the same [command and ready/valid ports](plans/modules.md#rtl-interface). A controller supplies the sample count, streams the samples and drains the records. The core signals completion after the final output transfer and rejects invalid counts before any input transfer.

| Configuration | Schedule | Hardware evidence |
|---|---|---|
| `PIPE=0` · baseline | Pause input for each output transfer | [XC7 synthesis](results/xc7_base.json) |
| `PIPE=1` · pipeline (default) | Overlap reading, differencing, reduction and writing through three two-entry FIFOs | [XC7 synthesis](results/xc7_pipe.json) |

[Verilator tests](results/verification.txt) checked both RTL configurations before and after Yosys mapped them to Xilinx 7-series cells. Each passed 79,922 record comparisons per traffic mode. The [cycle counts](results/cycles.csv) and [resource counts](results/resources.csv) cover the stream core. External memory, AXI adapters and physical timing are outside those measurements.

The [historical proposal](plans/initial_plan.md) described an HLS memory interface. Using explicit RTL queues made it possible to measure overlap and test backpressure directly. The [design history](plans/milestones.md#why-the-design-changed) explains the change and the role of the supplementary C++ kernels.

## Data and arithmetic

A job has a sample count `N`, a multiple of 16 from 16 through 65,536 inclusive. The design rejects other counts before consuming input. Each block uses samples `x[0]` through `x[15]` in arrival order. It contains 15 differences. There is no difference across blocks.

| Record field | Unsigned value | Bound |
|---|---|---|
| 15…0 | `sum(x) >> 4`, rounded down | 65,535 |
| 31…16 | `max(x) - min(x)` | 65,535 |
| 63…32 | `sum(abs(x[i] - x[i-1]) for i in 1..15)` | 983,025 |

The sum can reach 1,048,560. Both accumulators fit in 20 bits. Bits 63…52 stay zero. Each record takes 8 bytes for 32 bytes of input, a 75% reduction in stored payload. The reader still consumes all input bytes. The representation is lossy.

| Input block | Mean | Range | Variation |
|---|---:|---:|---:|
| Eight zeros, then eight 16s | 8 | 16 | 16 |
| Eight repetitions of 0, 16 | 8 | 16 | 240 |
| Eight 16s, then eight zeros | 8 | 16 | 16 |

Reversing the first block preserves the whole record. A downstream task that needs transition direction would need an additional feature.

## RTL pipeline

```mermaid
flowchart TD
    R["Reader"] -->|"16-bit sample every cycle"| D["Difference"]
    D -->|"32-bit sample and absolute change every cycle"| A["Reducer"]
    A -->|"64-bit record every 16 cycles"| W["Writer"]
```

Rates in the diagram apply to `PIPE=1` in steady state without stalls. The reader and writer count successful transfers. The difference stage retains the previous sample. The reducer updates two sums and both extrema in parallel and includes the last sample before emitting a record. The [module description](plans/modules.md) explains how each stage handles a blocked receiver.

## RTL results

Cycle 1 is the first data edge after the command. The measurement ends on the last output handshake. Both cores see continuous valid input and a ready sink here.

| Samples | Records | Baseline cycles | Pipeline cycles | Pipeline cycles with simultaneous input and output |
|---:|---:|---:|---:|---:|
| 16 | 1 | 17 | 19 | 0 |
| 256 | 16 | 272 | 259 | 15 |
| 4,096 | 256 | 4,352 | 4,099 | 255 |
| 65,536 | 4,096 | 69,632 | 65,539 | 4,095 |

On a continuous stream, the baseline accepts 16 samples and uses one more cycle to transfer the result. The pipeline takes `N + 3` cycles. On the largest test, 4,095 of its 4,096 output transfers coincided with new input samples. At equal clock rates, this gives **6.25% more samples per second** on that batch. For a single block the baseline wins by two cycles. With [input gaps and output stalls](plans/testbench.md#rtl-verification), the largest run took 86,701 cycles for the baseline and 82,172 for the pipeline.

| XC7 mapped core | LUT1–6 | FF | CARRY4 | BRAM | DSP |
|---|---:|---:|---:|---:|---:|
| [Baseline](results/xc7_base.json) | 224 | 182 | 43 | 0 | 0 |
| [Pipeline](results/xc7_pipe.json) | 344 | 335 | 43 | 0 | 0 |

The short queues use registers. The smaller baseline suits sources that can pause between blocks. The [100 MHz throughput estimates](results/README.md#measurement-limits) are projections at the target clock.

## Reproduce the RTL results

`make all` runs RTL simulation, synthesis, netlist checks, portable C++ tests and the [performance and resource checks](scripts/evaluate.py). It needs no Vitis installation or vendor headers.

Use Linux, GNU Make, a C++20 compiler, Python 3, Verilator 5 and Yosys with XC7 cell models. The following commands reproduce the tested tool set on x86-64 Linux from the repository root. The wheel-based build used Python 3.12, GCC 14 and GNU Make 4.4.1. Verilator uses C++20 coroutines for the separate SystemVerilog activity test. No SystemC library is needed.

```bash
python3 -m venv .venv
source .venv/bin/activate
python -m pip install --no-deps verilator==5.54.0
python -m pip install yowasp-yosys==0.72.0.0.post1310
make -j2 all VERILATOR=verilator-cli YOSYS=yowasp-yosys
```

With native Verilator and Yosys, run `make -j2 all`. If needed, set `XC7_CELLS` to the matching Yosys `xilinx/cells_sim.v`. Build products go in `build/`. Run `make clean` to remove that directory. The [Makefile](Makefile) provides separate targets.

| Target | Action |
|---|---|
| `make host` | Generate deterministic Python vectors, test modules and run both C++ tops with standard queues |
| `make sim` | Run both RTL designs with continuous traffic, gaps, downstream stalls and an abort |
| `make synth` | Map both RTL designs to Xilinx 7-series cells in Yosys |
| `make gates` | Simulate both mapped netlists and compare their transcripts with the RTL runs |
| `make activity` | Count the four stages’ transfers in an independent [RTL test](tests/stage_tb.sv) |
| `make all` or `make evaluate` | Run the tests, rebuild [cycle and area tables](scripts/reports.py) and check the goals in [evaluation.txt](results/evaluation.txt) |

## Supplementary HLS implementation

The [C++ kernels](src/features.cpp) implement the same record format as the RTL. Both the single-loop and DATAFLOW versions passed [native tests](results/verification.txt) and [CPU tests with 20-bit accumulators](results/ap_types.txt). The [testbench instructions](plans/testbench.md#supplementary-cpu-tests) cover the optional `make test-ap` target. The AXI4 and AXI4-Lite directives apply only to these kernels.

## Future work

Vitis HLS synthesis and C/RTL co-simulation would test the memory-mapped kernels, including their behavior under AXI stalls. These experiments have not been run. The [optional Vitis procedure](plans/testbench.md#future-work) includes commands and parameters. Other extensions include [3D neighborhoods and bit-serial arithmetic](plans/milestones.md#future-work).

## Design record

- [Historical plan](plans/initial_plan.md) and [completed milestones](plans/milestones.md) trace the change from the original proposal to the final RTL.
- [Module definitions](plans/modules.md) cover the hardware and host interfaces. [Testbench](plans/testbench.md) describes the oracle and acceptance checks.
- [Course project](https://sdrangan.github.io/hwdesign/docs/projects/), [detailed plan](https://sdrangan.github.io/hwdesign/docs/projects/plan.html) and [final submission](https://sdrangan.github.io/hwdesign/docs/projects/final.html).

AI assistance supported planning, coding, testing and documentation. The checked-in test transcripts and synthesis reports identify which experiments ran.

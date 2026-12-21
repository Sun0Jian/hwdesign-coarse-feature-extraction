# Streaming Coarse Feature Extraction

Jian Sun, NYU Advanced Hardware Design, Fall 2026. Individual project with instructor approval.

**The final IP is [`rtl/feature_stream.sv`](rtl/feature_stream.sv).** It accepts one unsigned 16-bit sample at a time. Every 16 samples it emits a 64-bit word containing the mean, range and total variation. The variation distinguishes a step from rapid switching when the mean and range are identical.

[`src/features.cpp`](src/features.cpp) is **supplementary C++**. It passed CPU tests. Vitis HLS synthesis and C/RTL co-simulation have not been run. All hardware results below come from the handwritten SystemVerilog.

## Throughput goals, clock requirement and resource budget

The pipeline (`PIPE=1`) must accept one sample per cycle and produce one record every 16 cycles under continuous traffic with a ready sink. The clock requirement is **100 MHz**, or **10.000 ns** per cycle. [`results/clock.xdc`](results/clock.xdc) sets the clock used during place and route. See the [routed timing report](results/timing/route.rpt), [automated checks](results/evaluation.txt) and [goal-by-goal evaluation](results/README.md#goal-versus-result).

| Metric and test | Required goal or budget | Pipeline result | Verdict |
|---|---|---|---|
| Input throughput, RTL | 1 sample/clock, 100 MSamples/s at 100 MHz | 65,536 transfers 10 ns apart, zero gaps | **MET** |
| Output throughput, RTL | 1 record/16 clocks, 6.25 Mrecords/s at 100 MHz | 4,096 records, 160 ns apart after startup | **MET** |
| Batch time, 65,536 samples | ≤65,539 clocks at 10 ns | 65,539 clocks, 655.390 µs in simulation | **MET** |
| Internal clock, routed ECP5 | ≥100 MHz | 113.135 MHz estimated maximum, 8.839 ns path | **MET** |
| XC7 LUT1–6 | ≤448 | 344 | **MET** |
| XC7 flip-flops | ≤364 | 335 | **MET** |
| XC7 CARRY4 | ≤86 | 43 | **MET** |
| XC7 block RAM and DSP | 0 of each | 0 of each | **MET** |
| Original XC7Z020 timing evidence | Post-route setup and hold at 100 MHz | No Vivado route for this device | **UNMET** |

Both RTL configurations passed the XC7 resource budget. The limits, fixed during evaluation at twice the original baseline cost, are 448 LUTs, 364 flip-flops, 86 carry cells, zero BRAM and zero DSP. [Resource calculations](results/README.md#resource-budget) show the derivation. Yosys mapped the core to XC7 for area. A separate nextpnr run routed the same RTL on an ECP5-25F for the internal clock test. **XC7 timing remains untested.** The ECP5 report covers register paths. It cannot establish board I/O timing or a measured board data rate.

## Final RTL implementation

Both configurations use the same [command and ready/valid ports](plans/modules.md#rtl-interface). A controller supplies the sample count, streams the samples and drains the records. The core signals completion after the final output transfer and rejects invalid counts before any input transfer.

| Configuration | Schedule | Hardware evidence |
|---|---|---|
| `PIPE=0` · baseline | Pause input for each output transfer | [XC7 synthesis](results/xc7_base.json) |
| `PIPE=1` · pipeline (default) | Overlap reading, differencing, reduction and writing through three two-entry FIFOs | [XC7 synthesis](results/xc7_pipe.json) |

[Verilator tests](results/verification.txt) checked both RTL configurations before and after Yosys mapped them to Xilinx 7-series cells. Each passed 79,922 record comparisons per traffic mode. The [cycle counts](results/cycles.csv) and [XC7 resource counts](results/resources.csv) cover only the stream core. External memory and AXI adapters are outside the measurement boundary.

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

The pipeline spends 120 additional LUTs and 153 additional flip-flops to remove input gaps. The smaller baseline suits isolated blocks. [Stage activity](results/README.md#stage-activity-and-job-latency) explains the three extra cycles per batch. The [timing comparison](results/README.md#routed-clock-test) explains why faster throughput at the same clock can coexist with a lower maximum clock.

## Reproduce the RTL results

`make all` runs RTL simulation, XC7 synthesis and functional netlist tests, ECP5 place and route, portable C++ tests and the [goal checks](scripts/evaluate.py). The default flow uses open-source tools.

Use Linux, GNU Make, a C++20 compiler, Python 3, Verilator 5, Yosys with XC7 cell models and nextpnr-ecp5. The following commands reproduce the tested tool set on x86-64 Linux from the repository root. The wheel-based build used Python 3.12, GCC 14 and GNU Make 4.4.1. Verilator uses C++20 coroutines for the separate SystemVerilog activity test. No SystemC library is needed.

```bash
python3 -m venv .venv
source .venv/bin/activate
python -m pip install --no-deps verilator==5.54.0
python -m pip install yowasp-yosys==0.72.0.0.post1310 yowasp-nextpnr-ecp5==0.11.1.0.post826
make -j2 all VERILATOR=verilator-cli YOSYS=yowasp-yosys NEXTPNR=yowasp-nextpnr-ecp5
```

With native Verilator, Yosys and nextpnr-ecp5, run `make -j2 all`. If needed, set `XC7_CELLS` to the matching Yosys `xilinx/cells_sim.v`. Build products go in `build/`. Run `make clean` to remove that directory. The [Makefile](Makefile) provides separate targets.

| Target | Action |
|---|---|
| `make host` | Generate deterministic Python vectors, test modules and run both C++ tops with standard queues |
| `make sim` | Run both RTL designs with continuous traffic, gaps, downstream stalls and an abort |
| `make synth` | Map both RTL designs to Xilinx 7-series cells in Yosys |
| `make gates` | Simulate both mapped netlists and compare their transcripts with the RTL runs |
| `make activity` | Measure stage transfers and timestamps with the [10 ns RTL test](tests/stage_tb.sv) |
| `make timing` | Route both configurations on ECP5 with the [shared clock constraint](results/clock.xdc) and regenerate the [timing report](results/timing/route.rpt) |
| `make all` or `make evaluate` | Run the tests, rebuild [cycle and area tables](scripts/reports.py) and check the goals in [evaluation.txt](results/evaluation.txt) |

A separate `make xc7-timing` target is available for [Vivado out-of-context implementation](scripts/xc7_timing.tcl). It requires Vivado, uses the same clock constraint and writes reports to `build/xc7/`. This optional run has not been performed.

## Supplementary HLS implementation

The [C++ kernels](src/features.cpp) implement the same record format as the RTL. Both the single-loop and DATAFLOW versions passed [native tests](results/verification.txt) and [CPU tests with 20-bit accumulators](results/ap_types.txt). The [testbench instructions](plans/testbench.md#supplementary-cpu-tests) cover the optional `make test-ap` target. The AXI4 and AXI4-Lite directives apply only to these kernels.

## Future work

Vitis HLS synthesis and C/RTL co-simulation would test the memory-mapped kernels, including their behavior under AXI stalls. These experiments have not been run. The [optional Vitis procedure](plans/testbench.md#future-work) includes commands and parameters. Other extensions include [3D neighborhoods and bit-serial arithmetic](plans/milestones.md#future-work).

## Design record

- [Historical plan](plans/initial_plan.md) and [completed milestones](plans/milestones.md) trace the change from the original proposal to the final RTL.
- [Module definitions](plans/modules.md) cover the hardware and host interfaces. [Testbench](plans/testbench.md) describes the oracle and acceptance checks.
- [Course project](https://sdrangan.github.io/hwdesign/docs/projects/), [detailed plan](https://sdrangan.github.io/hwdesign/docs/projects/plan.html) and [final submission](https://sdrangan.github.io/hwdesign/docs/projects/final.html).

AI assistance supported planning, coding, testing and documentation. The checked-in test transcripts and synthesis reports identify which experiments ran.

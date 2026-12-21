# Streaming Coarse Feature Extraction

Jian Sun, NYU Advanced Hardware Design, Fall 2026. Individual project with instructor approval.

A sensor that switches once and one that switches fifteen times can have the same histogram. This accelerator accepts one unsigned 16-bit sample at a time. Every 16 samples it emits a 64-bit word containing the mean, range and total variation. **The pipelined RTL accepted a sample every cycle and produced a record every 16 cycles** in a continuous, unstalled simulation. At 65,536 samples it took 65,539 cycles, compared with 69,632 for the baseline. The extra buffering cost 120 LUT primitives and 153 flip-flops.

## What runs

| Implementation | Interface | Evidence |
|---|---|---|
| [Single-loop and four-task HLS C++](src/features.cpp) | Two AXI4 memory masters, AXI4-Lite control in the HLS source | [Native tests](results/verification.txt) and [20-bit C++ tests](results/ap_types.txt) against the Python reference |
| [Handwritten SystemVerilog](rtl/feature_stream.sv), PIPE=0 and PIPE=1 | Counted command, ready/valid input and output, completion and error | [Verilator tests](results/verification.txt), [cycle counts](results/cycles.csv), [XC7 synthesis](results/resources.csv) and mapped functional simulation |

The two implementations share the same record format and test vectors. The RTL implements the stream datapath and job controller directly. Its cycle and area results exclude external memory and AXI adapters. The Vitis flow targets `xc7z020clg400-1` with a 10 ns clock. **Vitis synthesis, vendor C/RTL co-simulation and timing closure remain unverified.** The measured hardware results below come from the SystemVerilog implementation. No board deployment is assumed.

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

## Architecture

```mermaid
flowchart LR
    R["Reader"] -->|"16-bit sample"| D["Difference"]
    D -->|"32-bit sample and absolute change"| A["Reducer"]
    A -->|"64-bit record per 16 samples"| W["Writer"]
```

The reader and writer count handshakes. The difference stage retains one prior sample. The reducer updates two sums and both extrema in parallel and uses the updated values on the last sample. Each internal FIFO holds two tokens. The first two links target one token per cycle. The writer receives one record every 16 cycles in steady state. Buffering lets it transfer a result while the reader accepts the next block. See the [interface contract, schedules and backpressure behavior](plans/modules.md).

## Results

Cycle 1 is the first data edge after the command. The measurement ends on the last output handshake. Both cores see continuous valid input and a ready sink here.

| Samples | Records | Baseline cycles | Pipeline cycles | Pipeline cycles with simultaneous input and output |
|---:|---:|---:|---:|---:|
| 16 | 1 | 17 | 19 | 0 |
| 256 | 16 | 272 | 259 | 15 |
| 4,096 | 256 | 4,352 | 4,099 | 255 |
| 65,536 | 4,096 | 69,632 | 65,539 | 4,095 |

The baseline accepts 16 samples, then spends one cycle writing. The pipeline adds three cycles to the input length and overlaps every store except the last with another input on the largest test. At equal clock rate, this gives **6.25% more samples per second** on that batch. For a single block the baseline wins by two cycles. Under the specified stalls the largest run took 86,701 cycles for the baseline and 82,172 for the pipeline.

| XC7 mapped core | LUT1–6 | FF | CARRY4 | BRAM | DSP |
|---|---:|---:|---:|---:|---:|
| [Baseline](results/xc7_base.json) | 224 | 182 | 43 | 0 | 0 |
| [Pipeline](results/xc7_pipe.json) | 344 | 335 | 43 | 0 | 0 |

The short queues use registers. The pipeline is attractive when a continuous source cannot pause for a store. The baseline saves logic on short jobs or when the source can pause. [Results and limitations](results/README.md) explain the measurement boundaries, stall experiment and 100 MHz projections.

## Reproduce

Use Linux, GNU Make, a C++ compiler, Python 3, Verilator 5 and Yosys with XC7 cell models. The following commands reproduce the tested tool set on x86-64 Linux from the repository root. The wheel-based build used Python 3.12, GCC 14 and GNU Make 4.4.1. The testbench uses C++ only, so it does not need SystemC.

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
| `make all` | Run all four steps and regenerate the portable results with [reports.py](scripts/reports.py) |
| `make test-ap AP_INCLUDE=/path/to/headers` | Exercise the HLS type branch with `ap_int.h` and `hls_stream.h` on the CPU |

### Vitis on an NYU EDA server

From the repo root, in a path without spaces, use the [course environment](https://sdrangan.github.io/hwdesign/docs/support/nyuremote/launching.html) and run the following commands.

```bash
module load /home/shared/modules/xilinx
make vitis
make vitis-stalls
```

[run_vitis.sh](scripts/run_vitis.sh) invokes [hls.tcl](scripts/hls.tcl) for each top, checks for passing Verilog co-simulation and collects reports under `results/vitis/normal/` or `results/vitis/stalls/`. The second target enables random AXI stalls. Inspect the reports before publishing any vendor numbers. The HLS test uses 10 valid and 8 invalid calls, including the maximum length. [Test details](plans/testbench.md) explain how this differs from the full regression.

## Design record

- [Original proposal](plans/initial_plan.md) records the intended scope. [Milestones](plans/milestones.md) distinguish the completed implementation from the remaining vendor checks.
- [Module definitions](plans/modules.md) cover the hardware and host interfaces. [Testbench](plans/testbench.md) describes the oracle and acceptance checks.
- [Course project](https://sdrangan.github.io/hwdesign/docs/projects/), [detailed plan](https://sdrangan.github.io/hwdesign/docs/projects/plan.html) and [final submission](https://sdrangan.github.io/hwdesign/docs/projects/final.html).

AI assistance supported planning, coding, testing and documentation. The checked-in test transcripts and synthesis reports identify which experiments ran.

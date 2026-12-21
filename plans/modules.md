# Module definitions and integration

**Final hardware.** [`rtl/feature_stream.sv`](../rtl/feature_stream.sv) defines the entire measured IP. [`src/features.cpp`](../src/features.cpp) is supplementary C++ for CPU comparison only. Its AXI directives and HLS loops were not synthesized or co-simulated in Vitis.

## Evaluation requirements

With an always-ready receiver, the pipeline must accept a 16-bit sample on each 10 ns clock and emit one 64-bit word every 16 clocks after startup. The throughput targets are 100 million samples/s while reading and 6.25 million records/s in steady state. Internal post-route timing must support at least 100 MHz. The XC7 area limits are 448 LUT1–6 primitives, 364 flip-flops, 86 CARRY4s, zero block RAMs and zero DSPs. The [evaluation](../results/README.md#goal-versus-result) distinguishes the XC7 area measurements from the ECP5 register timing test.

## RTL interface

Both the baseline (`PIPE=0`) and pipeline (`PIPE=1`) use the command and data ports below. Each transfer occurs on a rising edge with both valid and ready high.

| Ports | Contract |
|---|---|
| `clk, rst` | Rising edge, active-high synchronous reset. Abort the current job and flush all queued tokens. Discard partial outputs before restarting |
| `cmd_valid, cmd_ready, cmd_n[31:0]` | A handshake latches N while idle. An invalid request pulses `error` and `done` together and transfers no payload |
| `s_valid, s_ready, s_data[15:0]` | An input transfer consumes one unsigned sample. The source holds valid and data while blocked |
| `m_valid, m_ready, m_data[63:0], m_last` | A transfer delivers one record. Data and last stay stable through a stall. Last identifies the final word |
| `done, error` | One-cycle completion pulse after the last output handshake on success. Error is low on success |

A valid command starts the input phase on the following cycle. Counters track the exact remaining input and output counts in 17 and 13 bits, respectively. A new command can transfer on the first idle edge. Ordered inputs plus separate stage counters preserve block alignment during stalls.

### Host sequence

1. A controller presents `cmd_n` and holds `cmd_valid` until the command transfers. Valid counts are multiples of 16 in the range 16 through 65,536. On rejection, observe `done` and `error` and skip the data phase.
2. Supply N samples in order and accept output concurrently. The receiver must be able to drain records before the entire input has been sent. Waiting until the last input to assert `m_ready` can fill the buffers and stall both sides.
3. Collect N/16 records in order, check `m_last` on the last transfer and observe `done`. The next command can use the first available idle edge.

The [testbench](../tests/rtl_tb.cpp) drives this protocol. In a memory-based system, an external adapter would read 2N bytes and store 8(N/16) bytes. Memory addresses and bus transactions stay outside the RTL core.

## RTL datapath

In `PIPE=1`, three registered FIFOs let four stages advance concurrently. A sample pair holds `{difference[15:0], sample[15:0]}`. The first two channels transfer one token per clock in the unstalled steady state. The record channel transfers one word every 16 clocks.

| Stage | Consumes | Produces | State and order |
|---|---|---|---|
| Read | N input beats of 16 bits | N samples of 16 bits | Decrement `unread` on an input handshake and enqueue only accepted samples |
| Difference | N samples | N pairs of 32 bits | Keep the previous sample. Emit zero difference on every block's first sample. Compare before subtracting to avoid unsigned wrap |
| Reduce | N pairs | N/16 words of 64 bits | Update 20-bit sum and variation, 16-bit min and max. Use a four-bit position within a block |
| Write | N/16 words of 64 bits | N/16 output beats of 64 bits | Decrement `unwritten` on a transfer and assert `m_last` on the final word |

The reducer updates the sum, variation and both extrema in parallel. Four-bit position counters wrap after 16 samples. Sample 17 starts a new block, so its difference is zero even if sample 16 was at the opposite extreme. The reducer initializes the sum and extrema from sample 17. Shifting the final sum right by four gives the mean.

This schedule needs one sample port and no full-block buffer. Unrolling all 16 positions would need more input bandwidth or a staging buffer.

### Buffering and backpressure

For `PIPE=1`, three registered two-entry FIFOs separate the stages. A full queue holds off its producer until the cycle after a pop. With occupancy one it can accept and release a token on the same edge. When the output FIFO is full, the reducer can advance to the last pair of the next block and waits there for space. The stalled pair and its statistics remain intact. Backpressure can then reach the input. Depth two breaks the ready path across stages and sustains a continuous stream in the tested no-stall schedule. It cannot absorb a permanent output stall.

`PIPE=0` bypasses the sample and pair queues. It holds one completed word and stops accepting input until the sink takes it. This provides a simple matched-interface comparison.

## Supplementary HLS interface

The following AXI interface is a proposal in [`src/features.cpp`](../src/features.cpp). All measured RTL ports appear in the [stream interface](#rtl-interface). Generating and testing the AXI hardware in Vitis is [future work](testbench.md#future-work).

The two C-linkage functions [feature_base and feature_pipe](../src/features.cpp) take `const uint16_t *samples`, `uint64_t *records` and `uint32_t n`, in that order. The return type is `int`. Status 0 means success. Status 1 means an invalid sample count. For a valid count the caller supplies nonoverlapping, suitably aligned buffers of at least `2*n` and `8*(n/16)` bytes. Each kernel validates the count only. The host owns address validation.

| Connection | Meaning |
|---|---|
| `gmem0`, AXI4 master | Read samples at successive byte addresses `input_base + 2*i` |
| `gmem1`, AXI4 master | Write records at `output_base + 8*b` in block order |
| `control`, AXI4-Lite | Input and output base addresses, N, start, done and return status |

For a future Vitis build, obtain bus widths and register offsets from the generated metadata. A host using that memory interface would follow these steps.

1. Allocate the buffers in memory accessible to the programmable logic. Write the input and flush the relevant cache lines if the port is noncoherent.
2. Program both physical addresses and N, then start the selected kernel. Leave the buffers and arguments unchanged until done.
3. Wait for done with a timeout. Check status. On success invalidate the output cache if needed and read exactly N/16 words. Discard the output on error.

The baseline disables loop pipelining. The second kernel validates N and calls a DATAFLOW function that connects the reader, difference stage, reducer and writer with two-entry streams. Each task loop requests II=1. The writer receives one token per block, so it can wait for the reducer even if the tool achieves its requested II. These directives describe the HLS targets. The measured cycles belong to the handwritten RTL.

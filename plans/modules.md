# Module definitions and integration

## HLS memory-mapped interface

The two C-linkage functions [feature_base and feature_pipe](../src/features.cpp) take `const uint16_t *samples`, `uint64_t *records` and `uint32_t n`, in that order. The return type is `int`. Status 0 means success. Status 1 means an invalid sample count. For a valid count the caller supplies nonoverlapping, suitably aligned buffers of at least `2*n` and `8*(n/16)` bytes. The IP validates the count only. The host owns address validation.

| Connection | Meaning |
|---|---|
| `gmem0`, AXI4 master | Read samples at successive byte addresses `input_base + 2*i` |
| `gmem1`, AXI4 master | Write records at `output_base + 8*b` in block order |
| `control`, AXI4-Lite | Input and output base addresses, N, start, done and return status |

The FIFO widths describe logical tokens. Physical AXI bus widths and register offsets follow the generated IP metadata. Use the driver header from the selected Vitis build.

1. Allocate the buffers in memory accessible to the programmable logic. Write the input and flush the relevant cache lines if the port is noncoherent.
2. Program both physical addresses and N, then start the selected kernel. Leave the buffers and arguments unchanged until done.
3. Wait for done with a timeout. Check status. On success invalidate the output cache if needed and read exactly N/16 words. Discard the output on error.

## Four concurrent tasks

The validation guard calls a separate HLS DATAFLOW function for valid jobs. The program issues the same number of tokens on the two sides of every channel. A sample pair holds `{difference[15:0], sample[15:0]}`. Each queue has depth two.

| Stage | Consumes | Produces | State and order |
|---|---|---|---|
| Read | N input elements | N samples of 16 bits | Contiguous addresses, advance on successful enqueue |
| Difference | N samples | N pairs of 32 bits | Keep the previous sample. Emit zero difference on every block's first sample. Compare before subtracting to avoid unsigned wrap |
| Reduce | N pairs | N/16 words of 64 bits | Update 20-bit sum and variation, 16-bit min and max. Use a four-bit position within a block |
| Write | N/16 words | N/16 stores | Preserve order and finish after the final transfer |

For sample 17, the first difference is zero even if sample 16 had the opposite extreme. The reducer initializes the extrema and sum from sample 17. Repeated jobs require no residual block state. The 16-sample length makes a four-bit shift sufficient for division.

The HLS baseline has one loop with pipelining disabled. The DATAFLOW design requests II=1 in each task loop. The write loop can service a word per iteration but normally waits for the reducer. Sum, min, max and variation update independently within an iteration. Each feeds its next iteration, so the recurrence delay and memory system can still limit II. Unrolling the full block would require many parallel reads or a staging buffer. The design favors one input per cycle, with no 16-element block RAM.

## Handwritten RTL port protocol

[feature_stream.sv](../rtl/feature_stream.sv) is a second, synthesizable implementation. It exposes ready/valid streams and a synchronous controller. A host, DMA engine or testbench supplies the samples and drains the records. External memory transactions are outside this module.

| Ports | Contract |
|---|---|
| `clk, rst` | Rising edge, active-high synchronous reset. Abort the current job and flush all queued tokens. Discard partial outputs before restarting |
| `cmd_valid, cmd_ready, cmd_n[31:0]` | A handshake latches N while idle. An invalid request pulses `error` and `done` together and transfers no payload |
| `s_valid, s_ready, s_data[15:0]` | An input transfer consumes one unsigned sample. The source holds valid and data while blocked |
| `m_valid, m_ready, m_data[63:0], m_last` | A transfer delivers one record. Data and last stay stable through a stall. Last identifies the final word |
| `done, error` | One-cycle completion pulse after the last output handshake on success. Error is low on success |

A valid command starts the input phase on the following cycle. Counters track the exact remaining input and output counts in 17 and 13 bits, respectively. A new command can transfer on the first idle edge. Ordered inputs plus separate stage counters preserve block alignment during stalls.

For PIPE=1, three registered two-entry FIFOs separate the stages. A full queue holds off its producer until the cycle after a pop. With occupancy one it can accept and release a token on the same edge. When the output FIFO is full, the reducer can advance to the last pair of the next block and waits there for space. The stalled pair and its statistics remain intact. Backpressure can then reach the input. Depth two breaks the ready path across stages and sustains a continuous stream in the tested no-stall schedule. It cannot absorb a permanent output stall.

PIPE=0 bypasses the sample and pair queues. It holds one completed word and stops accepting input until the sink takes it. This provides a simple matched-interface comparison. The schedule differs from a vendor HLS memory port, where bursts and transaction latency also matter.

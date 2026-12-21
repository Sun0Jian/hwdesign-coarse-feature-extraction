#include "features.hpp"

#ifdef FE_HOST_TEST
// Serial execution of DATAFLOW tasks on a CPU needs unbounded queues.
// The RTL tests, not these queues, exercise finite capacity and stalls.
#include <queue>
template <class T> struct Channel {
    std::queue<T> q;
    void write(T x) { q.push(x); }
    T read() { T x = q.front(); q.pop(); return x; }
};
typedef uint32_t Acc;
#else
#include <ap_int.h>
#include <hls_stream.h>
template <class T> using Channel = hls::stream<T>;
typedef ap_uint<20> Acc;
#endif

static bool valid_count(uint32_t n) {
    return n >= BLOCK && n <= MAX_SAMPLES && (n & (BLOCK - 1)) == 0;
}

static uint16_t delta(uint16_t a, uint16_t b) {
#pragma HLS INLINE
    return a >= b ? uint16_t(a - b) : uint16_t(b - a);
}

static uint64_t pack(Acc sum, uint16_t low, uint16_t high, Acc variation) {
#pragma HLS INLINE
    return (uint64_t(variation) << 32) | (uint64_t(high - low) << 16)
           | (uint32_t(sum) >> 4);
}

extern "C" int feature_base(const uint16_t *samples, uint64_t *records, uint32_t n) {
#pragma HLS INTERFACE m_axi port=samples offset=slave bundle=gmem0 depth=65536
#pragma HLS INTERFACE m_axi port=records offset=slave bundle=gmem1 depth=4096
#pragma HLS INTERFACE s_axilite port=samples bundle=control
#pragma HLS INTERFACE s_axilite port=records bundle=control
#pragma HLS INTERFACE s_axilite port=n bundle=control
#pragma HLS INTERFACE s_axilite port=return bundle=control
    if (!valid_count(n)) return BAD_LENGTH;
    Acc sum = 0, tv = 0;
    uint16_t prev = 0, low = 0, high = 0;
base_loop:
    for (uint32_t i = 0; i < n; ++i) {
#pragma HLS PIPELINE off
#pragma HLS LOOP_TRIPCOUNT min=16 max=65536
        const uint16_t x = samples[i];
        if ((i & 15) == 0) {
            low = high = x;
            sum = x;
            tv = 0;
        } else {
            sum += x;
            tv += delta(x, prev);
            if (x < low) low = x;
            if (x > high) high = x;
        }
        prev = x;
        if ((i & 15) == 15) records[i >> 4] = pack(sum, low, high, tv);
    }
    return OK;
}

static void read_samples(const uint16_t *samples, Channel<uint16_t> &xs, uint32_t n) {
#pragma HLS INLINE off
read_loop:
    for (uint32_t i = 0; i < n; ++i) {
#pragma HLS PIPELINE II=1
#pragma HLS LOOP_TRIPCOUNT min=16 max=65536
        xs.write(samples[i]);
    }
}

static void differences(Channel<uint16_t> &xs, Channel<uint32_t> &pairs, uint32_t n) {
#pragma HLS INLINE off
    uint16_t prev = 0;
difference_loop:
    for (uint32_t i = 0; i < n; ++i) {
#pragma HLS PIPELINE II=1
#pragma HLS LOOP_TRIPCOUNT min=16 max=65536
        const uint16_t x = xs.read();
        const uint16_t d = (i & 15) == 0 ? 0 : delta(x, prev);
        pairs.write((uint32_t(d) << 16) | x);
        prev = x;
    }
}

static void reduce_blocks(Channel<uint32_t> &pairs, Channel<uint64_t> &words, uint32_t n) {
#pragma HLS INLINE off
    Acc sum = 0, tv = 0;
    uint16_t low = 0, high = 0;
reduce_loop:
    for (uint32_t i = 0; i < n; ++i) {
#pragma HLS PIPELINE II=1
#pragma HLS LOOP_TRIPCOUNT min=16 max=65536
        const uint32_t pair = pairs.read();
        const uint16_t x = uint16_t(pair);
        const uint16_t d = uint16_t(pair >> 16);
        if ((i & 15) == 0) {
            sum = x;
            tv = 0;
            low = high = x;
        } else {
            sum += x;
            tv += d;
            if (x < low) low = x;
            if (x > high) high = x;
        }
        // Include the 16th sample in all three fields before emitting.
        if ((i & 15) == 15) words.write(pack(sum, low, high, tv));
    }
}

static void write_records(Channel<uint64_t> &words, uint64_t *records, uint32_t count) {
#pragma HLS INLINE off
write_loop:
    for (uint32_t b = 0; b < count; ++b) {
#pragma HLS PIPELINE II=1
#pragma HLS LOOP_TRIPCOUNT min=1 max=4096
        records[b] = words.read();
    }
}

// A canonical dataflow region, with all validation outside the region.
static void pipeline(const uint16_t *samples, uint64_t *records, uint32_t n, uint32_t count) {
#pragma HLS INLINE off
#pragma HLS DATAFLOW
    Channel<uint16_t> xs;
    Channel<uint32_t> pairs;
    Channel<uint64_t> words;
#pragma HLS STREAM variable=xs depth=2
#pragma HLS STREAM variable=pairs depth=2
#pragma HLS STREAM variable=words depth=2
    read_samples(samples, xs, n);
    differences(xs, pairs, n);
    reduce_blocks(pairs, words, n);
    write_records(words, records, count);
}

extern "C" int feature_pipe(const uint16_t *samples, uint64_t *records, uint32_t n) {
#pragma HLS INTERFACE m_axi port=samples offset=slave bundle=gmem0 depth=65536
#pragma HLS INTERFACE m_axi port=records offset=slave bundle=gmem1 depth=4096
#pragma HLS INTERFACE s_axilite port=samples bundle=control
#pragma HLS INTERFACE s_axilite port=records bundle=control
#pragma HLS INTERFACE s_axilite port=n bundle=control
#pragma HLS INTERFACE s_axilite port=return bundle=control
    if (!valid_count(n)) return BAD_LENGTH;
    pipeline(samples, records, n, n >> 4);
    return OK;
}

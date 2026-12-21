// Exercise the internal functions as separate units in the native build.
#include "../src/features.cpp"
#include <cassert>
#include <iostream>

int main() {
    const uint16_t in[32] = {0, 65535, 1, 2};
    Channel<uint16_t> xs;
    Channel<uint32_t> pairs;
    Channel<uint64_t> words;
    read_samples(in, xs, 32);
    for (unsigned i = 0; i < 32; ++i) assert(xs.read() == in[i]);
    assert(xs.q.empty());
    for (unsigned i = 0; i < 32; ++i) xs.write(i < 16 ? (i % 2) * 65535 : 7);
    differences(xs, pairs, 32);
    assert(xs.q.empty());
    for (unsigned i = 0; i < 32; ++i) {
        const uint32_t p = pairs.read();
        assert((p >> 16) == (i > 0 && i < 16 ? 65535u : 0u));
        assert((p & 65535) == (i < 16 ? (i % 2) * 65535u : 7u));
    }
    assert(pairs.q.empty());
    for (unsigned i = 0; i < 32; ++i)
        pairs.write(i < 16 ? 65535u : (i == 31 ? (65535u << 16) | 65535u : 0u));
    reduce_blocks(pairs, words, 32);
    assert(pairs.q.empty());
    assert(words.read() == 65535u);
    assert(words.read() == UINT64_C(0x0000ffffffff0fff));
    assert(words.q.empty());
    uint64_t out[3] = {};
    words.write(7); words.write(9);
    write_records(words, out, 2);
    assert(out[0] == 7 && out[1] == 9 && out[2] == 0 && words.q.empty());
    for (uint32_t n : {0u, 15u, 17u, 65552u, UINT32_MAX}) {
        assert(feature_base(nullptr, nullptr, n) == BAD_LENGTH);
        assert(feature_pipe(nullptr, nullptr, n) == BAD_LENGTH);
    }
    std::cout << "Reader, difference, reducer, writer, null-buffer rejection PASS\n";
}

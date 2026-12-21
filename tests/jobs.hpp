#pragma once
#include <cstdint>
#include <fstream>
#include <stdexcept>
#include <string>
#include <vector>

struct Job {
    std::string name;
    uint32_t n;
    int status;
    std::vector<uint16_t> samples;
    std::vector<uint64_t> expected;
};

inline bool read_job(std::istream &in, Job &j) {
    if (!(in >> j.name >> j.n >> j.status)) throw std::runtime_error("Missing vectors or END");
    if (j.name == "END") return false;
    bool bad = j.n < 16 || j.n > 65536 || j.n % 16;
    if (bad != bool(j.status)) throw std::runtime_error("Invalid test header");
    j.samples.resize(bad ? 0 : j.n);
    j.expected.resize(j.samples.size() / 16);
    for (size_t b = 0; b < j.expected.size(); ++b) {
        for (int k = 0; k < 16; ++k) in >> j.samples[16*b+k];
        if (!(in >> j.expected[b])) throw std::runtime_error("Truncated case: " + j.name);
    }
    return true;
}

#include "features.hpp"
#include "jobs.hpp"
#include <algorithm>
#include <iostream>

#ifndef FE_TOP
#error Define FE_TOP to the single top under test.
#endif
#define STR_INNER(x) #x
#define STR(x) STR_INNER(x)

// Use full AXI depths even for short jobs. Co-simulation may copy the interface extent.
static uint16_t input_data[MAX_SAMPLES];
static uint64_t output_data[MAX_RECORDS];
static const uint64_t poison = UINT64_C(0xDEADBEEFA55A5AA5);

int main(int argc, char **argv) {
    std::ifstream file(argc > 1 ? argv[1] : "hls_vectors.txt");
    if (!file) { std::cerr << "Cannot read test vectors\n"; return 2; }
    Job job;
    size_t good = 0, bad = 0, words = 0;
    while (read_job(file, job)) {
        std::fill_n(input_data, MAX_SAMPLES, uint16_t(0xAAAA));
        std::copy(job.samples.begin(), job.samples.end(), input_data);
        std::fill_n(output_data, MAX_RECORDS, poison);
        const int status = FE_TOP(input_data, output_data, job.n);
        if (status != job.status) {
            std::cerr << job.name << " bad status " << status << "\n";
            return 1;
        }
        for (size_t i = 0; i < MAX_RECORDS; ++i) {
            const uint64_t ref = i < job.expected.size() ? job.expected[i] : poison;
            if (output_data[i] != ref) {
                std::cerr << job.name << " word " << i << ": got " << output_data[i]
                          << ", expected " << ref << "\n";
                return 1;
            }
        }
        words += job.expected.size();
        if (status) ++bad; else ++good;
    }
    if (good == 0 || bad == 0) return 2;
    std::cout << STR(FE_TOP) << " PASS  valid_jobs=" << good << "  invalid_jobs=" << bad
              << "  records=" << words << "  untouched_tail=PASS\n";
    return 0;
}

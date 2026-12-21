#pragma once
#include <stdint.h>

// Both AXI kernels use the same host ABI. No buffer access on a bad count.
enum { BLOCK = 16, MAX_SAMPLES = 65536, MAX_RECORDS = MAX_SAMPLES / BLOCK };
enum { OK = 0, BAD_LENGTH = 1 };

extern "C" int feature_base(const uint16_t *samples, uint64_t *records, uint32_t n);
extern "C" int feature_pipe(const uint16_t *samples, uint64_t *records, uint32_t n);

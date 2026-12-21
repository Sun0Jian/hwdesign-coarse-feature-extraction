// Cycle-accurate ready/valid driver. Samples, words and last are checked at edges.
#include "Vfeature_stream.h"
#include "jobs.hpp"
#include <iostream>
#include <random>

static Vfeature_stream dut;

static std::string case_id;
static unsigned cycle;

static void check(bool condition, const char *what) {
    if (!condition) {
        std::cerr << "FAIL " << case_id << " cycle " << cycle << ": " << what << "\n";
        std::exit(1);
    }
}
static void settle() { dut.clk = 0; dut.eval(); }
static void edge() { dut.clk = 1; dut.eval(); settle(); }

static void reset() {
    dut.rst = 1;
    dut.cmd_valid = 0;
    dut.s_valid = 0;
    dut.m_ready = 0;
    settle();
    edge();
    dut.rst = 0;
    settle();
    check(dut.cmd_ready && !dut.m_valid && !dut.s_ready && !dut.done && !dut.error,
          "reset did not return to idle");
}

static void command(uint32_t n) {
    dut.cmd_valid = 1;
    dut.cmd_n = n;
    dut.s_valid = 0;
    dut.m_ready = 0;
    settle();
    check(dut.cmd_ready && !dut.s_ready && !dut.m_valid, "bad idle state");
    edge();
    dut.cmd_valid = 0;
    dut.cmd_n = 0; // the accepted command must be latched
    settle();
}

static void abort_job() {
    case_id = "abort";
    command(256);
    dut.s_valid = 1;
    dut.m_ready = 0;
    for (cycle = 1; cycle <= 90; ++cycle) {
        dut.s_data = 0xBBBB;
        settle();
        check(!dut.done && !dut.cmd_ready, "early completion");
        edge();
    }
    check(dut.m_valid && !dut.s_ready, "blocked writer did not propagate backpressure");
    reset();
}

struct Totals {
    unsigned jobs = 0, bad = 0, in = 0, out = 0, blocked_in = 0, blocked_out = 0;
};

static void run(const Job &job, bool stalls, bool pipe, Totals &stats) {
    case_id = job.name;
    cycle = 0;
    command(job.n);
    if (job.status) {
        check(dut.done && dut.error && !dut.s_ready && !dut.m_valid && dut.cmd_ready,
              "invalid command did not fail immediately");
        ++stats.bad;
        return;
    }
    ++stats.jobs;
    // Draw both availability bits on every edge, even while holding valid.
    // For a given length both DUTs see the same time-indexed environment.
    std::mt19937 rng(20261221u + job.n);
    unsigned sent = 0, got = 0, first = 0, previous = 0, gap = 0, overlap = 0;
    unsigned blocked_in = 0, blocked_out = 0, input_gaps = 0;
    bool holding = false, blocked = false, expected_last = false;
    uint64_t saved = 0;
    for (cycle = 1; cycle < 4*job.n + 2048; ++cycle) {
        // Hold VALID and payload under backpressure. Offer a canary after N.
        const bool available = !stalls || (rng() % 5 != 0);
        if (!holding) {
            dut.s_valid = available;
            dut.s_data = sent < job.n ? job.samples[sent] : 0xCAFE;
        }
        // A long initial halt fills both output slots, then vary sink readiness.
        dut.m_ready = !stalls || (cycle > 96 && (rng() % 4 != 0));
        settle();
        check(!dut.done && !dut.error && !dut.cmd_ready, "unexpected idle or completion");
        check(sent < job.n || !dut.s_ready, "reader would overrun");
        if (blocked)
            check(dut.m_valid && dut.m_data == saved && dut.m_last == expected_last,
                  "changed output while stalled");
        if (dut.m_valid) {
            check(got < job.expected.size(), "extra word");
            check(sent >= 16*(got+1), "premature word");
            check(dut.m_data == job.expected[got], "word mismatch");
            check(bool(dut.m_last) == (got+1 == job.expected.size()), "bad last flag");
        }
        holding = dut.s_valid && !dut.s_ready;
        blocked = dut.m_valid && !dut.m_ready;
        saved = dut.m_data;
        expected_last = dut.m_last;
        if (holding && sent < job.n) ++blocked_in;
        if (blocked) ++blocked_out;
        const bool take = dut.s_valid && dut.s_ready;
        const bool send = dut.m_valid && dut.m_ready;
        if (sent < job.n && !take) ++input_gaps;
        if (take) ++sent;
        if (take && send) ++overlap;
        if (send) {
            if (!got) first = cycle;
            else if (got == 1) gap = cycle - previous;
            else if (!stalls) check(cycle - previous == gap, "nonuniform record period");
            ++got;
            previous = cycle;
        }
        edge();
        check(bool(dut.done) == (got == job.expected.size()), "done vs final transfer");
        if (dut.done) break;
    }
    check(dut.done && !dut.error && got == job.expected.size() && sent == job.n,
          "timeout, wrong count or error");
    check(!dut.m_valid && !dut.s_ready && dut.cmd_ready, "leftover data");
    if (!stalls) {
        const unsigned records = job.n / 16;
        check(first == (pipe ? 19u : 17u), "first word latency changed");
        check(cycle == job.n + (pipe ? 3 : records), "job latency changed");
        check(input_gaps == (pipe ? 0 : records - 1), "input continuity");
        check(overlap == (pipe ? records - 1 : 0), "read/write concurrency");
        if (records > 1) check(gap == (pipe ? 16u : 17u), "record period");
    }
    if (job.name.compare(0,6,"bench_") == 0)
        std::cout << (stalls ? "stall" : "clean") << " " << job.n << " " << got << " "
                  << first << " " << cycle << " " << (stalls ? 0 : gap) << " "
                  << input_gaps << " " << overlap << " " << blocked_in << " "
                  << blocked_out << "\n";
    stats.in += sent; stats.out += got;
    stats.blocked_in += blocked_in; stats.blocked_out += blocked_out;
}

int main(int argc, char **argv) {
    if (argc != 3) return 2;
    reset();
    abort_job();
    std::cout << "mode samples words first cycles period input_gaps overlap in_blocked out_blocked\n";
    for (bool stalls : {false, true}) {
        std::ifstream vectors(argv[1]);
        Job job;
        Totals stats;
        while (read_job(vectors, job)) run(job, stalls, std::string(argv[2]) == "pipe", stats);
        check(stats.jobs && stats.bad && stats.in == 16*stats.out, "incomplete regression");
        if (stalls) check(stats.blocked_in && stats.blocked_out, "no stall coverage");
        std::cout << "PASS " << argv[2] << " " << (stalls ? "stall" : "clean")
                  << " jobs=" << stats.jobs << " invalid=" << stats.bad
                  << " samples=" << stats.in << " records=" << stats.out
                  << " in_blocked=" << stats.blocked_in << " out_blocked=" << stats.blocked_out
                  << "\n";
    }
    dut.s_valid = 0; edge();
    check(!dut.done && !dut.error && !dut.m_valid, "done pulse or stray output");
    dut.final();
    std::cout << "PASS reset during backpressure, recovery and final idle\n";
}

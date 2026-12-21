"""Collect only completed simulations and mapped counts. Retain the raw scores as text."""
import csv
import hashlib
import json
from pathlib import Path
import subprocess
import sys

build = Path("build")
out = Path("results")
out.mkdir(exist_ok=True)
verilator, yosys, compiler = sys.argv[1:]


def version(*args):
    return subprocess.check_output(args, text=True).strip().splitlines()[0]


def log(name):
    return (build / (name + ".log")).read_text().strip()


def require(ok, why):
    if not ok:
        raise RuntimeError(why)


def write_table(file, rows):
    with (out / file).open("w", newline="") as dst:
        w = csv.writer(dst, lineterminator="\n")
        w.writerows(rows)


def digest(f):
    return hashlib.sha256(Path(f).read_bytes()).hexdigest()


versions = [version(sys.executable, "--version"), version(compiler, "--version"),
            version(verilator, "--version"), version(yosys, "-V").split(" (")[0]]
lines = ["Tool versions", *versions, "", "Reference and native C++", log("vectors"), log("host")]
require(log("host").count("PASS  valid_jobs=") == 2, "missing C++ test")
perf = [["core", "environment", "samples", "records", "first_cycle", "last_cycle",
         "steady_record_period", "input_gaps", "simultaneous_io", "source_blocked",
         "sink_blocked", "samples_per_cycle", "MSamples_s_if_100MHz"]]
area = [["core", "LUT1_6", "FF", "CARRY4", "DSP48", "RAMB18", "RAMB36"]]
for i, name in enumerate(("base", "pipe")):
    rtl = log("rtl_" + name)
    require(rtl == log("gate_" + name), "netlist transcript differs")
    lines += ["", "RTL " + name, rtl, "Mapped XC7 simulation " + name + ": identical transcript"]
    for mode in ("clean", "stall"):
        require("PASS " + name + " " + mode in rtl, "missing run")
        rows = [s.split() for s in rtl.splitlines() if s.startswith(mode + " ")]
        require([int(r[1]) for r in rows] == [16, 256, 4096, 65536], "missing benchmark")
        for row in rows:
            n, count, first, cycles, period, gaps, overlap, src, sink = map(int, row[1:])
            require(n == 16*count, "record count")
            perf.append([name, mode, n, count, first, cycles, period or "", gaps, overlap,
                         src, sink, f"{n/cycles:.6f}", f"{100*n/cycles:.3f}"])
    src = build / f"map{i}.json"
    stats = json.loads(src.read_text())
    counts = stats["modules"]["\\feature_stream"]["num_cells_by_type"]
    require(counts.get("FDRE", 0) > 0, "no mapped flops")
    def total(prefix):
        return sum(v for key, v in counts.items() if key.startswith(prefix))
    area.append([name, sum(counts.get("LUT"+str(k), 0) for k in range(1, 7)),
                 total("FD"), total("CARRY4"), total("DSP48"), total("RAMB18"), total("RAMB36")])
    # Preserve the mapper output. Strip the package builder's machine path from creator.
    stats["creator"] = stats["creator"].split(", Release")[0].replace(" (", " / ")
    (out / f"xc7_{name}.json").write_text(json.dumps(stats, indent=2) + "\n")

lines += ["", "SHA-256 of exact inputs used for this run"]
for f in ["src/features.cpp", "src/features.hpp", "rtl/feature_stream.sv", "tests/vectors.py",
          "tests/jobs.hpp", "tests/kernel_tb.cpp", "tests/stages.cpp", "tests/rtl_tb.cpp",
          "build/vectors.txt"]:
    lines.append(digest(f) + "  " + f)
(out / "verification.txt").write_text("\n".join(lines) + "\n")
write_table("cycles.csv", perf)
write_table("resources.csv", area)
print("Verified host, RTL and mapped runs. Wrote results/")

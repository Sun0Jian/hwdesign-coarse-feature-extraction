"""Check stream performance and XC7 budgets against the reproducible reports."""
import csv
from pathlib import Path


def rows(name):
    with (Path("results") / name).open(newline="") as src:
        return list(csv.DictReader(src))


# Freeze caps at twice the original baseline (224 LUTs, 182 FFs, 43 CARRY4s).
# A future baseline regression must not quietly relax the pipeline budget.
limits = {"LUT1_6": 448, "FF": 364, "CARRY4": 86, "DSP48": 0, "RAMB18": 0, "RAMB36": 0}
report = ["XC7 stream core only | Yosys mapped primitive counts",
          "core resource limit actual spare status"]
failures = []
area = rows("resources.csv")
if [r["core"] for r in area] != ["base", "pipe"]:
    raise ValueError("expected both mapped cores")
for r in area:
    for res, cap in limits.items():
        actual = int(r[res])
        passed = 0 <= actual <= cap
        report.append(f"{r['core']} {res} {cap} {actual} {cap-actual} "
                      + ("PASS" if passed else "FAIL"))
        if not passed:
            failures.append(f"{r['core']} {res}")

report += ["", "PIPE=1 | continuous input, ready sink | first data edge = 1",
           "N input_gaps record_period expected_N_plus_3 measured_last overlap status"]
clean = [r for r in rows("cycles.csv")
         if r["core"] == "pipe" and r["environment"] == "clean"]
if [int(r["samples"]) for r in clean] != [16, 256, 4096, 65536]:
    raise ValueError("incomplete pipeline sweep")
fields = ("samples", "records", "input_gaps", "first_cycle", "last_cycle", "simultaneous_io")
for r in clean:
    n, count, gaps, first, last, overlap = (int(r[key]) for key in fields)
    period = r["steady_record_period"]
    passed = (count == n//16 and gaps == 0 and first == 19 and last == n+3
              and period == ("16" if count > 1 else "") and overlap == count-1)
    report.append(f"{n} {gaps} {period or '-'} {n+3} {last} {overlap} "
                  + ("PASS" if passed else "FAIL"))
    if not passed:
        failures.append(f"stream schedule N={n}")

# Independent internal handshake counts, checked against the largest external run.
names = ("Reader", "Difference", "Reducer", "Writer")
n, count, _, first, last, overlap = (int(clean[-1][key]) for key in fields)
events = [line.split() for line in Path("build/activity.log").read_text().splitlines()
          if line.startswith(("STAGE ", "OVERLAP "))]
if len(events) != 5 or events[-1] != ["OVERLAP", str(overlap)]:
    raise ValueError("missing or inconsistent activity trace")
report += ["", f"PIPE=1 | separate RTL activity test | N={n}",
           "stage active_cycles first_cycle last_cycle"]
for k, name in enumerate(names):
    tag, index, active, start, end = events[k]
    if (tag != "STAGE" or int(index) != k or int(active) != (count if k == 3 else n)
            or int(start) != (first if k == 3 else 1+k) or int(end) != last-3+k):
        raise ValueError(f"inconsistent activity for {name}")
    report.append(f"{name} {active} {start} {end}")
report += [f"All four stages transfer together on {overlap} cycles. PASS",
           "", "100 MHz (10 ns) physical clock target | UNVERIFIED | No routed timing report."]
text = "\n".join(report) + "\n"
Path("results/evaluation.txt").write_text(text)
print(text, end="")
if failures:
    raise SystemExit("Failed checks: " + ", ".join(failures))

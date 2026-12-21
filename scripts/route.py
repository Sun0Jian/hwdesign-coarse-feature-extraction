"""Place and route both RTL variants on ECP5. Keep XC7 area data separate."""
import hashlib
import json
from pathlib import Path
import subprocess
import sys

yosys, pnr = sys.argv[1:]
rtl = Path("rtl/feature_stream.sv")
constraint = Path("results/clock.xdc")
out = Path("results/timing")
work = Path("build/route")
work.mkdir(exist_ok=True, parents=True)
out.mkdir(exist_ok=True, parents=True)


def version(*args):
    return subprocess.check_output(args, stderr=subprocess.STDOUT, text=True).strip().splitlines()[0]


def run(cmd, path):
    with path.open("w") as f:
        status = subprocess.run(cmd, stdout=f, stderr=subprocess.STDOUT).returncode
    log = path.read_text()
    if status:
        raise SystemExit(f"{path} failed ({status})\n{log[-1200:]}")
    return log


def checksum(file):
    return hashlib.sha256(file.read_bytes()).hexdigest()


lines = [
    "Post-route internal clock timing | feature_stream | ECP5 LFE5U-25F-6CABGA381",
    "Clock goal >= 100.00 MHz | 10.000 ns | clk rising edge to rising edge",
    "Automatic pin placement. No external input or output delay constraints.",
    "These estimates cover the ECP5 synchronous paths only. No XC7 timing claim.",
    version(yosys, "-V").split(" (")[0], version(pnr, "--version"),
    f"RTL SHA-256  {checksum(rtl)}", f"XDC SHA-256  {checksum(constraint)}",
    "Options  --25k --package CABGA381 --speed 6 --seed 1 --threads 1 --sdc results/clock.xdc",
]
for flag, name in enumerate(("base", "pipe")):
    netlist = work / f"{name}.json"
    raw = work / f"{name}_report.json"
    raw.unlink(missing_ok=True)
    run([yosys, "-Q", "-T", "-p",
         f"read_verilog -sv {rtl}; chparam -set PIPE {flag} feature_stream; "
         f"synth_ecp5 -top feature_stream -json {netlist}; check -assert"],
        work / f"{name}_synth.log")
    log = run([pnr, "--25k", "--package", "CABGA381", "--speed", "6", "--seed", "1",
               "--threads", "1", "--json", str(netlist), "--sdc", str(constraint),
               "--report", str(raw), "--textcfg", str(work / f"{name}.config")],
              work / f"{name}_route.log")
    # The earlier frequency line in the log is a placement estimate.
    before, marker, routed = log.partition("Info: Routing complete.")
    data = json.loads(raw.read_text())
    (clk, rates), = data["fmax"].items()
    if not marker or rates["constraint"] != 100 or "constraining clock net 'clk'" not in before:
        raise ValueError("expected a completed route with the 100 MHz clock constraint")
    if rates["achieved"] < rates["constraint"]:
        raise ValueError(f"{name} failed the 100 MHz internal clock goal")
    paths = data["critical_paths"]
    sync, = [p for p in paths if p["from"] == p["to"] == "posedge " + clk]
    delay = sum(section["delay"] for section in sync["path"])
    if abs(delay - 1000 / rates["achieved"]) > 0.001:
        raise ValueError("inconsistent Fmax and critical path")
    lines += ["", f"PIPE={flag} | {name} | PASS",
              f"Post-route Fmax {rates['achieved']:.3f} MHz | critical path {delay:.3f} ns "
              f"| period margin {10-delay:+.3f} ns",
              f"Start  {sync['path'][0]['from']['cell']}",
              f"End    {sync['path'][-1]['to']['cell']}",
              f"Native report  {name}.json  SHA-256 {checksum(raw)}",
              "Selected nextpnr output (routing phase and final timing)"]
    lines.extend(s for s in before.splitlines() if "constraining clock net" in s)
    lines.append(marker)
    lines.extend(s for s in routed.splitlines() if any(
        token in s for token in ("Critical path report", "ns logic,", "Max frequency",
                                   "Max delay", "Program finished normally")))

for name in ("base", "pipe"):
    (out / f"{name}.json").write_bytes((work / f"{name}_report.json").read_bytes())
summary = "\n".join(lines) + "\n"
(out / "route.rpt").write_text(summary)
print(summary, end="")

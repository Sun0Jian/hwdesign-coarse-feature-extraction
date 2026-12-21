#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
export FE_MODE="${1:-normal}"
case "$FE_MODE" in normal|stalls) ;; *) exit 2 ;; esac
if command -v vitis-run >/dev/null; then
    runner=(vitis-run --mode hls --tcl)
elif command -v vitis_hls >/dev/null; then
    runner=(vitis_hls -f)
else
    echo "Vitis HLS is unavailable. On the NYU server run: module load /home/shared/modules/xilinx" >&2
    exit 127
fi
dir="build/vitis/$FE_MODE"
mkdir -p "$dir"
for top in feature_base feature_pipe; do
    export FE_TOP="$top"
    "${runner[@]}" scripts/hls.tcl 2>&1 | tee "$dir/$top.log"
    sol="$dir/$top/sol"
    report="$sol/sim/report/${top}_cosim.rpt"
    test -s "$sol/syn/report/${top}_csynth.rpt"
    grep -Ei 'Verilog.*Pass' "$report" || {
        echo "No passing RTL result in $report" >&2
        exit 1
    }
done

# Publish only the two successful runs. Keep the tool projects in build/.
for top in feature_base feature_pipe; do
    sol="$dir/$top/sol"
    dest="results/vitis/$FE_MODE/$top"
    mkdir -p "$dest"
    cp "$sol/syn/report/${top}_csynth.rpt" "$sol/syn/report/${top}_csynth.xml" \
       "$sol/sim/report/${top}_cosim.rpt" "$dest/"
    for rpt in "$sol"/syn/report/*_csynth.rpt; do
        if grep -Eq 'reduce_loop|difference_loop|read_loop|write_loop|base_loop' "$rpt"; then
            cp "$rpt" "$dest/"
        fi
    done
done
echo "Reports ready for review under results/vitis/$FE_MODE/"

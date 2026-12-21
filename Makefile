.DELETE_ON_ERROR:
.SECONDARY: build/net0.v build/net1.v
SHELL := /bin/bash
.SHELLFLAGS := -eo pipefail -c
PYTHON ?= python3
VERILATOR ?= $(shell command -v verilator 2>/dev/null || echo verilator-cli)
YOSYS ?= $(shell command -v yosys 2>/dev/null || echo yowasp-yosys)
NEXTPNR ?= $(shell command -v nextpnr-ecp5 2>/dev/null || echo yowasp-nextpnr-ecp5)
HOST_FLAGS = -Isrc -Itests -std=c++14 -O2 -Wall -Wextra -Werror -Wno-unknown-pragmas -Wno-unused-label -DFE_HOST_TEST
RTL_FILES := rtl/feature_stream.sv
.PHONY: all test host sim gates synth reports clean vitis vitis-stalls
all: evaluate
test: host sim

build:
	mkdir -p build

build/vectors.txt: tests/vectors.py | build
	$(PYTHON) $< $@ | tee build/vectors.log

build/hls_vectors.txt: tests/vectors.py | build
	$(PYTHON) $< $@ --quick

build/feature_%: src/features.cpp tests/kernel_tb.cpp tests/jobs.hpp src/features.hpp | build
	$(CXX) $(HOST_FLAGS) $(CXXFLAGS) -DFE_TOP=feature_$* src/features.cpp tests/kernel_tb.cpp -o $@

build/stages: tests/stages.cpp src/features.cpp src/features.hpp | build
	$(CXX) $(HOST_FLAGS) $(CXXFLAGS) $< -o $@

host: build/vectors.txt build/feature_base build/feature_pipe build/stages
	{ build/stages && build/feature_base $< && build/feature_pipe $<; } | tee build/host.log

build/v%/Vfeature_stream: $(RTL_FILES) tests/rtl_tb.cpp tests/jobs.hpp | build
	$(VERILATOR) --cc --exe --build -j 3 -Wall -Wno-DECLFILENAME --top-module feature_stream \
	    -GPIPE=$* --Mdir build/v$* $(RTL_FILES) $(abspath tests/rtl_tb.cpp)

sim: build/vectors.txt build/v0/Vfeature_stream build/v1/Vfeature_stream
	build/v0/Vfeature_stream $< base | tee build/rtl_base.log
	build/v1/Vfeature_stream $< pipe | tee build/rtl_pipe.log

synth: build/map0.json build/map1.json
build/map%.json build/net%.v: $(RTL_FILES) Makefile | build
	$(YOSYS) -Q -T -l build/yosys$*.log -q -p 'read_verilog -sv $(RTL_FILES); chparam -set PIPE $* feature_stream; synth_xilinx -family xc7 -top feature_stream -flatten -noiopad -noclkbuf; check -assert; tee -o build/map$*.json stat -json -tech xilinx; write_verilog -noattr -noexpr build/net$*.v'

# Functional simulation of the exact XC7 primitives produced by the mapper.
XC7_CELLS ?= $(shell if command -v yosys-config >/dev/null; then echo "$$(yosys-config --datdir)/xilinx/cells_sim.v"; else $(PYTHON) -c 'import pathlib,yowasp_yosys; print(pathlib.Path(yowasp_yosys.__file__).parent / "share/xilinx/cells_sim.v")'; fi)
build/g%/Vfeature_stream: build/net%.v tests/rtl_tb.cpp tests/jobs.hpp | build
	$(VERILATOR) --cc --exe --build -j 3 --top-module feature_stream --Mdir build/g$* \
	    -Wno-UNOPTFLAT -Wno-PINMISSING -Wno-TIMESCALEMOD -Wno-WIDTH --no-timing \
	    $< $(XC7_CELLS) $(abspath tests/rtl_tb.cpp)

gates: sim build/g0/Vfeature_stream build/g1/Vfeature_stream
	build/g0/Vfeature_stream build/vectors.txt base > build/gate_base.log
	build/g1/Vfeature_stream build/vectors.txt pipe > build/gate_pipe.log
	diff -u build/rtl_base.log build/gate_base.log
	diff -u build/rtl_pipe.log build/gate_pipe.log

reports: test synth gates
	$(PYTHON) scripts/reports.py "$(VERILATOR)" "$(YOSYS)" "$(CXX)"

# Observe internal handshakes in a separate testbench. No probes enter synthesis.
.PHONY: activity evaluate timing xc7-timing
build/activity/Vstage_tb: $(RTL_FILES) tests/stage_tb.sv | build
	$(VERILATOR) --binary --timing --timescale 1ns/1ps -j 3 --top-module stage_tb --Mdir build/activity $^

activity: build/activity/Vstage_tb
	$< | tee build/activity.log

# Same RTL, separate targets. XC7 cell counts come from synth. Post-route
# register timing comes from the ECP5 flow, which reads the shared 10 ns clock.
timing: $(RTL_FILES) results/clock.xdc scripts/route.py | build
	$(PYTHON) scripts/route.py "$(YOSYS)" "$(NEXTPNR)"

evaluate: reports activity timing
	$(PYTHON) scripts/evaluate.py

# Optional Vivado run for the original Xilinx device, independent of HLS.
xc7-timing: $(RTL_FILES) results/clock.xdc scripts/xc7_timing.tcl | build
	vivado -mode batch -nojournal -nolog -source scripts/xc7_timing.tcl

# Optional CPU checks with HLS types. Vendor synthesis and co-simulation are
# separate future experiments, outside the RTL evaluation.
.PHONY: test-ap
test-ap: build/vectors.txt
	test -f "$(AP_INCLUDE)/ap_int.h"
	test -f "$(AP_INCLUDE)/hls_stream.h"
	for top in feature_base feature_pipe; do \
	    $(CXX) -std=c++14 -O2 -Isrc -Itests -isystem "$(AP_INCLUDE)" -DFE_TOP=$$top \
	        src/features.cpp tests/kernel_tb.cpp -o build/ap_$$top || exit 1; \
	    build/ap_$$top build/vectors.txt || exit 1; \
	done | tee build/ap.log
	cp build/ap.log results/ap_types.txt

vitis: build/hls_vectors.txt
	bash scripts/run_vitis.sh normal

vitis-stalls: build/hls_vectors.txt
	bash scripts/run_vitis.sh stalls

clean:
	rm -rf build

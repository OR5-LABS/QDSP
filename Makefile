# ============================================================================
# QDSP Top-Level Makefile
# ============================================================================

SHELL := /usr/bin/env bash
PYTHON ?= python3

.PHONY: formal arch all sim bench coremark dhrystone test isa debug rvfi acs clean help cocotb rand-cosim coverage

all: sim

sim:
	./build.sh

bench: coremark dhrystone

coremark:
	cd coremark && ./run_coremark.sh 10

dhrystone:
	cd dhrystone && ./run_dhrystone.sh 1000

test:
	./run_tests.sh

arch:
	$(MAKE) -C arch-test test

isa:
	./run_isa.sh

debug:
	./run_debug.sh

rvfi:
	./run_rvfi.sh

acs:
	./run_acs.sh

clean:
	rm -rf sim obj_dir programs/build build/isa build/test-logs
	rm -f coremark/src/*.elf coremark/src/*.bin coremark/src/*.hex coremark/src/*.log
	rm -f dhrystone/src/*.elf dhrystone/src/*.bin dhrystone/src/*.hex dhrystone/src/*.log

help:
	@echo "QDSP DSP MAC Build System"
	@echo "Targets:"
	@echo "  make sim        - Run baseline DSP smoke test in Verilator"
	@echo "  make bench      - Run CoreMark and Dhrystone benchmarks"
	@echo "  make coremark   - Run CoreMark 1.0 bare-metal benchmark (10 iters)"
	@echo "  make dhrystone  - Run Dhrystone 2.1 bare-metal benchmark (1000 runs)"
	@echo "  make test       - Run full regression suite (run_tests.sh)"
	@echo "  make arch       - Run official RISC-V Architecture Test suite"
	@echo "  make isa        - Run official RISC-V ISA tests (rv32ui, rv32um, rv32mi)"
	@echo "  make debug      - Run RISC-V Debug Module verification suite"
	@echo "  make rvfi       - Run RISC-V Formal Interface trace verification"
	@echo "  make acs        - Run ACS (Add-Compare-Select) directed test"
	@echo "  make clean      - Clean all build and simulation artifacts"

formal:
	chmod +x formal/run_formal.sh && ./formal/run_formal.sh

cocotb:
	mkdir -p sim
	$(MAKE) -C dv/cocotb VLT_VERSION=5.049

rand-cosim:
	python3 dv/riscv_dv/gen_and_cosim.py --seeds 5

coverage:
	./tests/run_coverage.sh


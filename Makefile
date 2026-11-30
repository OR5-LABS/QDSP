# ============================================================================
# QDSP Top-Level Makefile
# ============================================================================

SHELL := /usr/bin/env bash
PYTHON ?= python3

.PHONY: acs formal all sim test debug rvfi clean help

all: sim

sim:
	./build.sh

test:
	./run_tests.sh

debug:
	./run_debug.sh

rvfi:
	./run_rvfi.sh

acs:
	./run_acs.sh

clean:
	rm -rf sim obj_dir programs/build build/test-logs

help:
	@echo "QDSP DSP MAC Build System"
	@echo "Targets:"
	@echo "  make sim        - Run baseline DSP smoke test in Verilator"
	@echo "  make test       - Run full regression suite (run_tests.sh)"
	@echo "  make debug      - Run RISC-V Debug Module verification suite"
	@echo "  make rvfi       - Run RISC-V Formal Interface trace verification"
	@echo "  make acs        - Run ACS (Add-Compare-Select) directed test"
	@echo "  make clean      - Clean all build and simulation artifacts"

formal:
	./formal/run_formal.sh

# dv/cocotb/Makefile — cocotb + Verilator verification for QDSP
TOPLEVEL_LANG = verilog
SIM ?= verilator
TOPLEVEL = qdsp_soc
MODULE = test_qdsp_cocotb
override VLT_VERSION := 5.049

ROOT := $(abspath ../..)
R := $(ROOT)/rtl
G := $(ROOT)/shared/three_sipp_esr/rtl

VERILOG_SOURCES = \
	$(G)/three_sipp_esr_pkg.sv \
	$(G)/three_sipp_esr_alu.sv \
	$(G)/three_sipp_esr_regfile.sv \
	$(G)/three_sipp_esr_muldiv.sv \
	$(G)/three_sipp_esr_immgen.sv \
	$(R)/qdsp_core.sv \
	$(R)/qdsp_soc.sv

EXTRA_ARGS += -I$(G) -I$(R) \
	--timing --coverage-line \
	-Wno-fatal -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-UNUSEDSIGNAL -Wno-PINMISSING -Wno-CASEINCOMPLETE -Wno-TIMESCALEMOD

PLUSARGS += +verilator+coverage+file+$(ROOT)/sim/cov_cocotb.dat

include $(shell cocotb-config --makefiles)/Makefile.sim

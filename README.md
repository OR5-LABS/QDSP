<div align="center">

# QDSP

**High-Performance DSP-Class RV32IM RISC-V Core with In-Pipeline MAC & SIMD**

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-yellow" alt="License: MIT"/></a>
  <a href="https://www.linkedin.com/company/open-risc-v/"><img src="https://img.shields.io/badge/LinkedIn-Follow-0077B5?logo=linkedin&logoColor=white" alt="LinkedIn Follow"/></a>
  <a href="https://or5.org"><img src="https://img.shields.io/badge/Visit-or5.org-purple?logo=google-chrome&logoColor=white" alt="Visit or5.org"/></a>
</p>

</div>

A compact **RV32IM + Custom-0 DSP** core written in SystemVerilog. **QDSP** ("primordial sound / vibration") is a DSP-class 32-bit RISC-V processor for baseband, radar, and signal processing workloads, with dedicated in-pipeline saturating arithmetic and packed SIMD instructions in the custom-0 (`0x0B`) opcode space executing directly in the datapath.

---

## Overview

| | |
| :--- | :--- |
| **ISA** | `RV32IMAC + Custom-0/1 DSP` (`QMAC`, `PADD16`, `QRDACC`, `QSETACC`, `QCLR`, `QRDSAT`, `CMULR`, `CMULI`, `ACS`) |
| **Pipeline** | 2-phase in-order pipeline (Instruction Fetch / Execute-Memory-Writeback) |
| **DSP Engine** | Architectural 32-bit saturating accumulator & dual-16-bit packed SIMD arithmetic |
| **Hardware Multiplier/Divider** | Iterative multi-cycle non-blocking M-extension math unit |
| **Memory Map** | 32 KB IMEM (`0x0000_0000`), 32 KB DRAM (`0x8000_0000`), Tohost (`0x2000_0000`) |
| **Debug** | RISC-V Abstract Command Debug Port (`-DRISCV_DEBUG`) |
| **Formal** | RISC-V Formal Interface (`-DRISCV_FORMAL`) |
| **Target FPGA** | Digilent Arty A7-100T (`xc7a100tcsg324-1`) |

---

## Features

- **In-Pipeline DSP Instruction Extensions**:
  - `QMAC`: Saturating fixed-point multiply-accumulate ($acc \leftarrow acc + rs1 \times rs2$) clamped to `INT32`.
  - `PADD16`: Packed dual-16-bit SIMD signed addition with per-lane `INT16` saturation.
  - `QRDACC` / `QSETACC` / `QCLR` / `QRDSAT`: Architectural accumulator read, write, clear, and saturation flag monitoring.
- **Hardware Misaligned Memory Support**: Misaligned loads and stores complete automatically in hardware across two aligned bus beats without requiring software trap emulation.
- **Streamlined Embedded Architecture**: No CSRs or trap vectors, eliminating exception latency and branch flush penalties in deterministic DSP inner loops.
- **Integrated RVFI & Debug**: Built-in RISC-V Formal Interface verification port and abstract register/memory debug module.

---

## Resource Utilization

Synthesized and implemented with **AMD Vivado** targeting the **Digilent Arty A7-100T** FPGA (`xc7a100tcsg324-1`).

| Configuration | LUTs | BRAM | DSP |
| :--- | :---: | :---: | :---: |
| **QDSP Core** (OOC) | 2,785 | 0 | 19 |

---

## Benchmark Metrics

Measured on FPGA **Arty A7-100T**.

| Benchmark | FPGA (Arty A7-100T @ 50 MHz) |
| :--- | :--- |
| **CoreMark 1.0** (10 iter) | **2.45 CoreMark/MHz** |
| **Dhrystone 2.1** (1,000 runs) | **0.977 DMIPS/MHz** |

Detailed results: **[tests.md](tests.md)**

---

## Requirements

| Tool | Version | Purpose |
| :--- | :--- | :--- |
| **Verilator** | 5.0 or later | Cycle-accurate C++ simulation model |
| **Python** | 3.10 or later | Test assembly & smoke hex generation |
| **RISC-V GCC** | `riscv64-unknown-elf-*` or `riscv-none-elf-*` | Compiling the smoke and debug test programs |
| **Vivado (Optional)** | 2023.2 or later | FPGA synthesis & implementation on Arty A7-100T |

---

## Build & Test

A single top-level **Makefile** covers the most common workflows; the underlying scripts can also be run directly.

### Makefile targets

```bash
make              # compile RTL + run self-checking DSP smoke test
make test         # full regression suite (run_tests.sh)
make debug        # RISC-V Debug Module verification
make rvfi         # RVFI retirement trace verification
make acs          # Viterbi ACS (add-compare-select) directed test
make formal       # riscv-formal proofs
make clean        # remove simulation and build artifacts
make help         # list all targets
```

### Scripts

```bash
./build.sh        # DSP smoke test
./run_debug.sh    # debug module run-control tests
./run_acs.sh      # Viterbi ACS directed test
./run_rvfi.sh     # RVFI trace self-check
./run_tests.sh    # full regression checked against tests/expected.txt
```

For in depth results and per-test details: **[tests.md](tests.md)**.

---

## Repository Layout

```text
QDSP/
├── Makefile                    top-level build & test entry point
├── build.sh                    DSP smoke build & run
├── run_debug.sh / run_rvfi.sh  debug and RVFI verification
├── run_tests.sh                regression runner (checks tests/expected.txt)
├── tests.md                    verification & test report
├── rtl/
│   ├── qdsp_core.sv            DSP-class core with custom-0 opcode execution
│   └── qdsp_soc.sv             SoC wrapper with IMEM/DRAM/tohost
├── shared/three_sipp_esr/rtl/  shared leaf cells (ALU, MulDiv, RegFile, ...)
├── tb/                         testbenches (smoke, debug, RVFI)
├── tests/                      regression baseline (expected.txt)
├── programs/                   smoke test program
├── formal/                     riscv-formal wrapper and scripts
└── docs/                       design notes
```

---

## License

Released under the [MIT License](LICENSE) — free for commercial, research, and academic use.

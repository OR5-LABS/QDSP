<div align="center">

# QDSP

**High-Performance DSP-Class RV32IM RISC-V Core with In-Pipeline MAC & SIMD**

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-yellow" alt="License: MIT"/></a>
  <a href="https://www.linkedin.com/company/open-risc-v/"><img src="https://img.shields.io/badge/LinkedIn-Follow-0077B5?logo=linkedin&logoColor=white" alt="LinkedIn Follow"/></a>
  <a href="https://or5.org"><img src="https://img.shields.io/badge/Visit-or5.org-purple?logo=google-chrome&logoColor=white" alt="Visit or5.org"/></a>
</p>

</div>

---

**QDSP** ("primordial sound / vibration") is a synthesizable SystemVerilog DSP-class 32-bit RISC-V processor core designed for baseband, radar, and signal processing workloads. Unlike general-purpose cores, QDSP features dedicated in-pipeline saturating arithmetic and packed SIMD instructions within the custom-0 (`0x0B`) opcode space, executing directly in the datapath without peripheral bus overhead.

---

## Overview

| | |
| :--- | :--- |
| **ISA** | `RV32IM + Custom-0 DSP` (`QMAC`, `PADD16`, `QRDACC`, `QSETACC`, `QCLR`, `QRDSAT`) |
| **Pipeline** | 2-phase in-order pipeline (Instruction Fetch / Execute-Memory-Writeback) |
| **DSP Engine** | Architectural 32-bit saturating accumulator & dual-16-bit packed SIMD arithmetic |
| **Hardware Multiplier/Divider** | Iterative multi-cycle non-blocking M-extension math unit |
| **Memory Map** | 32 KB IMEM (`0x0000_0000`), 32 KB DRAM (`0x8000_0000`), Tohost (`0x2000_0000`) |
| **Debug** | RISC-V Abstract Command Debug Port (`-DRISCV_DEBUG`) |
| **Formal** | RISC-V Formal Interface (`-DRISCV_FORMAL`) |
| **Simulator** | Verilator 5.0+ |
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

| Component / Target | Slice LUTs | Logic LUTs | Memory LUTs | Registers (FF) | DSP48E1 | Block RAM | LUT Utilization |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| **QDSP Core (OOC)** | **2,785** | 2,737 | 48 | **403** | **19** | **0** | **4.4%** |

- **Target Device**: Digilent Arty A7-100T (`xc7a100tcsg324-1`)
- **Slice LUTs**: 2,785 (2,737 Logic, 48 Memory / LUTRAM) — 4.4% utilization (out of 63,400)
- **Flip-Flops (Registers)**: 403
- **DSP Slices (DSP48E1)**: 19
- **Block RAM**: 0 BRAM

---

## Benchmark Metrics

Measured in cycle-accurate Verilator simulation and bare-metal execution on physical FPGA silicon targeting the **Digilent Arty A7-100T** (`xc7a100tcsg324-1`).

| Benchmark | Simulation (Verilator) | FPGA (Arty A7-100T @ 50 MHz) |
| :--- | :--- | :--- |
| **CoreMark 1.0** (10 iterations) | **2.45 CoreMark/MHz** (406,808 cycles/iter, CRC Validated) | **2.45 CoreMark/MHz** (122.90 CoreMark, 4,068,081 cycles, CRC Validated) |
| **Dhrystone 2.1** (1,000 runs) | **0.98 DMIPS/MHz** (582 cycles/run, 85,907 Dhrystones/sec @ 50 MHz) | **0.977 DMIPS/MHz** (48.894 DMIPS, 85,907 Dhrystones/sec @ 50 MHz) |

```bash
# Run CoreMark simulation
cd coremark && ./run_coremark_10.sh

# Run Dhrystone simulation
cd dhrystone && ./run_dhrystone.sh

# Build & run benchmarks on physical Arty A7-100T FPGA
cd coremark && ./run_coremark_arty.sh
cd dhrystone && ./run_dhrystone_arty.sh
```

Detailed results, compiler flags, and methodology: **[benchmarks.md](benchmarks.md)**

---

## Requirements

| Tool | Version | Purpose |
| :--- | :--- | :--- |
| **Verilator** | 5.0 or later | Cycle-accurate C++ simulation model |
| **Python** | 3.10 or later | Test assembly & smoke hex generation |
| **RISC-V GCC** | `riscv64-unknown-elf-*` or `riscv-none-elf-*` | Bare-metal benchmark & ISA test compilation |
| **Vivado (Optional)** | 2023.2 or later | FPGA synthesis & implementation on Arty A7-100T |

---

## Build & Test

The top-level `Makefile` provides standardized targets:

```bash
make              # Compile RTL & run Verilator DSP smoke test
make test         # Run complete regression suite (run_tests.sh)
make isa          # Run official riscv-tests (rv32ui, rv32um, rv32mi)
make debug        # Run RISC-V Debug Module test suite
make rvfi         # Run RVFI formal retirement trace verification
make acs          # Run Add-Compare-Select (ACS) directed verification test
make bench        # Run CoreMark & Dhrystone benchmarks
make clean        # Clean build and simulation artifacts
make help         # Print target summary
```

Verification matrix and test status details: **[tests.md](tests.md)**

---

## Repository Structure

```text
qdsp/
├── rtl/                        # Synthesizable SystemVerilog RTL (untouched)
│   ├── qdsp_core.sv           # DSP-class core with custom-0 opcode execution
│   └── qdsp_soc.sv            # Unified SoC wrapper with IMEM/DRAM/tohost
├── shared/three_sipp_esr/rtl/         # Shared Three-SIPP-ESR sub-modules (untouched)
├── tb/                         # Testbenches (Verilator-compatible)
├── coremark/                   # Bare-metal CoreMark 1.0 suite
├── dhrystone/                  # Bare-metal Dhrystone 2.1 suite
├── programs/                   # Smoke and ACS directed test programs
├── third_party/riscv-tests/    # Official riscv-tests compliance suite
├── Makefile                    # Standardized top-level Makefile
├── benchmarks.md               # Benchmark metrics documentation
├── tests.md                    # Verification matrix documentation
└── README.md                   # Core documentation
```

---

## License

QDSP is licensed under the **MIT License**. See [LICENSE](LICENSE) for details.

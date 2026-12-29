<div align="center">

# QDSP

**RV32IMAC RISC-V Core for Fixed-Point Signal Processing**

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-yellow" alt="License: MIT"/></a>
  <a href="https://www.linkedin.com/company/open-risc-v/"><img src="https://img.shields.io/badge/LinkedIn-Follow-0077B5?logo=linkedin&logoColor=white" alt="LinkedIn Follow"/></a>
  <a href="https://or5.org"><img src="https://img.shields.io/badge/Visit-or5.org-purple?logo=google-chrome&logoColor=white" alt="Visit or5.org"/></a>
</p>

</div>

A 32-bit core for filters, transforms, correlation and channel decoding, written in SystemVerilog, with no third-party RTL dependencies.

---

## Overview

| | |
| :--- | :--- |
| **ISA** | `RV32IMAC + Zicsr + Zifencei + Zicntr` + DSP instructions in the four custom opcodes, machine mode |
| **Pipeline** | 3 stages plus a result register, in order, one instruction per cycle |
| **DSP state** | Two 64-bit accumulators, one saturating 32-bit accumulator, four pointers, a hardware loop, two Viterbi decision registers, a saturation flag |
| **DSP blocks** | 8 |
| **Branch Predictor** | gshare (256 × 2-bit) + 128-entry target buffer + 8-entry return address stack |
| **Memory Interface** | One instruction word and one data word per cycle, for clocked memories (data one cycle after the address) |
| **Interrupts** | Machine timer, software and external |
| **Memory Map** | 32 KB IMEM (`0x0000_0000`), 32 KB DRAM (`0x8000_0000`), Tohost (`0x2000_0000`) |
| **Debug** | Halt, resume and register access port (`-DRISCV_DEBUG`) |
| **Formal** | RISC-V Formal Interface (`-DRISCV_FORMAL`) |
| **Target FPGA** | Digilent Arty A7-100T (`xc7a100tcsg324-1`) |

---

## DSP Instructions

| Group | Instructions |
| :--- | :--- |
| **Dual 16×16 multiply-accumulate**, 64-bit accumulators | `MACD`, `MSUD`, `MACDS`, `MACX`, `MACXS`; complex in one cycle: `CMAC`, `CMACC` (conjugate) |
| **32×32 multiply-accumulate** | `MACW` (64 bits), `QMAC` (saturates to 32 bits) |
| **Multiply with rounding and saturation** | `PMULQ15` (two lanes), `CMULQ15`, `CMULCQ15` (complex), `MULQ31` |
| **Accumulator read** | `RDACC`: shift by 0 to 63, round, saturate to 32 or 16 bits |
| **Packed 16-bit** | `PADD16`, `PSUB16` (saturating), `PADDH16`, `PSUBH16`, `PADDJH16`, `PSUBJH16` (halving, FFT butterflies), `PMIN16`, `PMAX16`, four `PACK` forms |
| **32-bit** | `QADD`, `QSUB` (saturating), `MIN`, `MAX`, `CLIP`, `CLIPU` |
| **Viterbi** | `ACS` (one state), `ACS2` (two states, decisions collected in registers) |
| **Pointers** | `LPW`, `LPH`, `LPWR`, `SPW`, `SPH`, `SPWR`: load and store, then add a step |
| **Loop** | `LOOP`: repeats a block without counter or branch instructions |

- A multiply-accumulate on the 64-bit accumulators can **load the next operand through a pointer in the same instruction**
- Accumulating instructions run **one per cycle**, also directly after the load of their operand
- All DSP state can be read and written, so an interrupt handler can save it
- Codes that are not defined trap

Encoding and exact results: [rtl/qdsp_pkg.sv](rtl/qdsp_pkg.sv). C functions: [sw/qdsp.h](sw/qdsp.h). How it works: [docs/design-notes.md](docs/design-notes.md).

---

## Performance

Measured on a Digilent Arty A7-100T at 105 MHz, code and data in on-chip block RAM, GCC 14.2.0.

| Kernel | Plain C, cycles | DSP instructions, cycles | Gain |
| :--- | ---: | ---: | :---: |
| FIR filter, 32 taps, 256 samples, Q15 | 40,506 | 8,290 | **4.89×** |
| FIR filter, 64 taps, 256 samples, Q15 | 76,854 | 14,434 | **5.32×** |
| IIR filter, 2 biquads, 256 samples, Q15 | 9,809 | 4,660 | **2.10×** |
| IIR filter, 1 biquad and gain, 256 samples, Q31 | 16,031 | 3,826 | **4.19×** |
| FFT, 256 points, complex Q15 | 24,456 | 5,618 | **4.35×** |
| Dot product, 256 elements, Q15, 64-bit result | 2,332 | 284 | **8.21×** |
| Matrix product, 16 × 16, Q15 | 22,749 | 5,782 | **3.93×** |
| Correlation, 64 complex samples, 32 lags | 27,070 | 4,628 | **5.85×** |
| Gain, limiter, peak, 256 samples, Q15 | 3,253 | 806 | **4.04×** |
| Viterbi, K = 7, 262 steps, only `ACS` of the first QDSP | 199,959 | 114,305 | **1.75×** |
| Viterbi, K = 7, 262 steps, with `ACS2` | 199,959 | 41,463 | **4.82×** |

CoreMark: **3.735 CoreMark/MHz**, 392.2 at 105 MHz. Dhrystone 2.1: **1.724 DMIPS/MHz**, 181.1 DMIPS.

The C versions are compiled with `-O3 -funroll-loops`; both versions give the same results bit by bit, equal to a reference computed on a PC. Sources: [fpga/arty_bench/sw/dsp/](fpga/arty_bench/sw/dsp/). Details: [tests.md](tests.md).

---

## FPGA Implementation

Core only, placed and routed with AMD Vivado 2023.2 for the Artix-7 `xc7a100tcsg324-1` (slowest speed grade).

| | |
| :--- | :---: |
| Clock (timing met) | 105 MHz |
| LUTs | 6,369 |
| Registers | 2,509 |
| DSP blocks | 8 |
| Block RAM | 0 |

---

## Verification

| Method | Result |
| :--- | :--- |
| RISC-V architecture tests (`riscv-arch-test`, Sail reference) | **145 / 145** |
| Random programs compared with Spike and a separate model of the DSP instructions, interrupts included | 25,500,000 instructions, 3,909,657 of them DSP, 0 differences |
| DSP instructions of the first QDSP, compared with its RTL | 3,823,081 instructions, 0 differences |
| Upstream `riscv-tests` | 76 / 78; the other two test triggers and memory protection |
| Planted bugs | 83: 80 found, 3 without a wrong result |
| Regression suite | 6 / 6 scripts |

---

## Requirements

| Tool | Version | Purpose |
| :--- | :--- | :--- |
| **Verilator** | 5.0 or later | Cycle-accurate C++ simulation model |
| **Python** | 3.10 or later | Program images, reference data of the kernels |
| **RISC-V GCC** | `riscv-none-elf-*` or `riscv64-unknown-elf-*` | Test programs and benchmarks |
| **Vivado** | 2023.2 or later *(optional)* | FPGA builds |

---

## Build & Test

```bash
./build.sh        # smoke test
./run_acs.sh      # Viterbi ACS directed test
./run_dsp.sh      # DSP kernels in plain C and with DSP instructions, in simulation
./run_debug.sh    # debug port tests
./run_rvfi.sh     # RVFI trace self-check
./run_directed.sh # directed tests
./run_tests.sh    # full regression checked against tests/expected.txt
```

`make` runs the smoke test; `make help` lists the shortcuts for the other scripts.

---

## Repository Layout

```text
QDSP/
├── rtl/
│   ├── qdsp_pkg.sv             DSP instructions: encoding, results, control signals
│   ├── qdsp_dsp.sv             DSP unit: products, accumulators, packed arithmetic
│   ├── qdsp_fetch.sv           fetch, prediction, hardware loop
│   ├── qdsp_core.sv            decode, execute, writeback, pointers, traps, debug
│   ├── qdsp_alu.sv, qdsp_div.sv
│   └── qdsp_soc.sv             SoC wrapper with IMEM/DRAM/tohost
├── shared/three_sipp_esr/rtl/  shared sub-modules (CSRs, registers, 16-bit decoder)
├── sw/qdsp.h                   the DSP instructions as C functions
├── sw/directed/                directed test programs
├── tb/                         testbenches (smoke, debug, halt, RVFI)
├── tests/                      regression baseline
├── verif/                      architecture tests, comparison with Spike and the first core, results
├── fpga/arty_bench/            benchmarks and DSP kernels on the Arty A7-100T
├── programs/                   smoke test programs
└── docs/                       design notes
```

---

## License

Released under the [MIT License](LICENSE) — free for commercial, research, and academic use.

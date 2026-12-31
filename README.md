<div align="center">

# QDSP

**An RV32IMAC core with a fixed-point signal processing unit: filters, transforms, correlation and channel decoding in a 3-stage pipeline**

<p align="center">
  <img src="https://img.shields.io/badge/ISA-RV32IMAC%20%2B%20DSP-orange?style=flat" alt="ISA"/>
  <img src="https://img.shields.io/badge/Pipeline-3--stage%20in--order-purple?style=flat" alt="Pipeline"/>
  <img src="https://img.shields.io/badge/CoreMark%2FMHz-3.74-0969da?style=flat" alt="CoreMark/MHz"/>
  <img src="https://img.shields.io/badge/DMIPS%2FMHz-1.72-0969da?style=flat" alt="DMIPS/MHz"/>
  <img src="https://img.shields.io/badge/Artix--7-105%20MHz-0969da?style=flat" alt="Artix-7 clock"/>
  <a href="https://github.com/OR5-LABS/QDSP/actions/workflows/ci.yml"><img src="https://github.com/OR5-LABS/QDSP/actions/workflows/ci.yml/badge.svg" alt="CI"/></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-green?style=flat" alt="License: MIT"/></a>
  <a href="https://www.linkedin.com/company/open-risc-v/"><img src="https://img.shields.io/badge/LinkedIn-Follow-0077B5?style=flat" alt="LinkedIn"/></a>
  <a href="https://or5.org"><img src="https://img.shields.io/badge/Visit-or5.org-brightgreen?style=flat" alt="or5.org"/></a>
</p>

</div>

![Block diagram of QDSP: three pipeline stages and result register, multipliers, accumulators, pointers and Viterbi unit](diagram.svg)

## Overview

QDSP is a single-issue, in-order RV32IMAC core with a DSP unit in the pipeline. Two 64-bit accumulators, packed 16-bit arithmetic, pointers with automatic step and a hardware loop run the inner loops of signal processing kernels. The DSP instructions use the four custom opcodes and are available as C functions.

| | |
| :--- | :--- |
| **ISA** | `RV32IMAC_Zicsr_Zifencei` + DSP instructions in the four custom opcodes |
| **Pipeline** | 3 stages (`F`, `X`, `W`) and a result register, in order, single issue |
| **DSP unit** | Dual 16×16 and 32×32 multiply-accumulate, two 64-bit accumulators, one saturating 32-bit accumulator |
| **DSP state** | Four pointers, a hardware loop, two Viterbi decision registers, a saturation flag |
| **Branch prediction** | gshare (256 × 2 bits), 128-entry target buffer, 8-entry return stack |
| **Privilege modes** | Machine |
| **Interrupts** | Machine timer, software and external |
| **Counters** | `cycle`, `instret` and four event counters, 64 bits |
| **Memory interface** | One instruction word and one data word per cycle, clocked memories |
| **Debug** | Debug port: halt, resume, register access (`RISCV_DEBUG`); RVFI trace port (`RISCV_FORMAL`) |
| **Target FPGA** | Digilent Arty A7-100T (`xc7a100tcsg324-1`) |

## Features

- **One accumulation per cycle,** also directly after the load of its operand
- **Load with multiply-accumulate:** one instruction accumulates and loads the next operand through a pointer
- **Complex arithmetic:** a complex multiply-accumulate in one instruction, with conjugate form
- **Hardware loop:** repeats a block without counter or branch instructions and without a lost cycle between passes
- **Rounding and saturation** for Q15 and Q31 in the multiply and accumulator-read instructions
- **Viterbi:** add-compare-select for two states per instruction
- **Interrupts:** all DSP state can be saved and restored by a handler

## Performance

Arty A7-100T at 105 MHz, code and data in block RAM, GCC 14.2.0. Benchmark design and commands: [fpga/arty_bench](fpga/arty_bench).

| Benchmark | Per MHz | At 105 MHz |
| :--- | :---: | :---: |
| CoreMark, `rv32im` | **3.735 CoreMark/MHz** | 392.2 CoreMark |
| Dhrystone 2.1, no inlining | **1.725 DMIPS/MHz** | 181.1 DMIPS |

| Kernel | Plain C, cycles | DSP instructions, cycles | Gain |
| :--- | ---: | ---: | :---: |
| FIR filter, 64 taps, 256 samples, Q15 | 76,854 | 14,434 | **5.32×** |
| FFT, 256 points, complex Q15 | 24,456 | 5,618 | **4.35×** |
| Dot product, 256 elements, Q15 | 2,332 | 284 | **8.21×** |
| Viterbi, K = 7, 262 steps | 199,959 | 41,463 | **4.82×** |

All kernels: [tests.md](tests.md#8-dsp-kernels).

## FPGA Implementation

The core in the benchmark SoC, placed and routed with AMD Vivado 2023.2 for the Artix-7 `xc7a100tcsg324-1`.

| | |
| :--- | :---: |
| Clock | 105 MHz |
| LUTs | 6,369 |
| Registers | 2,509 |
| DSP blocks | 8 |
| Block RAM | 0 |

## Verification

| Method | Result |
| :--- | :--- |
| RISC-V architecture tests, Sail reference | 145 / 145 |
| Random programs compared with Spike and a DSP model | 25,500,000 instructions, 0 differences |
| DSP kernels on the board | 12 / 12 correct |
| All 2<sup>30</sup> 32-bit and all 16-bit instruction codes | 0 decoding errors |
| Regression suite | 6 / 6 scripts |

Full report: [tests.md](tests.md)

## Getting Started

### Requirements

| Tool | Version | Purpose |
| :--- | :--- | :--- |
| Verilator | 5.020 or later | Simulation |
| RISC-V GCC | `riscv-none-elf-*` or `riscv64-unknown-elf-*` | Test programs and benchmarks |
| Python | 3.10 or later | Program images |
| Vivado | 2023.2 | FPGA builds |

### Build and test

```bash
./build.sh          # smoke test
./run_tests.sh      # full regression against tests/expected.txt
./run_dsp.sh        # DSP kernels in plain C and with DSP instructions
./run_acs.sh        # Viterbi add-compare-select
./run_debug.sh      # debug port
./run_rvfi.sh       # retirement trace
./run_directed.sh   # directed tests
fpga/arty_bench/bench.sh -b dsp -f 105   # DSP kernels on the board
```

## DSP Instructions

| Group | Instructions |
| :--- | :--- |
| Dual 16×16 multiply-accumulate, 64 bits | `MACD`, `MSUD`, `MACDS`, `MACX`, `MACXS`; complex: `CMAC`, `CMACC` |
| 32×32 multiply-accumulate | `MACW` (64 bits), `QMAC` (saturates to 32 bits) |
| Multiply with rounding and saturation | `PMULQ15`, `CMULQ15`, `CMULCQ15`, `MULQ31` |
| Accumulator read | `RDACC`: shift by 0 to 63, round, saturate to 32 or 16 bits |
| Packed 16-bit | `PADD16`, `PSUB16`, `PADDH16`, `PSUBH16`, `PADDJH16`, `PSUBJH16`, `PMIN16`, `PMAX16`, four `PACK` forms |
| 32-bit | `QADD`, `QSUB`, `MIN`, `MAX`, `CLIP`, `CLIPU` |
| Viterbi | `ACS`, `ACS2` |
| Pointers and loop | `LPW`, `LPH`, `LPWR`, `SPW`, `SPH`, `SPWR`; `LOOP` |

Encoding and exact results: [rtl/qdsp_pkg.sv](rtl/qdsp_pkg.sv). C functions: [sw/qdsp.h](sw/qdsp.h). Latencies and core parameters: [docs/design-notes.md](docs/design-notes.md).

## Repository Layout

```text
QDSP/
├── rtl/                 core, DSP unit, fetch with hardware loop, simulation SoC
├── shared/              CSRs, register file, 16-bit decoder
├── sw/                  qdsp.h (DSP instructions in C), directed tests
├── programs/            smoke test programs
├── tb/                  testbenches
├── tests/               regression baseline
├── verif/               architecture tests, comparison with Spike
├── fpga/arty_bench/     benchmarks and DSP kernels for the Arty A7-100T
└── docs/                design notes
```

## Documentation

- [tests.md](tests.md): test report
- [docs/design-notes.md](docs/design-notes.md): pipeline, latencies, hardware loop, parameters
- [verif/README.md](verif/README.md): architecture tests and random comparison
- [fpga/arty_bench/README.md](fpga/arty_bench/README.md): benchmarks on the board

## License

[MIT License](LICENSE)

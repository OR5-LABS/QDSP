# Test report: QDSP

## 1. Summary

RTL under test: commit `a1d6732`; later commits change comments only. Simulator: Verilator 5.036. Compiler: GCC 14.2.0 for benchmarks, GCC 15.2.0 for the architecture tests.

| Test | What it checks | Amount | Result | Section |
| :--- | :--- | :--- | :--- | :---: |
| Repository regression | All parts, short | 6 scripts | 6 / 6 | [2](#2-repository-regression) |
| Directed tests | One subject per program | 21 programs | 21 / 21 | [3](#3-directed-tests) |
| RISC-V architecture tests | Base instructions, CSRs, traps, interrupts | 145 programs, 2 configurations | 145 / 145 each | [4](#4-risc-v-architecture-tests) |
| Random programs against Spike and a DSP model | Every retired instruction and all DSP state | 25,500,000 instructions | 0 differences | [5](#5-random-programs) |
| First QDSP against this core | The nine DSP instructions of both | 3,823,081 instructions | 0 differences | [5](#5-random-programs) |
| Upstream `riscv-tests` | Basic function of every instruction | 78 programs, 2 configurations | 76 / 78 each | [6](#6-upstream-riscv-tests) |
| Debug halts | No instruction lost or repeated | 964,934 halts | 0 failures | [7](#7-debug-halts) |
| DSP kernels | Results and cycles | 12 results | 12 correct | [8](#8-dsp-kernels) |
| Instruction codes | Decoder, every 32-bit and 16-bit code | 2<sup>30</sup> + all 16-bit codes | 0 errors | [9](#9-all-instruction-codes) |
| Planted bugs | Quality of the random comparison | 83 | 80 found, 3 without a wrong result | [10](#10-planted-bugs) |
| CoreMark, Dhrystone on the board | Speed | 2 programs | validated | [11](#11-board) |

## 2. Repository regression

`run_tests.sh` compares the exit code and the number of PASS and FAIL lines of every script with [tests/expected.txt](tests/expected.txt).

| Script | What it checks | PASS lines | Expected FAIL lines |
| :--- | :--- | :---: | :---: |
| `build.sh` | Smoke program of the first QDSP, unchanged: base instructions and the accumulator, packed and complex instructions | 1 | 0 |
| `run_acs.sh` | `ACS` test of the first QDSP, unchanged | 1 | 0 |
| `run_dsp.sh` | All DSP kernels in plain C and with DSP instructions against the reference; speed of the hardware loop | 2 | 0 |
| `run_debug.sh` | Halt, register read and write, resume, no memory traffic while halted, and a negative control that must fail | 2 | 2 |
| `run_rvfi.sh` | Consistency of the retirement trace | 1 | 0 |
| `run_directed.sh` | Directed programs, section 3 | 21 | 0 |

All six scripts pass.

## 3. Directed tests

Programs in `sw/directed/`, run by `run_directed.sh`. All 21 pass.

| Directed program | Checks |
| :--- | :--- |
| `dsp_reserved` | 25 codes in the custom opcodes that are not instructions trap and change neither registers nor DSP state |
| `dsp_loop` | Hardware loop: 0, 1, 2 and more passes, bodies of one instruction, 16-bit code, a load, a branch or a trap at the end, a branch out of and back into the body, setting it through the state registers |
| `dsp_irq_halt` | 300 interrupts inside a hardware loop; the handler saves all DSP state, uses it and restores it; result as without interrupts. The program also runs with debug halts at random moments |
| `reserved_op`, `undef_base` | Reserved encodings trap; also `ECALL`, `EBREAK`, `MRET` and `WFI` with a register field that is not zero |
| `irq` | Timer, software and external interrupt: masking, cause, priority, and 200 interrupts in a loop |
| `csr_unknown`, `csr_illegal` | Accesses to CSRs that do not exist and writes to read-only CSRs trap |
| `csr_warl`, `mepc_bit0`, `misa_mtvec` | CSRs keep implemented bits only; `misa` reports RV32IMAC and X |
| `mcycle_write`, `minstret_write`, `minstret_pairs`, `hpm_events` | Counters |
| `amo_misaligned`, `md_after_misaligned` | Misaligned atomics trap; a multiply after a misaligned load uses the complete value |
| `ret_align`, `wfi`, `hint` | Calls and returns at every halfword position; legal hints |
| `halt_stress` | Debug halts at random moments neither drop nor repeat an instruction |

## 4. RISC-V architecture tests

Suite: `riscv-arch-test` at `ff048d2`; every program compares its results with values computed by the Sail RISC-V model 0.17.1. Description of the core:
[verif/act/mkconfig.py](verif/act/mkconfig.py). Two configurations: with interrupts (`IRQ_EN = 1`, default) and without.

| Group | IRQ_EN = 1 | IRQ_EN = 0 |
| :--- | :---: | :---: |
| I | 39 / 39 | 39 / 39 |
| M | 8 / 8 | 8 / 8 |
| Zmmul | 4 / 4 | 4 / 4 |
| Zaamo | 9 / 9 | 9 / 9 |
| Zalrsc | 2 / 2 | 2 / 2 |
| Zca | 26 / 26 | 26 / 26 |
| Zicsr | 6 / 6 | 6 / 6 |
| Zicntr | 2 / 2 | 2 / 2 |
| Zifencei | 1 / 1 | 1 / 1 |
| Exceptions | 7 / 7 | 7 / 7 |
| Machine-mode CSRs and trap return (Sm) | 29 / 29 | 29 / 29 |
| Interrupts | 12 / 12 | 12 / 12 |
| **Total** | **145 / 145** | **145 / 145** |

Setup: [verif/README.md](verif/README.md).

## 5. Random programs

### Against Spike and a DSP model

Random programs run at the same time on the RTL and on Spike (`7d673bd`). The DSP instructions are executed by a separate program
([verif/spike/dspref.h](verif/spike/dspref.h)), written from the instruction list and not from the RTL, on Spike's registers and memory.

| Item | Content |
| :--- | :--- |
| Compared for every instruction | Address, encoding, trap, register result, stored words, source registers, next address, seven CSRs, `minstret`, all 15 DSP state registers |
| Compared for every program | Memory at the end |
| Generator | DSP instructions with values at the limits, pointers at any alignment, hardware loops with any last instruction, compressed code, misaligned accesses, atomics, traps, CSR accesses, codes that do not exist, self-modifying code with `FENCE.I` |
| Interrupts | Timer, software and external at random; one seed in four without. An enabled interrupt has to be taken at once |
| Seed | 10,000 instructions |

| Seeds | Target buffer | Instructions | DSP instructions | Loop jumps | Traps | Interrupts | Differences |
| :--- | :--- | ---: | ---: | ---: | ---: | ---: | :---: |
| 100000 to 100549 | 128 entries | 5,500,000 | 855,986 | 80,950 | 115,839 | 283,810 | 0 |
| 100550 to 101099 | 128 entries | 5,500,000 | 847,768 | 78,593 | 113,990 | 291,023 | 0 |
| 101100 to 101649 | 128 entries | 5,500,000 | 866,897 | 80,353 | 113,779 | 281,931 | 0 |
| 200000 to 200449 | 8 entries, 2-bit tag | 4,500,000 | 670,831 | 59,539 | 92,240 | 275,587 | 0 |
| 200450 to 200899 | 8 entries, 2-bit tag | 4,500,000 | 668,175 | 61,974 | 93,133 | 277,627 | 0 |
| **Total** | | **25,500,000** | **3,909,657** | **361,409** | **528,981** | **1,409,978** | **0** |

The 8-entry target buffer makes entries of different instructions collide. All 204 DSP codes were executed, each at least 171 times. 523,513 interrupts
arrived while a hardware loop was active; 1,214,015 came directly after the CSR write or `MRET` that enables them.

Differences that the specification allows, each counted by the bench: `SC.W` fails after another store of the same hart; misaligned atomics raise the misaligned exception; `mtvec` has
direct mode; `marchid`, `mcycle`, `mip`, `misa.X` and the event counters have their own values.

### Against the first QDSP

The nine DSP instructions of the first version, mixed with loads, stores, multiplies and additions, run on its RTL (commit `1b519b0`) and on this one:
800 programs, 6,572,699 register writes and stores compared, 0 differences.

| `QMAC` | `QRDACC` | `QCLR` | `PADD16` | `QRDSAT` | `QSETACC` | `CMULR` | `CMULI` | `ACS` |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 743,473 | 425,043 | 106,384 | 423,456 | 425,250 | 425,880 | 424,203 | 424,891 | 424,501 |

## 6. Upstream riscv-tests

`riscv-tests` at `d11abcf`, with `IRQ_EN = 1` and `IRQ_EN = 0`, same result.

| Group | Passed |
| :--- | :---: |
| `rv32ui` | 43 / 43 |
| `rv32um` | 8 / 8 |
| `rv32ua` | 10 / 10 |
| `rv32uc` | 1 / 1 |
| `rv32mi` | 14 / 16 |
| **Total** | **76 / 78** |

| Program | Reason |
| :--- | :--- |
| `rv32mi/breakpoint` | Tests the trigger registers, an optional extension |
| `rv32mi/pmpaddr` | Tests physical memory protection, an optional extension |

## 7. Debug halts

`tb/tb_qdsp_halt.sv` halts and resumes the core at random moments while a self-checking program runs. Two programs, 200 patterns each.

| Program | Content |
| :--- | :--- |
| `halt_stress` | Atomics, multiplies, divides, calls, traps, misaligned accesses |
| `dsp_irq_halt` | DSP code with a hardware loop and 300 interrupts |

964,934 halts, 0 failures.

## 8. DSP kernels

Digilent Arty A7-100T at 105 MHz, code and data in block RAM. Plain C (`-O3 -funroll-loops`) and DSP version are in one program and use the same data; every kernel
runs three times and the last run counts.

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

The expected results come from [gen.py](fpga/arty_bench/sw/dsp/gen.py), which computes them from the definitions. The FFT is also compared with a
floating-point transform (57.6 dB). The decoder returns the 256 bits that were sent, with 25 of the 524 received code bits wrong. The board
prints `DSP: PASS (0 wrong of 12)`.

In simulation the cycle counts are the same, except 9,811 instead of 9,809 for the two biquads in plain C.

## 9. All instruction codes

Every 32-bit code and every 16-bit code goes through the decode logic; the illegal-instruction signal is compared with a reference made from
`riscv-opcodes` and checked against Spike. Codes that wrongly execute: 0. Codes that wrongly trap: 0.

## 10. Planted bugs

83 bugs, one at a time in a copy of the RTL ([verif/spike/plant.py](verif/spike/plant.py)). The random programs of section 5 have to find them.

| Area | Planted | Found | Bugs found |
| :--- | ---: | ---: | :--- |
| Bypasses and waiting | 10 | 10 | bypass W to rs1 missing; bypass W to rs2 missing; bypass B to rs1 missing; bypass B to rs2 missing; RDACC does not wait for the accumulator; DSP unit does not wait for a result of B; X does not wait for a DSP result of W; late operand 1 not taken from B; late operand 2 not taken from B; late operand lost in a crossing access |
| CSRs, traps, interrupts | 11 | 11 | illegal CSR code writes the CSR; write to a read-only CSR does not trap; CSR write leaves X one cycle early; interrupt taken inside a CSR instruction; memory accessed although an interrupt is taken; wrong interrupt cause; mcause without the interrupt bit; mtval not zero for an interrupt; MRET does not restore the enable bit; timer before software interrupt; mepc keeps bit 0 |
| Legality of codes | 5 | 5 | ECALL with a register field executes; a trapped DSP instruction changes state; legality of a DSP code across two words; Zcb codes execute; unknown CSR does not trap |
| Hardware loop | 11 | 8 | a branch at the loop end counts a pass; a jump at the loop end counts a pass; loop: one pass too many; a killed instruction counts a pass; loop target after a wrong prediction; new loop registers without a flush; loop end compared without the halfword bit; half instruction kept over a loop jump |
| Pointers | 7 | 7 | a killed access moves the pointer; wrong pointer step of a MAC with load; SPWR takes the pointer from rs1; SPH stores a word; byte lanes of a pointer access; DSPRD of LLAST; LPH not sign-extended |
| Packed arithmetic, clip | 8 | 8 | carry of the subtraction, low lane; halving add rounds up; flag misses the upper lane; packed minimum unsigned; PACKLH takes the wrong half; QADD saturates to the wrong side; CLIP ignores negative values; CLIPU keeps -2^n |
| Viterbi | 6 | 6 | ACS tie goes to the second path; ACS: first sum above the limit; ACS: both sums at the limit; ACS metric wraps; ACS2 halves exchanged; decision bits exchanged |
| Products and accumulators | 19 | 19 | signs of the 32x32 product; rounding constant missing, real part; lane product uses the wrong half; imaginary part added instead of subtracted; Q15 saturation checks one bit too few; QMAC: borrow case of the saturation; QMAC: carry case of the saturation; QMAC saturates to the wrong side; RDACC: carry of the rounding; RDACC: 16-bit limit; RDACC: shift without sign; MULQ31 rounds with the wrong bit; start from zero ignored for A1; MSUD: carry; CMAC: A1 takes the real part; QSETACC keeps the flag; RDACC does not set the flag; DSPWR to A1 high; QRDACC reads the state named by rs2 |
| Base instructions | 6 | 6 | SC always succeeds; halfword across two words; remainder has the sign of the divisor; overflow of the division; SRA shifts in zeros; SLTU compares signed |
| **Total** | **83** | **80** | |

The other three do not give a wrong result:

| Bug | Reason |
| :--- | :--- |
| loop prediction not checked | X and the fetch unit count the same passes; planted together with "count ahead not loaded" it is found |
| count ahead not loaded after a redirect | X corrects the prediction; costs 2 cycles for each loop end |
| count ahead one too long | X corrects the prediction; costs 2 cycles for each loop end |

**Negative controls.** `run_debug.sh` leaves out one debug write and has to fail; the `NEGCTL` option of the trace checker corrupts one expectation at a time.

## 11. Board

Digilent Arty A7-100T at 105 MHz, code and data in block RAM, xPack GCC 14.2.0, `-march=rv32im_zicsr`. `bench.sh` programs the board and shows its report.

| Benchmark | Run | Cycles | Time | Check | Score |
| :--- | :--- | ---: | ---: | :--- | :--- |
| CoreMark 1.0 | 5,250 iterations | 1,405,494,200 | 13.39 s | CRCs correct | **3.735 CoreMark/MHz** (392.2 CoreMark) |
| Dhrystone 2.1 | 2,100,000 runs | 693,000,087 | 6.60 s | final values correct | **1.725 DMIPS/MHz** (181.1 DMIPS) |

The scores are computed from the cycle counts and rounded.
CoreMark: `-O3 -funroll-all-loops -finline-limit=10000 --param max-inline-insns-auto=200 -mbranch-cost=1 -fno-code-hoisting -fno-if-conversion2`.
Dhrystone: `-O3 -fno-inline -mbranch-cost=1 -fno-code-hoisting -fno-if-conversion2`.

The first QDSP (commit `1b519b0`) reached 2.45 CoreMark/MHz with 10 iterations and 0.977 DMIPS/MHz with 1,000 runs at 50 MHz.

## 12. FPGA implementation

AMD Vivado 2023.2, `xc7a100tcsg324-1`, 105 MHz, after place and route: setup slack +0.353 ns, hold slack +0.089 ns.

| Part | LUTs | Registers | DSP blocks |
| :--- | ---: | ---: | ---: |
| **Core** | **6,369** (6,131 logic, 238 memory) | **2,509** | **8** |
| Fetch, prediction, hardware loop | 3,204 | 507 | 0 |
| DSP unit | 1,661 | 546 | 4 |
| Divider | 429 | 236 | 0 |
| CSRs | 209 | 571 | 0 |
| Decode, execute, multiplier | 758 | 649 | 4 |

The core uses no block RAM. The first QDSP needed 2,785 LUTs and 19 DSP blocks (synthesis of the core alone).

## 13. Tool versions

| Round | Verilator | GCC | Result |
| :--- | :--- | :--- | :--- |
| Main round, sections 2 to 10 | 5.036 | 14.2.0; architecture tests 15.2.0 | as above |
| Regression with the versions of the GitHub workflow, commit `0ed1176` | 5.020 | 13.2 | 6 / 6 scripts |
| GitHub Actions, commit `0ed1176` | 5.020 | 13.2 | pass |

## 14. Errors found and fixed

Found by the random comparison during development, before `a1d6732`:

| Error | Now |
| :--- | :--- |
| A CSR instruction with `funct3` = 4 wrote the CSR | illegal instruction |
| 16-bit codes of Zcb executed | illegal instruction |

## 15. Reproducing the results

```bash
./run_tests.sh                                    # sections 2 and 3
fpga/arty_bench/sw/build.sh dsp -o dsp.mem && fpga/arty_bench/sim.sh dsp.mem   # section 8, simulation
fpga/arty_bench/bench.sh -b dsp -f 105            # section 8, board
fpga/arty_bench/bench.sh -f 105                   # CoreMark on the board
fpga/arty_bench/bench.sh -b dhrystone -f 105      # Dhrystone on the board
verif/spike/run.sh   <spike source> <spike build> build/spike 100000 550 10000   # section 5
verif/spike/plant.sh <spike source> <spike build> build/plant 4                  # section 10
verif/oldcore/run.sh build/old 101000 200         # first QDSP against this core
```

Architecture tests: [verif/README.md](verif/README.md).

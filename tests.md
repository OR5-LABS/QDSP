# Verification and test report: QDSP

QDSP is a single-issue, in-order RV32IMAC core with Zicsr, Zifencei, Zicntr and DSP instructions, machine
mode only. All results below belong to RTL commit `a1d6732`, where nothing else is stated. Simulator: Verilator 5.036.

## 1. Summary

| Method | Result |
| :--- | :--- |
| RISC-V architecture tests (`riscv-arch-test` `ff048d2`, Sail 0.17.1 reference), with interrupts | **145 / 145** |
| The same for the core built without interrupts (`IRQ_EN = 0`) | **145 / 145** |
| Random programs compared with Spike and a separate DSP model | 25,500,000 instructions, 3,909,657 of them DSP, 0 differences |
| DSP instructions of the first QDSP, compared with its RTL | 3,823,081 instructions, 0 differences |
| Upstream `riscv-tests` (`d11abcf`) | 76 / 78, the other two test features this core does not have |
| Repository regression (`run_tests.sh`) | 6 / 6 scripts, also with Verilator 5.020 and GCC 13.2 |
| Planted bugs | 83: 80 found, 3 without a wrong result |
| DSP kernels, CoreMark, Dhrystone | section 6 |

## 2. Repository regression

`run_tests.sh` compares the exit code and the number of PASS and FAIL lines of every script with
`tests/expected.txt`.

| Script | What it checks | PASS lines | Expected FAIL lines |
| :--- | :--- | :---: | :---: |
| `build.sh` | Smoke program of the first QDSP, unchanged: base instructions and the accumulator, packed and complex instructions | 1 | 0 |
| `run_acs.sh` | `ACS` test of the first QDSP, unchanged | 1 | 0 |
| `run_dsp.sh` | All DSP kernels in plain C and with DSP instructions against the reference; speed of the hardware loop | 2 | 0 |
| `run_debug.sh` | Halt, register read and write, resume, no memory traffic while halted, and a negative control that must fail | 2 | 2 |
| `run_rvfi.sh` | Consistency of the retirement trace | 1 | 0 |
| `run_directed.sh` | Directed programs, below | 21 | 0 |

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

## 3. RISC-V architecture tests

Every test compares its results with values computed by the Sail RISC-V model.

| Group | Passed |
| :--- | :---: |
| I | 39 / 39 |
| M, Zmmul | 12 / 12 |
| Zaamo, Zalrsc | 11 / 11 |
| Zca | 26 / 26 |
| Zicsr, Zicntr, Zifencei | 9 / 9 |
| Exceptions | 7 / 7 |
| Machine-mode CSRs and trap return (Sm) | 29 / 29 |
| Interrupts | 12 / 12 |
| **Total** | **145 / 145** |

The DSP instructions are not part of this suite. Setup: [verif/](verif/). Full result:
[verif/results/verification_a1d6732.txt](verif/results/verification_a1d6732.txt).

## 4. Comparison with Spike and with the first QDSP

Random programs run at the same time on the RTL and on Spike (`7d673bd`). Spike does not know the DSP
instructions; a separate program ([verif/spike/dspref.h](verif/spike/dspref.h)), written from the instruction list
and not from the RTL, executes them on Spike's registers and memory. Every retired instruction is compared: address,
encoding, trap, register result, stored words, next address, seven CSRs, `minstret`, and all 15 DSP state registers.

| Run | Target buffer | Instructions | DSP instructions | Loop jumps | Interrupts | Differences |
| :--- | :--- | ---: | ---: | ---: | ---: | :---: |
| Seeds 100000 to 101649 | 128 entries | 16,500,000 | 2,570,651 | 239,896 | 856,764 | 0 |
| Seeds 200000 to 200899 | 8 entries, 2-bit tag, so that entries collide | 9,000,000 | 1,339,006 | 121,513 | 553,214 | 0 |

An `SC.W` after another store of the same hart may fail in the core and succeed in Spike; the
specification allows both, and the bench counts these cases.

**First QDSP.** Its nine DSP instructions, mixed with loads, stores, multiplies and additions, run on its RTL
(commit `1b519b0`) and on this one. 3,823,081 DSP instructions in 800 programs, 6,572,699 register writes and stores compared, 0 differences.

**Planted bugs.** 83 errors were put into copies of the RTL, one at a time: bypasses, waiting, pointers, hardware loop, rounding, saturation, accumulators, Viterbi, fetch, CSRs, interrupts, divide. The random programs found 80. 3 do not give a wrong result:

| Not found | Reason |
| :--- | :--- |
| loop prediction not checked | a safeguard: X and the fetch unit count the same passes, so the check has nothing to correct. Planted together with "count ahead not loaded", it gives wrong results and is found |
| count ahead not loaded after a redirect | X corrects the prediction; measured cost 2 cycles for each loop end |
| count ahead one too long | X corrects the prediction; measured cost 2 cycles for each loop end |

## 5. Upstream riscv-tests

76 of 78 pass (`rv32ui`, `rv32um`, `rv32ua`, `rv32uc`, `rv32mi`).

| Test | Reason |
| :--- | :--- |
| `rv32mi/breakpoint` | Tests trigger registers, which this core does not have |
| `rv32mi/pmpaddr` | Tests physical memory protection, which this core does not have |

## 6. Benchmarks

Digilent Arty A7-100T at 105 MHz, code and data in on-chip block RAM, xPack GCC 14.2.0, `-march=rv32im_zicsr`.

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

| Benchmark | Run | Cycles | Time from cycles | Score |
| :--- | :--- | ---: | ---: | :--- |
| CoreMark 1.0 | 5,250 iterations, CRCs correct | 1,405,494,200 | 13.39 s | **3.735 CoreMark/MHz** (392.2 CoreMark) |
| Dhrystone 2.1 | 2,100,000 runs | 693,000,087 | 6.60 s | **1.724 DMIPS/MHz** (181.1 DMIPS) |

Plain C and DSP versions are in one program and use the same data; every kernel runs three times and the last run counts.
The expected results come from [gen.py](fpga/arty_bench/sw/dsp/gen.py), which computes them from the definitions; the FFT is also compared with
a floating-point transform (57.6 dB), and the decoder has to return the 256 bits that were sent although 25 of the 524 received
code bits are wrong. The cycle counts of the simulated SoC are the same, except for 2 cycles in one plain C kernel.
Board logs: [fpga/arty_bench/results/](fpga/arty_bench/results/).
The first QDSP reached 2.45 CoreMark/MHz and 0.977 DMIPS/MHz at 50 MHz (short runs).

## 7. FPGA implementation

AMD Vivado 2023.2, `xc7a100tcsg324-1`, complete benchmark SoC with block RAM, after place and route, timing met: worst setup slack
+0.353 ns, worst hold slack +0.089 ns at 105 MHz. Core only:

| Resource | Used |
| :--- | ---: |
| LUTs | 6,369 (6,131 logic, 238 memory) |
| Registers | 2,509 |
| DSP blocks | 8 |
| Block RAM | 0 |

The first QDSP needed 2,785 LUTs and 19 DSP blocks (synthesis of the core alone) and ran at 50 MHz.

## 8. Reproducing the results

```bash
./run_tests.sh                                 # section 2, needs Verilator and a RISC-V GCC
fpga/arty_bench/sw/build.sh dsp -o dsp.mem && fpga/arty_bench/sim.sh dsp.mem     # kernels in simulation
fpga/arty_bench/bench.sh -b dsp -f 105          # kernels on the board
fpga/arty_bench/bench.sh -f 105                 # CoreMark on the board
fpga/arty_bench/bench.sh -b dhrystone -f 105    # Dhrystone on the board
```

The other tests are described in [verif/README.md](verif/README.md).

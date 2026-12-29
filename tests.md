# Verification and test report: QDSP

QDSP is a single-issue, in-order RV32IMAC core with Zicsr, Zifencei, Zicntr and DSP instructions, machine
mode only. All results below belong to RTL commit `@RTL@`, where nothing else is stated. Simulator: Verilator 5.036.

## 1. Summary

| Method | Result |
| :--- | :--- |
| RISC-V architecture tests (`riscv-arch-test` `ff048d2`, Sail 0.17.1 reference), with interrupts | **@ACT1@** |
| The same for the core built without interrupts (`IRQ_EN = 0`) | **@ACT0@** |
| Random programs compared with Spike and a separate DSP model | @SPIKE@ |
| DSP instructions of the first QDSP, compared with its RTL | @OLD@ |
| Upstream `riscv-tests` (`d11abcf`) | 76 / 78, the other two test features this core does not have |
| Repository regression (`run_tests.sh`) | 6 / 6 scripts@CI@ |
| Planted bugs | @PLANT@ |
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

@ACTTABLE@

The DSP instructions are not part of this suite. Setup: [verif/](verif/). Full result:
[verif/results/@RESFILE@](verif/results/@RESFILE@).

## 4. Comparison with Spike and with the first QDSP

Random programs run at the same time on the RTL and on Spike (`7d673bd`). Spike does not know the DSP
instructions; a separate program ([verif/spike/dspref.h](verif/spike/dspref.h)), written from the instruction list
and not from the RTL, executes them on Spike's registers and memory. Every retired instruction is compared: address,
encoding, trap, register result, stored words, next address, seven CSRs, `minstret`, and all 15 DSP state registers.

@SPIKETABLE@

An `SC.W` after another store of the same hart may fail in the core and succeed in Spike; the
specification allows both, and the bench counts these cases.

**First QDSP.** Its nine DSP instructions, mixed with loads, stores, multiplies and additions, run on its RTL
(commit `1b519b0`) and on this one. @OLDLINE@

**Planted bugs.** @PLANTLINE@

## 5. Upstream riscv-tests

76 of 78 pass (`rv32ui`, `rv32um`, `rv32ua`, `rv32uc`, `rv32mi`).

| Test | Reason |
| :--- | :--- |
| `rv32mi/breakpoint` | Tests trigger registers, which this core does not have |
| `rv32mi/pmpaddr` | Tests physical memory protection, which this core does not have |

## 6. Benchmarks

@BENCH@

## 7. FPGA implementation

@IMPL@

## 8. Reproducing the results

```bash
./run_tests.sh                                 # section 2, needs Verilator and a RISC-V GCC
fpga/arty_bench/sw/build.sh dsp -o dsp.mem && fpga/arty_bench/sim.sh dsp.mem     # kernels in simulation
fpga/arty_bench/bench.sh -b dsp -f @MHZ@          # kernels on the board
fpga/arty_bench/bench.sh -f @MHZ@                 # CoreMark on the board
fpga/arty_bench/bench.sh -b dhrystone -f @MHZ@    # Dhrystone on the board
```

The other tests are described in [verif/README.md](verif/README.md).

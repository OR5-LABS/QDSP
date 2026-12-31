# QDSP - design notes

QDSP is a single-issue, in-order RV32IMAC core with a fixed-point DSP unit. All memories are
clocked: a block RAM or an SRAM macro answers one cycle after the address.

## Pipeline

| Stage | Work |
|---|---|
| F | Instruction word arrives, 16-bit code is expanded, prediction and loop registers give the next address |
| X | Decode, registers, ALU, branches, CSRs, traps, interrupts; address phase of the data memory; pointers and loop count |
| W | Load data; 32-bit product; packed arithmetic; four 16x16 products and the accumulator shift go to registers |
| B | Sums, rounding, saturation, accumulators; register write |

An instruction that leaves X is final: W and B cannot trap. All DSP state outside X changes in B,
in program order, so nothing has to be undone.

## Where DSP instructions take operands and deliver results

| Class | Operands | Result | Next instruction that needs it |
|---|---|---|---|
| Packed, pack, minimum, maximum, clip, `ACS`, `ACS2`, `QSETACC` | W | end of W | DSP unit: 0 cycles of delay; others: 1 |
| `CMULR`, `CMULI`, `PMULQ15`, `CMULQ15`, `CMULCQ15`, `RDACC`, reads of accumulator state | W | end of B | DSP unit: 1; others: 2 |
| `QMAC`, `MULQ31` | X | end of B | DSP unit: 1; others: 2 |
| `MACD` and the other 16-bit accumulating forms | W | accumulator, end of B | the next accumulation: 0; `RDACC`: 1 |
| `MACW` | X | accumulator, end of B | the same |
| Loads through a pointer | - | end of W | DSP unit: 0; others: 1 |
| Stores, steps in registers, `LOOP`, `DSPWR` | X | - | - |

An operand in W comes from a bypass behind W. This is why a load directly followed by a
multiply-accumulate loses no cycle. Operands in X wait one cycle after a load, like in the ALU.

## Accumulators and rounding

- `A0` and `A1` have 64 bits and wrap; just under 2^33 products of two 16-bit numbers always fit.
- `RDACC` shifts in W and rounds and saturates in B. It adds half of the last place (2^(n-1)) before the
  shift, so ties go up. `MULQ31` uses the same rounding and saturation.
- For products in Q15 half of the last place is added inside the DSP blocks.
- `QMAC` keeps the first QDSP's accumulator of 32 bits with saturation after every step. It is
  separate from `A0` and `A1`.
- The flag is set by every instruction that saturates a result of arithmetic. `ACS`, `ACS2`, `CLIP` and `CLIPU` leave it alone.

## Pointers

`P0` to `P3` are registers of X. A load or store uses the pointer as the address, then adds a constant or a
register. Pointers in the general registers would need a second write port in the register file;
separate ones also keep the address path short and leave more registers for data. The accumulating
instructions have no result, so their `rd` is free for a load: `MACD` with load computes a
sum and fetches the next operand in one cycle.

Accesses across a word boundary work and take one cycle more.

## Hardware loop

`LOOP rs1, label` runs the code from the next instruction to the one at `label` `rs1` times (0 counts as 1).
Registers: `LSTART`, `LLAST` (address of the last instruction), `LCOUNT` (passes left).

- F compares its address with `LLAST`, like one more entry of the target buffer, and counts ahead. No cycle is lost
  between passes, also for a body of one instruction. The end of the loop costs nothing.
- X counts the passes that really happened and checks F. A redirect loads the count of X into F.
- `LOOP` and writes to the three registers start the fetch again (2 cycles).
- A branch, a jump, `MRET`, `LOOP` or a write of the loop registers as the last instruction ignores the loop.
- A trap or interrupt on the last instruction does not count as a pass. A handler that uses a loop
  itself has to save the three registers.
- The hardware loop is the innermost loop; outer loops use ordinary branches.

For full speed, put 32-bit instructions at the start of the body and align it to 4 bytes.

## Saving the state in an interrupt handler

`DSPRD` and `DSPWR` reach all 15 registers. Write register 0 (the 32-bit accumulator) and the flag with `DSPWR`,
not with `QSETACC`, which clears the flag. `sw/directed/dsp_irq_halt.S` contains a complete handler.
A handler that does not use DSP instructions has nothing to save.

## Other waiting

| Case | Cycles |
|---|---|
| Result of a load, `MUL`, atomic in the next instruction | 1 |
| Wrong prediction, `FENCE.I`, trap, `MRET` | 2 |
| CSR instruction | 2 more; 3 more if it writes |
| Divide | 3 to 20, by the size of the quotient |
| `AMO` | 2 more |

An interrupt is taken before the instruction in X unless that is a divide or CSR instruction that
has started.

## Choice of the instructions

The kernels in `fpga/arty_bench/sw/dsp` use the accumulating forms `MACD`, `CMAC`, `CMACC` and `MACW`, `RDACC`, the
Q15 and Q31 products, the halving butterflies, `PACKLL`, `PACKLH`, `PACKHH`, `PMIN16`, `PMAX16`, `MAX`, `ACS`,
`ACS2`, the pointers and the loop. The others share the hardware of these and are for further
fixed-point code: `CMULCQ15` (inverse transforms), `MSUD`, `MACDS`, `MACX`, `MACXS`, `PSUB16`, `PACKHL`,
`QADD`, `QSUB`, `MIN`, `CLIP`, `CLIPU`. The nine instructions of the first QDSP are kept.

## Differences from the first QDSP

The first version (two phases, 50 MHz, no CSRs) is in the history of this repository, commit `1b519b0`.

| | First QDSP | Now |
|---|---|---|
| Nine DSP instructions (`QMAC` ... `CMULI`, `ACS`) | | same encodings, same results |
| `funct7` of these instructions | ignored | must be 0; other values are new instructions or trap |
| Unknown instructions | ignored | illegal-instruction trap |
| CSRs, traps, interrupts, `FENCE.I` | none | machine mode, three interrupts |
| `ECALL`, `EBREAK` | ignored | trap; with `RISCV_DEBUG`, `EBREAK` halts as before |
| Misaligned atomics | done at the aligned address | trap |
| Memories | answer in the same cycle | answer one cycle after the address |
| Debug port | | same signals and use; memory traffic of instructions before the halt is finished first |
| `rvfi_trap`, `rvfi_intr` | always 0 | used |

## Parameters

| Parameter | Default | Meaning |
|---|---|---|
| `RESET_PC` | 0 | first instruction |
| `IRQ_EN` | 1 | timer, software and external interrupt; with 0 `mie` reads zero |
| `BPRED` | 1 | branch prediction; the hardware loop works without it |
| `BHT_BITS`, `BTB_BITS`, `BTB_TAG` | 8, 7, 0 | size of the predictor; tag 0 = whole address |

## Memory map of the simulation SoC

| Address | Use |
|---|---|
| `0x0000_0000` | instruction memory, 32 KB |
| `0x8000_0000` | data memory, 32 KB |
| `0x2000_0000` | `tohost`: result of a test program |
| `0x2000_0010` | interrupt lines {external, software, timer} |

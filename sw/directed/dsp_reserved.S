# Encodings in the four custom opcodes that are not instructions trap and change nothing.
    .include "common.inc"
    .include "dsp.inc"
    .option norvc
    .section .text.init, "ax"
    .globl _start
_start:
    la   t0, handler
    csrw mtvec, t0
    li   s0, 0
    li   a1, 0x7fff7fff
    li   a2, 0x80000000
    li   a3, 0x1234
    DSPWR 0, a1
    DSPWR 14, x0
    .insn r 0x0b, 7, 1, a3, a1, a2     # custom-0
    .insn r 0x0b, 6, 2, a3, a1, a2
    .insn r 0x0b, 4, 3, a3, a1, a2
    .insn r 0x0b, 4, 4, a3, a1, a2
    .insn r 0x0b, 0, 5, a3, a1, a2
    .insn r 0x0b, 3, 64, a3, a1, a2
    .insn r 0x2b, 0, 2, a3, a1, a2     # custom-1
    .insn r 0x2b, 1, 12, a3, x0, x3
    .insn r 0x2b, 1, 32, a3, x0, x3
    .insn r 0x2b, 1, 0, a3, a1, x3
    .insn r 0x2b, 2, 0, a3, x0, x15
    .insn r 0x2b, 2, 0, a3, x0, x16
    .insn r 0x2b, 3, 0, a3, a1, x0
    .insn r 0x2b, 3, 0, x0, a1, x15
    .insn r 0x2b, 4, 0, a3, a1, a2
    .insn i 0x5b, 0, a3, x4, 4         # custom-2
    .insn r 0x5b, 2, 1, a3, x0, a2
    .insn r 0x5b, 3, 0, x0, a1, a2     # LOOP with rs2
    .insn r 0x5b, 3, 64, x0, a1, x0    # LOOP backwards
    .insn r 0x5b, 6, 0, x4, a1, a2
    .insn r 0x5b, 7, 0, a3, x0, a2
    .insn r 0x7b, 0, 32, x0, a1, a2    # custom-3
    .insn r 0x7b, 0, 0, a3, a1, a2
    .insn r 0x7b, 0, 8, x0, a1, a2
    .insn r 0x7b, 6, 1, x0, a1, a2
    li   a0, 2
    li   t0, 25
    bne  s0, t0, 1f                    # every one traps
    li   a0, 3
    li   t0, 0x1234
    bne  a3, t0, 1f                    # none writes rd
    li   a0, 4
    DSPRD t1, 0
    bne  t1, a1, 1f                    # or state
    .irp n, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14
    DSPRD t1, \n
    bnez t1, 1f
    .endr
    li   a0, 1
1:  PASS_FAIL
    .align 2
handler:
    csrr t0, mcause
    li   a0, 5
    addi t0, t0, -2
    bnez t0, 1b
    addi s0, s0, 1
    csrr t0, mepc
    addi t0, t0, 4
    csrw mepc, t0
    mret

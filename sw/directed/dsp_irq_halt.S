# Interrupts (and, in the halt test, debug halts) in the middle of DSP code. The handler saves the
# complete DSP state, uses accumulators, pointers and a loop itself, and restores the state. The
# results with 300 interrupts must be those of the same code without interrupts.
    .include "common.inc"
    .include "dsp.inc"
    .section .text.init, "ax"
    .globl _start
_start:
    la   t0, handler
    csrw mtvec, t0
    li   sp, 0x80004000
    li   s0, 0x20000010
    li   s1, 0                          # interrupts taken
    li   t0, 0x888
    csrw mie, t0
    li   s2, 0x80001000                 # data
    li   t0, 0x12345678
    li   t1, 64
    mv   t2, s2
1:  sw   t0, 0(t2)
    slli t3, t0, 13
    xor  t0, t0, t3
    srli t3, t0, 17
    xor  t0, t0, t3
    slli t3, t0, 5
    xor  t0, t0, t3
    addi t2, t2, 4
    addi t1, t1, -1
    bnez t1, 1b
    li   s5, 0                          # line value: no interrupts in the first run
    li   s6, 0x80002000
    jal  work
    csrsi mstatus, 8
    li   s5, 1                          # an interrupt in every pass
    li   s6, 0x80002100
    jal  work
    csrci mstatus, 8
    li   a0, 2
    li   t0, 300
    bne  s1, t0, fail
    li   t0, 0x80002000
    li   t1, 17
2:  lw   t2, 0(t0)
    lw   t3, 256(t0)
    li   a0, 3
    bne  t2, t3, fail
    addi t0, t0, 4
    addi t1, t1, -1
    bnez t1, 2b
    li   a0, 1
fail:
    PASS_FAIL
work:                                   # 10 times a loop of 30 passes, then all state to (s6)
    .irp n, 0, 1, 2, 3, 4, 5, 6, 7
    DSPWR \n, x0
    .endr
    li   s7, 10
3:  DSPWR 8, s2
    addi t0, s2, 128
    DSPWR 9, t0
    li   a1, 0
    li   a2, 0
    li   t0, 30
    LOOP t0, 5f
    MACLP 0, 0, a1, a1, a2, 0
    sw   s5, 0(s0)
    MACLP 7, 0, a2, a2, a1, 1
    .insn r 0x0b, 0, 0, a3, a1, a2      # QMAC
    .insn r 0x2b, 0, 1, a4, a1, a2      # ACS2
5:  .insn r 0x7b, 5, 1, x0, a1, a4      # MACW A1
    addi s7, s7, -1
    bnez s7, 3b
    .irp n, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 14
    DSPRD t0, \n
    sw   t0, 4 * \n(s6)
    .endr
    sw   a3, 60(s6)
    sw   a4, 64(s6)
    ret
    .align 2
handler:
    addi sp, sp, -80
    sw   t0, 60(sp)
    sw   t1, 64(sp)
    .irp n, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14
    DSPRD t0, \n
    sw   t0, 4 * \n(sp)
    .endr
    sw   x0, 0(s0)                      # line off
    li   t0, 0x80001080
    DSPWR 9, t0
    li   t0, 5
    li   t1, 0
    LOOP t0, 5f
    MACLP 6, 0, t1, t1, t1, 1
    .insn r 0x2b, 0, 1, x0, t1, t1
5:  .insn r 0x0b, 0, 0, x0, t1, t1
    lw   t0, 0(sp)
    DSPWR 0, t0
    .irp n, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14
    lw   t0, 4 * \n(sp)
    DSPWR \n, t0
    .endr
    addi s1, s1, 1
    lw   t0, 60(sp)
    lw   t1, 64(sp)
    addi sp, sp, 80
    mret

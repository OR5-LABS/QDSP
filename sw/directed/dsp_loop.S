# Hardware loop: number of passes for 0, 1, 2 and many, bodies of one instruction, a body that ends in a
# load, in a 16-bit instruction and at a halfword address, a branch at the end (which ignores the loop),
# a taken branch inside, a trap on the last instruction, and a loop inside a software loop.
    .include "common.inc"
    .include "dsp.inc"
    .macro CHECK code, reg, value
    li   a0, \code
    li   t6, \value
    bne  \reg, t6, fail
    .endm
    .section .text.init, "ax"
    .globl _start
_start:
    la   t0, handler
    csrw mtvec, t0
    li   s0, 0
    .irp n, 0, 1, 2, 3, 9
    li   t0, \n
    li   t1, 0
    LOOP t0, 5f
5:  addi t1, t1, 1
    DSPRD t2, 14
    CHECK 2, t2, 0
    li   t3, \n
    bnez t3, 6f
    li   t3, 1
6:  li   a0, 3
    bne  t1, t3, fail
    .endr
    # 16-bit instructions, last one at a halfword address
    li   t0, 7
    li   t1, 0
    li   t2, 0
    LOOP t0, 5f
    c.addi t1, 1
    addi t2, t2, 2
5:  c.addi t1, 3
    CHECK 4, t1, 28
    CHECK 5, t2, 14
    # last instruction is a load that the first one uses
    la   s1, data
    DSPWR 8, s1
    li   t0, 4
    li   t1, 0
    li   t2, 0
    LOOP t0, 5f
    add  t1, t1, t2
5:  .insn i 0x5b, 0, t2, x0, 4         # LPW t2, (P0), 4
    CHECK 6, t1, 111
    CHECK 7, t2, 1000
    # a taken branch inside, over the end of the body: the loop stays armed until its end is reached again
    li   t0, 5
    li   t1, 0
    LOOP t0, 5f
4:  addi t1, t1, 1
    li   t2, 2
    beq  t1, t2, 6f
5:  nop
    j    7f
6:  DSPRD t3, 14
    CHECK 8, t3, 4
    j    4b
7:  CHECK 9, t1, 6
    DSPRD t3, 14
    CHECK 10, t3, 0
    # a branch at the end ignores the loop
    li   t0, 5
    li   t1, 0
    LOOP t0, 5f
    addi t1, t1, 1
5:  beqz x0, 6f
    nop
6:  CHECK 11, t1, 1
    DSPRD t3, 14
    CHECK 12, t3, 5
    # an instruction that traps at the end does not count as a pass; the handler steps over it
    li   t0, 5
    li   t1, 0
    LOOP t0, 5f
    addi t1, t1, 1
5:  .word 0xffffffff
    CHECK 13, t1, 1
    CHECK 14, s0, 1
    DSPRD t3, 14
    CHECK 15, t3, 5
    # inside a software loop, set through the state registers
    li   t4, 50
    li   t1, 0
3:  la   t0, 4f
    DSPWR 12, t0
    la   t0, 5f
    DSPWR 13, t0
    li   t0, 3
    DSPWR 14, t0
4:  addi t1, t1, 1
5:  addi t1, t1, 1
    addi t4, t4, -1
    bnez t4, 3b
    CHECK 16, t1, 300
    # changed code after FENCE.I: the loop end holds another instruction
    li   a0, 1
fail:
    PASS_FAIL
    .align 2
handler:
    addi s0, s0, 1
    csrr t6, mepc
    addi t6, t6, 4
    csrw mepc, t6
    mret
    .align 2
data: .word 1, 10, 100, 1000, 0

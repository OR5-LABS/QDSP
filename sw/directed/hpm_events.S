# mhpmcounter3..6 count the selected events: 5 loads, 6 stores, 3 branches, 4 taken branches.
    .option norvc
    .section .text.init, "ax"
    .globl _start
_start:
    li   t0, 5
    csrw mhpmevent3, t0
    li   t0, 6
    csrw mhpmevent4, t0
    li   t0, 3
    csrw mhpmevent5, t0
    li   t0, 4
    csrw mhpmevent6, t0
    li   a1, 0x80000100
    lw   t0, 0(a1)
    lw   t0, 0(a1)
    sw   t0, 0(a1)
    li   t1, 3
1:  addi t1, t1, -1
    bnez t1, 1b                # 3 branches, 2 taken
    csrw mhpmevent3, x0
    csrw mhpmevent4, x0
    csrw mhpmevent5, x0
    csrw mhpmevent6, x0
    csrr t0, mhpmcounter3
    li   t1, 2
    bne  t0, t1, fail
    csrr t0, mhpmcounter4
    li   t1, 1
    bne  t0, t1, fail
    csrr t0, mhpmcounter5
    li   t1, 3
    bne  t0, t1, fail
    csrr t0, mhpmcounter6
    li   t1, 2
    bne  t0, t1, fail
pass:
    li   a0, 1
    j    done
fail:
    li   a0, 2
done:
    li   t6, 0x20000000
    sw   a0, 0(t6)
1:  j    1b

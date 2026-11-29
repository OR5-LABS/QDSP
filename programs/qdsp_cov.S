// programs/qdsp_cov.S — coverage closure stimulus for QDSP
.section .text.init, "ax"
.globl _start

_start:
    li   sp, 0x80008000

    // 1. Trap setup
    la   t0, trap_handler
    csrw mtvec, t0

    // 2. CSR coverage
    li   t1, 0x12345678
    csrw mcause, t1
    csrw mtval, t1
    csrw mscratch, t1
    csrw mepc, t1

    csrwi mscratch, 0x1F
    csrsi mscratch, 0x05
    csrci mscratch, 0x02

    // 3. Multiplier / Divider full operations
    li   t0, 0x80000000
    li   t1, -1
    div  t2, t0, t1         // overflow
    rem  t2, t0, t1
    div  t2, t0, x0         // div by zero
    divu t2, t0, x0
    rem  t2, t0, x0
    remu t2, t0, x0
    mulh t2, t0, t1
    mulhsu t2, t0, t1
    mulhu t2, t0, t1

    // Normal multi-cycle divisions
    li   a0, 1000
    li   a1, 7
    div  a2, a0, a1
    rem  a3, a0, a1
    divu a4, a0, a1
    remu a5, a0, a1
    li   a0, -1000
    div  a2, a0, a1
    rem  a3, a0, a1

    // 4. DRAM byte/halfword memory transactions
    li   t2, 0x80001000
    li   t3, 0xA5C3F012
    sw   t3, 0(t2)
    sb   t3, 4(t2)
    sh   t3, 6(t2)
    lb   t4, 4(t2)
    lbu  t4, 4(t2)
    lh   t4, 6(t2)
    lhu  t4, 6(t2)

    // 5. Custom DSP operations (0x0B & 0x2B)
    li   t0, 10
    li   t1, 20
    .insn r 0x0B, 2, 0, x0, x0, x0   // QCLR
    .insn r 0x0B, 0, 0, t2, t0, t1   // QMAC
    .insn r 0x0B, 1, 0, t2, x0, x0   // QRDACC
    .insn r 0x0B, 3, 0, t2, t0, t1   // PADD16
    .insn r 0x0B, 4, 0, t2, x0, x0   // QRDSAT
    .insn r 0x0B, 5, 0, x0, t0, x0   // QSETACC
    .insn r 0x0B, 6, 0, t2, t0, t1   // CMULR
    .insn r 0x0B, 7, 0, t2, t0, t1   // CMULI
    .insn r 0x2B, 0, 0, t2, t0, t1   // ACS (custom-1)

    // 6. Traps (ecall, ebreak)
    ecall
    .word 0x00100073

    // 7. Success: write 1 to tohost (0x20000000)
pass:
    li   t0, 0x20000000
    li   t1, 1
    sw   t1, 0(t0)

loop:
    wfi
    j loop

trap_handler:
    csrr t6, mepc
    addi t6, t6, 4
    csrw mepc, t6
    mret

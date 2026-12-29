# DSP instructions for the directed tests (encoding: rtl/qdsp_pkg.sv)
    .macro DSPRD rd, n
    .insn r 0x2b, 2, 0, \rd, x0, x\n
    .endm
    .macro DSPWR n, rs
    .insn r 0x2b, 3, 0, x0, \rs, x\n
    .endm
    .macro LOOP rs, last
    .insn b 0x5b, 3, \rs, x0, \last
    .endm
    .macro MACLP op, k, rd, a, b, p
    .insn r 0x7b, \op, \k + 4 + 8 * \p, \rd, \a, \b
    .endm

// ============================================================================
// isa/env/riscv_test.h — Naada's bare-metal environment for the OFFICIAL
// riscv-tests ISA suite (third_party/riscv-tests). MIT, like the rest of this
// repository; it replaces the upstream env/p, which needs machine-mode CSRs
// and a trap handler that Naada does not implement.
//
// Naada is an RV32IM core with NO CSRs and NO trap support: it never takes an
// exception, so there is no mtvec to program and no trap handler to enter.
// The environment therefore signals the result by storing directly to the
// SoC's tohost word at 0x2000_0000 (see isa/naada_isa_soc.sv):
//   PASS -> 1 ; FAIL -> (TESTNUM << 1) | 1 , then spin.
// Code and data link contiguously at 0x8000_0000 into one unified RAM
// (see isa/env/link.ld), which is what the official tests expect.
// ============================================================================
#ifndef _ENV_NAADA_TEST_H
#define _ENV_NAADA_TEST_H

#define TESTNUM gp

// ISA selectors appear as bare leading tokens in the test bodies. Naada always
// executes in a single (machine-like) privilege level with no CSRs, so they are
// all no-ops here.
#define RVTEST_RV32U
#define RVTEST_RV64U
#define RVTEST_RV32M
#define RVTEST_RV64M
#define RVTEST_RV32S
#define RVTEST_RV64S
#define RVTEST_RV32UF
#define RVTEST_RV64UF

// No CSR writes: Naada implements none, and no trap can occur to need a vector.
#define RVTEST_CODE_BEGIN          \
        .section .text.init;       \
        .align 6;                  \
        .globl _start;             \
_start:

#define RVTEST_CODE_END

#define RVTEST_PASS                \
        li   t1, 0x20000000;       \
        li   t2, 1;                \
        sw   t2, 0(t1);            \
1:      j    1b;

#define RVTEST_FAIL                \
        li   t1, 0x20000000;       \
        slli t2, TESTNUM, 1;       \
        ori  t2, t2, 1;            \
        sw   t2, 0(t1);            \
1:      j    1b;

#define RVTEST_DATA_BEGIN .align 4; .global begin_signature; begin_signature:
#define RVTEST_DATA_END   .align 4; .global end_signature;   end_signature:

#endif

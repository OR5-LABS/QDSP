// ============================================================================
// riscv_test.h — QDSP bare-metal environment for the official riscv-tests.
//
// This file is NOT vendored code: it is an OR5 Labs original (MIT, same as the
// rest of this repository) that replaces the upstream riscv-tests `env/p`
// environment. It lives next to the vendored suite so one -I picks both up.
//
// Why a custom env: the upstream `p` environment sets up mtvec/mstatus/medeleg
// and signals PASS/FAIL with `ecall` caught by an M-mode trap handler. QDSP
// implements no CSRs and takes no traps (SYSTEM decodes as a NOP — see
// rtl/qdsp_core.sv), so none of that works here. Instead:
//
//   * entry point  : _start in .text.init, linked at 0x0 — QDSP resets its PC
//                    to 0 (there is no RESET_PC parameter on qdsp_core).
//   * tohost       : 0x2000_0000, the same verdict word qdsp_soc watches.
//                    PASS stores 1; FAIL stores (TESTNUM<<1)|1.
//   * trap vector  : none. QDSP cannot take a trap, so there is no handler to
//                    install; a test that relies on trapping is not run (see
//                    run_isa.sh's skip list and README "Known limitations").
//
// Everything is machine mode, which can execute the U-mode test bodies.
// ============================================================================
#ifndef _ENV_QDSP_TEST_H
#define _ENV_QDSP_TEST_H

#define TESTNUM gp

// ISA selectors appear as bare leading tokens in the test bodies; they are
// no-ops here because QDSP always executes in a single privilege level.
#define RVTEST_RV32U
#define RVTEST_RV64U
#define RVTEST_RV32M
#define RVTEST_RV64M
#define RVTEST_RV32S
#define RVTEST_RV64S
#define RVTEST_RV32UF
#define RVTEST_RV64UF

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

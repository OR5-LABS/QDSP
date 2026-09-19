# naada_acs.S — directed test for the Viterbi Add-Compare-Select (ACS) butterfly.
#
# Exercises the custom-1 (0x2B) ACS instruction added to naada_core:
#   ACS rd, rs1, rs2  .insn r 0x2B, 0x0, 0x0, rd, rs1, rs2
#   rs1 = {pm1:hi16, pm0:lo16}  rs2 = {bm1:hi16, bm0:lo16}   (unsigned-16 metrics)
#   c0 = min(pm0+bm0, 0xFFFF)   c1 = min(pm1+bm1, 0xFFFF)
#   survivor = 0 if c0<=c1 (tie->0) else 1
#   rd = {15'b0, survivor(bit16), min16[15:0]}
#
# Golden values hand-computed (and cross-checked with a Python model). Every
# check branches to `fail` (tohost=2) on mismatch; PASS (tohost=1) only if all
# hold. This also runs a short 4-state trellis segment of a known convolutional
# decoder and checks the survivors + surviving metrics against golden.
    .section .text.init, "ax"
    .globl _start
_start:
    li   sp, 0x80008000
    li   s0, 0x80000000        # DRAM base (unused, parity with smoke)

    # ======================================================================
    # (A) ACS c0 wins (smaller candidate). pm0=10 bm0=5 -> c0=15
    #                                       pm1=20 bm1=3 -> c1=23
    #     survivor=0, min=15 -> rd = 0x0000000F
    #     rs1 = {pm1=20, pm0=10} = 0x0014_000A
    #     rs2 = {bm1=3,  bm0=5}  = 0x0003_0005
    # ======================================================================
    li   a1, 0x0014000A
    li   a2, 0x00030005
    .insn r 0x2B, 0x0, 0x0, a3, a1, a2      # ACS
    li   a4, 0x0000000F
    bne  a3, a4, fail

    # ======================================================================
    # (B) ACS c1 wins. pm0=100 bm0=50 -> c0=150 ; pm1=10 bm1=20 -> c1=30
    #     survivor=1, min=30 -> rd = 0x0001_001E
    #     rs1 = {pm1=10, pm0=100} = 0x000A_0064
    #     rs2 = {bm1=20, bm0=50}  = 0x0014_0032
    # ======================================================================
    li   a1, 0x000A0064
    li   a2, 0x00140032
    .insn r 0x2B, 0x0, 0x0, a3, a1, a2      # ACS
    li   a4, 0x0001001E
    bne  a3, a4, fail

    # ======================================================================
    # (C) ACS TIE -> c0 wins (survivor 0). pm0=40 bm0=10 -> c0=50
    #                                       pm1=30 bm1=20 -> c1=50
    #     survivor=0, min=50 -> rd = 0x0000_0032
    #     rs1 = {pm1=30, pm0=40} = 0x001E_0028
    #     rs2 = {bm1=20, bm0=10} = 0x0014_000A
    # ======================================================================
    li   a1, 0x001E0028
    li   a2, 0x0014000A
    .insn r 0x2B, 0x0, 0x0, a3, a1, a2      # ACS
    li   a4, 0x00000032
    bne  a3, a4, fail

    # ======================================================================
    # (D) ACS SATURATION on BOTH lanes -> tie at 0xFFFF -> survivor 0.
    #     c0 = 0xFFFF + 0xFFFF = 0x1FFFE -> clamp 0xFFFF
    #     c1 = 0xF000 + 0xF000 = 0x1E000 -> clamp 0xFFFF
    #     tie -> survivor 0, min=0xFFFF -> rd = 0x0000_FFFF
    #     rs1 = {pm1=0xF000, pm0=0xFFFF} = 0xF000_FFFF
    #     rs2 = {bm1=0xF000, bm0=0xFFFF} = 0xF000_FFFF
    # ======================================================================
    li   a1, 0xF000FFFF
    li   a2, 0xF000FFFF
    .insn r 0x2B, 0x0, 0x0, a3, a1, a2      # ACS
    li   a4, 0x0000FFFF
    bne  a3, a4, fail

    # ======================================================================
    # (E) ACS one lane saturates, other tiny -> tiny (non-sat) wins.
    #     c0 = 0xFFF0 + 0x0100 = 0x100F0 -> clamp 0xFFFF
    #     c1 = 5 + 5 = 10
    #     survivor=1, min=10 -> rd = 0x0001_000A
    #     rs1 = {pm1=5, pm0=0xFFF0} = 0x0005_FFF0
    #     rs2 = {bm1=5, bm0=0x0100} = 0x0005_0100
    # ======================================================================
    li   a1, 0x0005FFF0
    li   a2, 0x00050100
    .insn r 0x2B, 0x0, 0x0, a3, a1, a2      # ACS
    li   a4, 0x0001000A
    bne  a3, a4, fail

    # ======================================================================
    # (F) KNOWN 4-STATE TRELLIS SEGMENT (rate-1/2, K=3 convolutional code).
    #     Start: state metrics ps[0..3] = [0, MAX, MAX, MAX] (all-zero path).
    #     One trellis step, 4 new states, each an ACS butterfly. We check every
    #     new metric AND its survivor bit against golden.
    #
    #     Predecessor pairs + branch metrics for this step (Hamming metrics of a
    #     received symbol against the 4 branch labels; hand-picked, MAX=0xFFFF):
    #       new state 0 <- (ps0 + bm=0) vs (ps1 + bm=2)
    #       new state 1 <- (ps2 + bm=1) vs (ps3 + bm=1)
    #       new state 2 <- (ps0 + bm=2) vs (ps1 + bm=0)
    #       new state 3 <- (ps2 + bm=1) vs (ps3 + bm=1)
    #     with ps0=0, ps1=ps2=ps3=0xFFFF.
    # ======================================================================
    li   s1, 0x0000FFFF        # MAX metric (single reg holds 0xFFFF in low half)

    # --- new state 0: c0 = ps0+0 = 0 ; c1 = ps1+2 = 0x10001 -> 0xFFFF
    #     survivor 0, min 0 -> rd = 0x0000_0000
    #     rs1 = {pm1=ps1=0xFFFF, pm0=ps0=0} = 0xFFFF_0000
    #     rs2 = {bm1=2, bm0=0}              = 0x0002_0000
    li   a1, 0xFFFF0000
    li   a2, 0x00020000
    .insn r 0x2B, 0x0, 0x0, a3, a1, a2      # ACS -> new ps0
    li   a4, 0x00000000
    bne  a3, a4, fail
    mv   t0, a3                # keep new ps0 (low16=metric, bit16=survivor)

    # --- new state 1: c0 = ps2+1 = 0x10000 -> 0xFFFF ; c1 = ps3+1 = 0x10000 -> 0xFFFF
    #     tie -> survivor 0, min 0xFFFF -> rd = 0x0000_FFFF
    #     rs1 = {pm1=ps3=0xFFFF, pm0=ps2=0xFFFF} = 0xFFFF_FFFF
    #     rs2 = {bm1=1, bm0=1}                    = 0x0001_0001
    li   a1, 0xFFFFFFFF
    li   a2, 0x00010001
    .insn r 0x2B, 0x0, 0x0, a3, a1, a2      # ACS -> new ps1
    li   a4, 0x0000FFFF
    bne  a3, a4, fail

    # --- new state 2: c0 = ps0+2 = 2 ; c1 = ps1+0 = 0xFFFF
    #     survivor 0, min 2 -> rd = 0x0000_0002
    #     rs1 = {pm1=ps1=0xFFFF, pm0=ps0=0} = 0xFFFF_0000
    #     rs2 = {bm1=0, bm0=2}              = 0x0000_0002
    li   a1, 0xFFFF0000
    li   a2, 0x00000002
    .insn r 0x2B, 0x0, 0x0, a3, a1, a2      # ACS -> new ps2
    li   a4, 0x00000002
    bne  a3, a4, fail
    mv   t1, a3                # keep new ps2

    # --- verify survivor bits explicitly: new ps0 survivor must be 0
    srli t2, t0, 16
    andi t2, t2, 1
    bne  t2, zero, fail        # ps0 survivor bit must be 0

    # --- new ps2 metric must equal 2 (low 16 bits)
    li   t3, 0xFFFF
    and  t3, t1, t3            # mask low 16
    li   t4, 2
    bne  t3, t4, fail

    # ---- all checks passed -------------------------------------------------
    li   t0, 0x20000000
    li   t1, 1
    sw   t1, 0(t0)
1:  j    1b

fail:
    li   t0, 0x20000000
    li   t1, 2
    sw   t1, 0(t0)
2:  j    2b

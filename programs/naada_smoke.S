# naada_smoke.S — functional smoke for the DISTINCT Naada DSP core.
#
# Exercises the OWN naada_core pipeline: RV32IM base (arith/branch/load-store/
# muldiv) PLUS the real in-pipeline custom-0 (0x0B) DSP ISA:
#
#   QMAC   rd,rs1,rs2  .insn r 0x0B, 0x0, 0x0, rd, rs1, rs2  ; acc += rs1*rs2 (sat INT32), rd<-acc
#   QRDACC rd          .insn r 0x0B, 0x1, 0x0, rd, x0, x0    ; rd <- acc
#   QCLR              .insn r 0x0B, 0x2, 0x0, x0, x0, x0     ; acc<-0, sat<-0
#   PADD16 rd,rs1,rs2  .insn r 0x0B, 0x3, 0x0, rd, rs1, rs2  ; packed dual-16 sat add
#   QRDSAT rd          .insn r 0x0B, 0x4, 0x0, rd, x0, x0    ; rd <- sat flag
#   QSETACC rd,rs1     .insn r 0x0B, 0x5, 0x0, rd, rs1, x0   ; acc <- rs1, sat<-0
#
# Every check branches to `fail` (tohost=2) on mismatch; PASS (tohost=1) only if
# all hold. All expected values hand-computed below.
    .section .text.init, "ax"
    .globl _start
_start:
    li   sp, 0x80008000
    li   s0, 0x80000000        # DRAM base

    # ======================================================================
    # (A) ARITHMETIC self-checks (RV32I ALU).
    # ======================================================================
    li   a1, 6
    li   a2, 7
    add  a3, a1, a2            # 13
    li   a4, 13
    bne  a3, a4, fail

    li   a1, 100
    li   a2, 58
    sub  a3, a1, a2            # 42
    li   a4, 42
    bne  a3, a4, fail

    li   a1, 0xF0F0F0F0
    li   a2, 0x0FF00FF0
    and  a3, a1, a2            # 0x00F000F0
    li   a4, 0x00F000F0
    bne  a3, a4, fail

    li   a1, 0xFF00FF00
    li   a2, 0x0F0F0F0F
    xor  a3, a1, a2            # 0xF00FF00F
    li   a4, 0xF00FF00F
    bne  a3, a4, fail

    li   a1, 1
    sll  a3, a1, 20            # 0x00100000
    li   a4, 0x00100000
    bne  a3, a4, fail

    li   a1, 0x80000000
    srai a3, a1, 4             # 0xF8000000 (arith)
    li   a4, 0xF8000000
    bne  a3, a4, fail

    # ======================================================================
    # (B) RV32M multiply / divide (multi-cycle unit + stall handshake).
    # ======================================================================
    li   a1, 6
    li   a2, 7
    mul  a3, a1, a2            # 42
    li   a4, 42
    bne  a3, a4, fail

    li   a1, 100
    li   a2, 7
    div  a3, a1, a2            # 14
    li   a4, 14
    bne  a3, a4, fail

    li   a1, 100
    li   a2, 7
    rem  a3, a1, a2            # 2
    li   a4, 2
    bne  a3, a4, fail

    li   a1, -1
    li   a2, -1
    mul  a3, a1, a2            # 1
    li   a4, 1
    bne  a3, a4, fail

    # ======================================================================
    # (C) BRANCH: taken and not-taken.
    # ======================================================================
    li   a1, 5
    li   a2, 9
    blt  a1, a2, taken_ok      # 5<9 -> taken
    j    fail
taken_ok:
    blt  a2, a1, fail          # 9<5 false -> must NOT branch

    # ======================================================================
    # (D) LOAD / STORE round-trip through DRAM (also tests load-wait FSM).
    # ======================================================================
    li   t3, 0xCAFEBABE
    sw   t3, 0(s0)
    li   t4, 0x0000005A
    sw   t4, 4(s0)
    lw   t5, 0(s0)
    bne  t5, t3, fail
    lw   t5, 4(s0)
    bne  t5, t4, fail
    li   t3, 0x11223344
    sw   t3, 8(s0)
    lbu  t5, 8(s0)             # low byte 0x44
    li   t4, 0x44
    bne  t5, t4, fail
    lhu  t5, 10(s0)           # high half 0x1122
    li   t4, 0x1122
    bne  t5, t4, fail

    # ======================================================================
    # (E) DSP QMAC: clear, acc += 3*4=12, acc += 5*6=30  => 42.
    # ======================================================================
    .insn r 0x0B, 0x2, 0x0, x0, x0, x0      # QCLR
    li   a1, 3
    li   a2, 4
    .insn r 0x0B, 0x0, 0x0, a3, a1, a2      # QMAC -> acc=12, a3=12
    li   a4, 12
    bne  a3, a4, fail
    li   a1, 5
    li   a2, 6
    .insn r 0x0B, 0x0, 0x0, a3, a1, a2      # QMAC -> acc=42, a3=42
    li   a4, 42
    bne  a3, a4, fail
    .insn r 0x0B, 0x1, 0x0, a5, x0, x0      # QRDACC a5
    li   a4, 42
    bne  a5, a4, fail

    # ======================================================================
    # (F) DSP QCLR then QRDACC must be 0.
    # ======================================================================
    .insn r 0x0B, 0x2, 0x0, x0, x0, x0      # QCLR
    .insn r 0x0B, 0x1, 0x0, a5, x0, x0      # QRDACC
    bne  a5, zero, fail

    # ======================================================================
    # (G) DSP POSITIVE saturation: acc=0, QMAC 0x40000000 * 2 = 0x80000000
    #     (=2^31) > INT32_MAX -> acc clamps to 0x7FFFFFFF, sat flag sets.
    # ======================================================================
    .insn r 0x0B, 0x2, 0x0, x0, x0, x0      # QCLR (also clears sat)
    li   a1, 0x40000000
    li   a2, 2
    .insn r 0x0B, 0x0, 0x0, a3, a1, a2      # QMAC -> clamp to MAX
    li   a4, 0x7FFFFFFF
    bne  a3, a4, fail
    .insn r 0x0B, 0x4, 0x0, a5, x0, x0      # QRDSAT
    andi a5, a5, 1
    beq  a5, zero, fail                     # sat flag must be set

    # ======================================================================
    # (H) DSP NEGATIVE saturation via QSETACC seed + QMAC:
    #     QSETACC acc=-1000000, then QMAC 0x40000000 * -3 = -3,221,225,472;
    #     sum = -3,222,225,472 < INT32_MIN -> clamp to 0x80000000, sat sets.
    # ======================================================================
    .insn r 0x0B, 0x2, 0x0, x0, x0, x0      # QCLR (clears sat)
    li   a1, -1000000
    .insn r 0x0B, 0x5, 0x0, a3, a1, x0      # QSETACC acc=-1000000, a3=-1000000
    li   a4, -1000000
    bne  a3, a4, fail
    li   a1, 0x40000000
    li   a2, -3
    .insn r 0x0B, 0x0, 0x0, a3, a1, a2      # QMAC -> clamp to MIN
    li   a4, 0x80000000
    bne  a3, a4, fail
    .insn r 0x0B, 0x4, 0x0, a5, x0, x0      # QRDSAT
    andi a5, a5, 1
    beq  a5, zero, fail                     # sat flag set

    # ======================================================================
    # (I) DSP PADD16 packed dual-16 saturating add.
    #     rs1 = 0x7000_0005, rs2 = 0x2000_0007
    #     lo: 0x0005 + 0x0007 = 0x000C (no sat)
    #     hi: 0x7000 + 0x2000 = 0x9000 = 36864 > 32767 -> clamp 0x7FFF
    #     result = 0x7FFF_000C, sat flag sets.
    # ======================================================================
    .insn r 0x0B, 0x2, 0x0, x0, x0, x0      # QCLR (clears sat)
    li   a1, 0x70000005
    li   a2, 0x20000007
    .insn r 0x0B, 0x3, 0x0, a3, a1, a2      # PADD16
    li   a4, 0x7FFF000C
    bne  a3, a4, fail
    .insn r 0x0B, 0x4, 0x0, a5, x0, x0      # QRDSAT
    andi a5, a5, 1
    beq  a5, zero, fail                     # hi lane clamped -> sat set

    #     negative-lane case:
    #     rs1 = 0x8000_FFFF (hi=-32768, lo=-1), rs2 = 0xFFFF_0001 (hi=-1, lo=1)
    #     lo: -1 + 1 = 0 -> 0x0000
    #     hi: -32768 + -1 = -32769 < -32768 -> clamp 0x8000
    #     result = 0x8000_0000
    .insn r 0x0B, 0x2, 0x0, x0, x0, x0      # QCLR
    li   a1, 0x8000FFFF
    li   a2, 0xFFFF0001
    .insn r 0x0B, 0x3, 0x0, a3, a1, a2      # PADD16
    li   a4, 0x80000000
    bne  a3, a4, fail

    #     no-saturation case: 0x0001_0002 + 0x0003_0004 = 0x0004_0006
    .insn r 0x0B, 0x2, 0x0, x0, x0, x0      # QCLR
    li   a1, 0x00010002
    li   a2, 0x00030004
    .insn r 0x0B, 0x3, 0x0, a3, a1, a2      # PADD16
    li   a4, 0x00040006
    bne  a3, a4, fail
    .insn r 0x0B, 0x4, 0x0, a5, x0, x0      # QRDSAT
    andi a5, a5, 1
    bne  a5, zero, fail                     # no clamp -> sat must be 0

    # ======================================================================
    # (J) EDGE: PADD16 EXACT positive boundary (32767) must NOT saturate.
    #     hi: 0x4000 + 0x3FFF = 0x7FFF = 32767 = INT16_MAX exactly -> keep.
    #     lo: 0x0001 + 0x0001 = 0x0002.  result = 0x7FFF_0002, sat=0.
    # ======================================================================
    .insn r 0x0B, 0x2, 0x0, x0, x0, x0      # QCLR (clears sat)
    li   a1, 0x40000001
    li   a2, 0x3FFF0001
    .insn r 0x0B, 0x3, 0x0, a3, a1, a2      # PADD16
    li   a4, 0x7FFF0002
    bne  a3, a4, fail
    .insn r 0x0B, 0x4, 0x0, a5, x0, x0      # QRDSAT
    andi a5, a5, 1
    bne  a5, zero, fail                     # boundary, no clamp -> sat must be 0

    # ======================================================================
    # (K) EDGE: QMAC lands EXACTLY on INT32_MAX (0x7FFFFFFF) -> no clamp.
    #     QSETACC acc=0x7FFFFFFE, QMAC 1*1=1 -> sum=0x7FFFFFFF exactly. sat=0.
    # ======================================================================
    .insn r 0x0B, 0x2, 0x0, x0, x0, x0      # QCLR (clears sat)
    li   a1, 0x7FFFFFFE
    .insn r 0x0B, 0x5, 0x0, a3, a1, x0      # QSETACC acc=0x7FFFFFFE
    li   a1, 1
    li   a2, 1
    .insn r 0x0B, 0x0, 0x0, a3, a1, a2      # QMAC -> acc=0x7FFFFFFF (exact MAX)
    li   a4, 0x7FFFFFFF
    bne  a3, a4, fail
    .insn r 0x0B, 0x4, 0x0, a5, x0, x0      # QRDSAT
    andi a5, a5, 1
    bne  a5, zero, fail                     # exact boundary -> sat must be 0

    # ======================================================================
    # (L) EDGE: sticky-sat semantics. A saturating QMAC sets sat; a following
    #     CLEAN PADD16 (no clamp) with NO QCLR must leave sat STILL set (1).
    # ======================================================================
    .insn r 0x0B, 0x2, 0x0, x0, x0, x0      # QCLR (clears sat)
    li   a1, 0x40000000
    li   a2, 2
    .insn r 0x0B, 0x0, 0x0, a3, a1, a2      # QMAC -> clamp MAX, sat<-1
    li   a1, 0x00010001
    li   a2, 0x00010001
    .insn r 0x0B, 0x3, 0x0, a3, a1, a2      # PADD16 clean (0x0002_0002), no clamp
    li   a4, 0x00020002
    bne  a3, a4, fail
    .insn r 0x0B, 0x4, 0x0, a5, x0, x0      # QRDSAT
    andi a5, a5, 1
    beq  a5, zero, fail                     # sticky: sat must STILL be 1

    # ======================================================================
    # (M) EDGE: QMAC multiply-by-zero (empty product) leaves acc unchanged,
    #     no saturation. QCLR -> acc=0; QMAC 0*0x7FFFFFFF -> acc stays 0, sat=0.
    # ======================================================================
    .insn r 0x0B, 0x2, 0x0, x0, x0, x0      # QCLR
    li   a1, 0
    li   a2, 0x7FFFFFFF
    .insn r 0x0B, 0x0, 0x0, a3, a1, a2      # QMAC -> acc unchanged = 0
    bne  a3, zero, fail
    .insn r 0x0B, 0x1, 0x0, a5, x0, x0      # QRDACC
    bne  a5, zero, fail
    .insn r 0x0B, 0x4, 0x0, a5, x0, x0      # QRDSAT
    andi a5, a5, 1
    bne  a5, zero, fail                     # zero product -> sat must be 0

    # ======================================================================
    # (N) DSP COMPLEX MULTIPLY (FFT twiddle kernel): CMULR / CMULI.
    #   rs1={b:hi16,a:lo16} rs2={d:hi16,c:lo16} for (a+bi)*(c+di).
    #   real = a*c-b*d  (CMULR, funct3=0x6)   imag = a*d+b*c  (CMULI, funct3=0x7)
    #
    #   Case 1: (3+4i)*(1+2i) = -5 + 10i.  [hand: 3*1-4*2=-5 ; 3*2+4*1=10]
    #     rs1=0x0004_0003 (b=4,a=3)  rs2=0x0002_0001 (d=2,c=1)
    #     CMULR = 0xFFFFFFFB (-5)     CMULI = 0x0000000A (10)
    # ======================================================================
    li   a1, 0x00040003
    li   a2, 0x00020001
    .insn r 0x0B, 0x6, 0x0, a3, a1, a2      # CMULR -> real = -5
    li   a4, 0xFFFFFFFB
    bne  a3, a4, fail
    .insn r 0x0B, 0x7, 0x0, a3, a1, a2      # CMULI -> imag = 10
    li   a4, 0x0000000A
    bne  a3, a4, fail
    # negative-control note: CMULR (real=-5) and CMULI (imag=10) are DISTINCT;
    # were the two funct3 selects swapped/aliased, at least one bne would fire.

    #   Case 2: FFT twiddle W = -i (c=0, d=-1): (5+7i)*(0-1i) = 7 - 5i.
    #     [hand: 5*0-7*(-1)=7 ; 5*(-1)+7*0=-5]
    #     rs1=0x0007_0005 (b=7,a=5)  rs2=0xFFFF_0000 (d=-1,c=0)
    #     CMULR = 0x00000007 (7)      CMULI = 0xFFFFFFFB (-5)
    li   a1, 0x00070005
    li   a2, 0xFFFF0000
    .insn r 0x0B, 0x6, 0x0, a3, a1, a2      # CMULR -> 7
    li   a4, 0x00000007
    bne  a3, a4, fail
    .insn r 0x0B, 0x7, 0x0, a3, a1, a2      # CMULI -> -5
    li   a4, 0xFFFFFFFB
    bne  a3, a4, fail

    #   Case 3: full-range magnitude (proves exact 32-bit, no truncation).
    #     (32767+32767i)*(32767-32767i):
    #       real = 32767*32767 - 32767*(-32767) = 2*32767^2 = 0x7FFE0002
    #       imag = 32767*(-32767) + 32767*32767 = 0
    #     rs1=0x7FFF_7FFF (b=32767,a=32767)  rs2=0x8001_7FFF (d=-32767,c=32767)
    li   a1, 0x7FFF7FFF
    li   a2, 0x80017FFF
    .insn r 0x0B, 0x6, 0x0, a3, a1, a2      # CMULR -> 0x7FFE0002
    li   a4, 0x7FFE0002
    bne  a3, a4, fail
    .insn r 0x0B, 0x7, 0x0, a3, a1, a2      # CMULI -> 0
    bne  a3, zero, fail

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

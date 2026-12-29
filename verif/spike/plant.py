#!/usr/bin/env python3
"""plant.py <repository copy>: writes planted bugs into the RTL of a copy, all at once, each switched on by
+BUG=<number>. Number 0 is the unchanged core. plant.sh builds the copy once and runs every bug.
Without an argument: prints the list."""
import sys
C, F, D, S = "rtl/qdsp_core.sv", "rtl/qdsp_fetch.sv", "rtl/qdsp_dsp.sv", "shared/three_sipp_esr/rtl/three_sipp_esr_csr.sv"
V, A = "rtl/qdsp_div.sv", "rtl/qdsp_alu.sv"
# file, name, text in the RTL, expression to change, wrong expression
B = [
 (C, "bypass W to rs1 missing", "wire m1   = w_wr && (w_rd == rs1);", "w_wr", "1'b0"),
 (C, "bypass W to rs2 missing", "wire m2   = w_wr && (w_rd == rs2);", "w_wr", "1'b0"),
 (C, "bypass B to rs1 missing", "wire n1   = b_wr && (b_rd == rs1);", "b_wr", "1'b0"),
 (C, "bypass B to rs2 missing", "wire n2   = b_wr && (b_rd == rs2);", "b_wr", "1'b0"),
 (C, "RDACC does not wait for the accumulator", "(d_sel && w_acc)", "w_acc", "1'b0"),
 (C, "DSP unit does not wait for a result of B", "(is_custom && w_slow2 && (m1 || m2))", "w_slow2", "1'b0"),
 (C, "X does not wait for a DSP result of W", "is_load || is_mul || (is_custom && !d_xrd) || is_amo", "is_custom", "1'b0"),
 (C, "late operand 1 not taken from B", "w_late1    <= m1;", "m1", "1'b0"),
 (C, "late operand 2 not taken from B", "w_late2    <= m2;", "m2", "1'b0"),
 (C, "late operand lost in a crossing access", "w_opa <= wa; w_opb", "wa", "w_opa"),
 (C, "illegal CSR code writes the CSR", "x_v && csr_wen && legal && !csr_bad", "legal", "1'b1"),
 (C, "write to a read-only CSR does not trap", "(csr_wen && csr_num[11:10] == 2'b11)", "csr_wen", "1'b0"),
 (C, "CSR write leaves X one cycle early", "(csr_wen ? 2'd3 : 2'd2)", "2'd3", "2'd2"),
 (C, "interrupt taken inside a CSR instruction", "irq_q && !div_run && (csr_st == 2'd0)", "(csr_st == 2'd0)", "1'b1"),
 (C, "memory accessed although an interrupt is taken", "x_go && legal && !amo_mis && !irq_now;", "!irq_now", "1'b1"),
 (C, "wrong interrupt cause", "irq_now ? irq_cause_q : exc_ill", "irq_cause_q", "4'd7"),
 (C, "mcause without the interrupt bit", "q_int    <= irq_now;", "irq_now", "1'b0"),
 (C, "mtval not zero for an interrupt", "exc_tval  = irq_now ? 32'd0", "32'd0", "x_pc"),
 (C, "a branch at the loop end counts a pass", "!(is_branch || is_jal", "is_branch", "1'b0"),
 (C, "a jump at the loop end counts a pass", "|| is_jal || is_jalr || is_mret || d_lpset);", "is_jalr", "1'b0"),
 (C, "loop: one pass too many", "(lp_cnt > 32'd2) : (lp_cnt > 32'd1);", "32'd2", "32'd1"),
 (C, "a killed instruction counts a pass", "else if (x_commit && lp_here) lp_cnt", "x_commit", "x_go"),
 (C, "loop target after a wrong prediction", "x_loop     ? {lp_start, 1'b0} :", "{lp_start, 1'b0}", "x_seq"),
 (C, "loop prediction not checked", "x_loop ? !x_ploop :", "!x_ploop", "1'b0"),
 (C, "new loop registers without a flush", "is_fencei || d_lpset || x_mispred", "d_lpset", "1'b0"),
 (C, "a killed access moves the pointer", "if (x_commit && d_ptr) ", "x_commit", "x_go"),
 (C, "wrong pointer step of a MAC with load", "(opcode == OP_C3) ? 32'd4", "32'd4", "32'd2"),
 (C, "SPWR takes the pointer from rs1", "(funct3 == 3'd6) ? rd[1:0] : rs1[1:0]", "rd[1:0]", "rs1[1:0]"),
 (C, "SPH stores a word", "(opcode == OP_C2 && d_half) ? 2'd1", "2'd1", "(is_store ? 2'd2 : 2'd1)"),
 (C, "byte lanes of a pointer access", "d_ptr ? p_addr[1:0] : ls_off", "p_addr[1:0]", "2'b00"),
 (C, "DSPRD of LLAST", "x_state = {lp_last, 1'b0};", "lp_last", "lp_start"),
 (C, "signs of the 32x32 product", "mul_sb = is_custom ||", "is_custom", "1'b0"),
 (C, "SC always succeeds", "sc_ok = resv_valid &&", "resv_valid", "1'b1"),
 (C, "halfword across two words", "w_width == 2'd1 && w_alu[1:0] == 2'b11", "2'b11", "2'b10"),
 (C, "LPH not sign-extended", "funct3[2] && !d_ptr;", "funct3[2] && !d_ptr", "funct3[2] || d_ptr"),
 (C, "ECALL with a register field executes", "if ({rd, rs1} != 10'd0) legal = 1'b0;", "{rd, rs1}", "10'd0"),
 (C, "a trapped DSP instruction changes state", ".go(w_done && w_custom && !w_trap)", "w_custom", "(w_instr[4:0] == 5'b01011)"),
 (F, "count ahead not loaded after a redirect", "l_cnt <= lp_cnt; l_more", "lp_cnt", "l_cnt"),
 (F, "count ahead one too long", "l_more <= (l_cnt > 32'd2);", "32'd2", "32'd1"),
 (F, "loop end compared without the halfword bit", "wire            at_last = (pc[XLEN-1:1] == lp_last);", "pc[XLEN-1:1]", "{pc[XLEN-1:2], lp_last[1]}"),
 (F, "legality of a DSP code across two words", "dsp_legal(raw)", "raw", "imem_rdata"),
 (F, "Zcb codes execute", "(h16[1:0] == 2'b00 && h16[15:13] == 3'b100)", "3'b100", "3'b111"),
 (F, "half instruction kept over a loop jump", "seq_strad && !ptaken;", "!ptaken", "!btaken"),
 (F, "unknown CSR does not trap", "default: csr_exists = 1'b0;", "1'b0", "1'b1"),
 (D, "carry of the subtraction, low lane", "{17{c.sub_l}}) + {16'd0, c.sub_l};", "{16'd0, c.sub_l}", "17'd0"),
 (D, "halving add rounds up", "c.halve ? sl[16:1]", "sl[16:1]", "16'((sl + 17'd1) >> 1)"),
 (D, "flag misses the upper lane", "(c.padd && (ol || ou))", "ou", "1'b0"),
 (D, "packed minimum unsigned", "wire lt_l = (al < bl)", "(al < bl)", "($unsigned(al) < $unsigned(bl))"),
 (D, "PACKLH takes the wrong half", "((packs[0] ^ packs[1]) ? ah : al)", "(packs[0] ^ packs[1])", "packs[0]"),
 (D, "QADD saturates to the wrong side", "qov ? {qs[32], {31{!qs[32]}}}", "qs[32], {31{!qs[32]}}", "!qs[32], {31{qs[32]}}"),
 (D, "CLIP ignores negative values", "((~a & cm) != 32'd0)", "((~a & cm) != 32'd0)", "1'b0"),
 (D, "CLIPU keeps -2^n", "(c.opt ? 32'd0 : cm)", "32'd0", "cm"),
 (D, "ACS tie goes to the second path", "lt = (s1[15:0] < s0[15:0]);", "(s1[15:0] < s0[15:0])", "(s1[15:0] <= s0[15:0])"),
 (D, "ACS: first sum above the limit", "(s0[16] ? (s1[15:0] != 16'hFFFF) : lt);", "(s1[15:0] != 16'hFFFF)", "lt"),
 (D, "ACS: both sums at the limit", "(s0[16] ? (s1[15:0] != 16'hFFFF) : lt);", "(s1[15:0] != 16'hFFFF)", "1'b1"),
 (D, "ACS metric wraps", "c0 = s0[15:0] | {16{s0[16]}};", "{16{s0[16]}}", "16'd0"),
 (D, "ACS2 halves exchanged", "c.acs2 ? {v1[15:0], v0[15:0]}", "{v1[15:0], v0[15:0]}", "{v0[15:0], v1[15:0]}"),
 (D, "decision bits exchanged", "vr1 <= {d_s1, vr1[31:1]};", "d_s1", "d_s0"),
 (D, "rounding constant missing, real part", "m_ll <= al * bl   + $signed({17'd0, c.r_pair, 14'd0});", "c.r_pair", "1'b0"),
 (D, "lane product uses the wrong half", "hl_b = c.pm ? bh : bl;", "c.pm", "1'b0"),
 (D, "imaginary part added instead of subtracted", "{34{d.sub_i}}) + {33'd0, d.sub_i};", "{33'd0, d.sub_i}", "34'd0"),
 (D, "Q15 saturation checks one bit too few", "(t[33:30] != 4'h0) && (t[33:30] != 4'hF)", "(t[33:30] != 4'h0)", "(t[33:31] != 3'h0)"),
 (D, "QMAC: borrow case of the saturation", "up_1 = m_eq ? h_m1 : (acc32[31] && h_0);", "h_0", "h_m1"),
 (D, "QMAC: carry case of the saturation", "up_0 = m_eq ? h_0  : (!acc32[31] && h_m1);", "h_m1", "1'b0"),
 (D, "QMAC saturates to the wrong side", "m_ok ? m_lo[31:0] : {d_p[63], {31{!d_p[63]}}};", "d_p[63], {31{!d_p[63]}}", "acc32[31], {31{!acc32[31]}}"),
 (D, "RDACC: carry of the rounding", "s_lo[33] ? s_n :", "s_n", "s_z"),
 (D, "RDACC: 16-bit limit", "(s_lo[31:15] == 17'd0 ||", "s_lo[31:15] == 17'd0", "s_lo[31:16] == 16'd0"),
 (D, "RDACC: shift without sign", "wire  [64:0] a_sh  = $unsigned($signed({a_rd, 1'b0}) >>> {sh5, rs2f});", "$unsigned($signed({a_rd, 1'b0}) >>> {sh5, rs2f})", "({a_rd, 1'b0} >> {sh5, rs2f})"),
 (D, "MULQ31 rounds with the wrong bit", "c.q31 ? p64[30] :", "p64[30]", "p64[29]"),
 (D, "start from zero ignored for A1", "acc1 <= (acc1 & {64{!d.a_clr}})", "!d.a_clr", "1'b1"),
 (D, "MSUD: carry", "(add0 ^ {64{d.a_neg}}) + {63'd0, d.a_neg};", "{63'd0, d.a_neg}", "64'd0"),
 (D, "CMAC: A1 takes the real part", "d.a_im1 ? e_im : add0;", "e_im", "e_re"),
 (D, "QSETACC keeps the flag", "if (d.qclr || d.qset) flag", "d.qset", "1'b0"),
 (D, "RDACC does not set the flag", "|| (d.r_sel && s_o)", "s_o", "1'b0"),
 (D, "DSPWR to A1 high", "3'd5: acc1[63:32] <= d_a;", "d_a", "{d_a[31:1], 1'b0}"),
 (D, "QRDACC reads the state named by rs2", "(c.r_acc32 || c.r_flag) ?", "(c.r_acc32 || c.r_flag)", "c.r_flag"),
 (S, "MRET does not restore the enable bit", "mstatus[MIE_BIT]  <= mstatus[MPIE_BIT];", "mstatus[MPIE_BIT]", "1'b0"),
 (S, "timer before software interrupt", "(mip[3]  & mie[3])  ? 4'd3  : 4'd7;", "(mip[3]  & mie[3])", "(mip[3] & mie[3] & !(mip[7] & mie[7]))"),
 (S, "mepc keeps bit 0", "mepc     <= {csr_wdata[31:1], 1'b0};", "1'b0}", "csr_wdata[0]}"),
 (V, "remainder has the sign of the divisor", "(is_rem ? a[31] :", "a[31]", "b[31]"),
 (V, "overflow of the division", "(b == 32'hFFFF_FFFF);", "32'hFFFF_FFFF", "32'hFFFF_FFFE"),
 (A, "SRA shifts in zeros", "!left && alt && a[31]", "a[31]", "1'b0"),
 (A, "SLTU compares signed", "(!op[0] && (a[31] ^ b[31]))", "!op[0]", "1'b1"),
]
if len(sys.argv) < 2:
    for i, b in enumerate(B): print(i + 1, b[1])
    sys.exit()
R = sys.argv[1] + "/"
for i, (f, name, ctx, good, wrong) in enumerate(B):
    s = open(R + f).read()
    if i and B[i-1][2] == ctx and B[i-1][3] == good:                   # second bug in the same place
        old = f"(qdsp_pkg::bug_n == {i} ? {B[i-1][4]} : {good})"; assert s.count(old) == 1, (i + 1, name)
        open(R + f, "w").write(s.replace(old, f"(qdsp_pkg::bug_n == {i+1} ? {wrong} : {old})")); continue
    assert s.count(ctx) == 1, (i + 1, name, s.count(ctx)); assert ctx.count(good) >= 1, (i + 1, name)
    if good.startswith("qs[32],") or good.startswith("d_p[63],"):      # inside braces: a whole concatenation
        new = ctx.replace("{" + good + "}", f"(qdsp_pkg::bug_n == {i+1} ? {{{wrong}}} : {{{good}}})", 1)
    elif good == "1'b0}": new = ctx.replace(good, f"(qdsp_pkg::bug_n == {i+1} && csr_wdata[0])}}", 1)
    elif good == "1'b0" or good == "s_n" or True: new = ctx.replace(good, f"(qdsp_pkg::bug_n == {i+1} ? {wrong} : {good})", 1)
    assert new != ctx, name; s = s.replace(ctx, new); open(R + f, "w").write(s)
p = R + "rtl/qdsp_pkg.sv"; s = open(p).read(); s = s.replace("package qdsp_pkg;\n", "package qdsp_pkg;\n  int bug_n = 0;\n", 1); open(p, "w").write(s)
p = R + "rtl/files.sh"; s = open(p).read(); s = s.replace(" $R/rtl/qdsp_pkg.sv", "").replace("\n$R/rtl/qdsp_pkg.sv", "\n").replace('QDSP_RTL="', 'QDSP_RTL="$R/rtl/qdsp_pkg.sv ', 1); open(p, "w").write(s)
p = R + "verif/spike/dut.sv"; s = open(p).read(); s = s.replace("endmodule", '  initial if (!$value$plusargs("BUG=%d", qdsp_pkg::bug_n)) qdsp_pkg::bug_n = 0;\nendmodule'); open(p, "w").write(s)
print(len(B), "bugs")

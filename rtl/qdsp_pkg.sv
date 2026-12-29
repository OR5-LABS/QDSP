// ============================================================================
// qdsp_pkg.sv - the DSP instructions: encoding, legality and control signals.
//
// custom-0 (0x0B), R-type: rd, rs1, rs2. h/l = upper/lower half, 16-bit lanes signed.
//   funct7 funct3
//     0      0  QMAC      acc32 = sat32(acc32 + rs1*rs2); rd = acc32
//     0      1  QRDACC    rd = acc32
//     0      2  QCLR      acc32 = 0, flag = 0
//     0      3  PADD16    rd = sat16(rs1 + rs2) in both lanes
//     0      4  QRDSAT    rd = flag
//     0      5  QSETACC   acc32 = rs1, flag = 0; rd = rs1
//     0      6  CMULR     rd = rs1.l*rs2.l - rs1.h*rs2.h
//     0      7  CMULI     rd = rs1.l*rs2.h + rs1.h*rs2.l
//     1      0  PSUB16    rd = sat16(rs1 - rs2) in both lanes
//     1      1  PADDH16   rd = (rs1 + rs2) >> 1 in both lanes
//     1      2  PSUBH16   rd = (rs1 - rs2) >> 1 in both lanes
//     1      3  PADDJH16  rd = (rs1 + j*rs2) >> 1     complex, h = imaginary part
//     1      4  PSUBJH16  rd = (rs1 - j*rs2) >> 1
//     1      5  PMIN16    minimum in both lanes
//     1      6  PMAX16    maximum in both lanes
//     2      0  PACKLL    rd = {rs2.l, rs1.l}
//     2      1  PACKHH    rd = {rs2.h, rs1.h}
//     2      2  PACKLH    rd = {rs2.l, rs1.h}
//     2      3  PACKHL    rd = {rs2.h, rs1.l}
//     2      4  MIN       signed 32-bit minimum
//     2      5  MAX       signed 32-bit maximum
//     3      0  QADD      rd = sat32(rs1 + rs2)
//     3      1  QSUB      rd = sat32(rs1 - rs2)
//     3      2  CLIP      rd = rs1 limited to -2^n .. 2^n-1     n = rs2 field
//     3      3  CLIPU     rd = rs1 limited to 0 .. 2^n-1
//     4      0  PMULQ15   rd = sat16((rs1*rs2 + 2^14) >> 15) in both lanes
//     4      1  CMULQ15   complex product rs1*rs2, each part rounded and saturated like PMULQ15
//     4      2  CMULCQ15  the same with conj(rs2)
//     4      3  MULQ31    rd = sat32((rs1*rs2 + 2^30) >> 31)
//   funct7 = 0 ignores register fields that it does not use, as the first QDSP did.
//
// custom-1 (0x2B)
//   funct3 0, funct7 0  ACS    c0 = satu16(rs1.l + rs2.l), c1 = satu16(rs1.h + rs2.h)
//                              rd = {15'b0, c1 < c0, min(c0, c1)}
//             funct7 1  ACS2   the ACS above gives rd.l; rd.h = the ACS with the halves of rs2
//                              exchanged; the two decision bits enter V0 and V1 at bit 31, V >>= 1
//   funct3 1            RDACC  rd = round/saturate(A[k] >> n); n = {funct7[4], rs2 field},
//                              k = funct7[0], funct7[1] = round, funct7[3:2] = 0 low 32 bits,
//                              1 saturate to 32 bits, 2 saturate to 16 bits
//   funct3 2            DSPRD  rd = state register number (rs2 field)
//   funct3 3            DSPWR  state register number (rs2 field) = rs1
//   State: 0 acc32, 1 flag, 2 A0 low, 3 A0 high, 4 A1 low, 5 A1 high, 6 V0, 7 V1,
//          8..11 P0..P3, 12 LSTART, 13 LLAST, 14 LCOUNT
//
// custom-2 (0x5B): pointers and loop. P = P0..P3; the pointer changes after the access.
//   funct3 0  LPW  rd, (P), imm12    I-type, rs1 field = pointer
//   funct3 1  LPH  rd, (P), imm12    sign-extended halfword
//   funct3 2  LPWR rd, (P), rs2      R-type, step in a register
//   funct3 3  LOOP rs1, label        B-type: the code from the next instruction up to and including
//                                    the instruction at label runs rs1 times (0 counts as 1)
//   funct3 4  SPW  rs2, (P), imm12   S-type, rs1 field = pointer
//   funct3 5  SPH  rs2, (P), imm12
//   funct3 6  SPWR rs2, (P), rs1     R-type, rd field = pointer, step in rs1
//
// custom-3 (0x7B), R-type: 64-bit accumulators, A[k], k = funct7[0]
//   funct3 0  MACD   A += l*l + h*h          3  MACX   A += l*h + h*l
//          1  MSUD   A -= l*l + h*h          4  MACXS  A += h*l - l*h
//          2  MACDS  A += l*l - h*h          5  MACW   A += rs1*rs2 (32 x 32)
//          6  CMAC   A0 += l*l - h*h, A1 += l*h + h*l      complex rs1*rs2
//          7  CMACC  A0 += l*l + h*h, A1 += h*l - l*h      complex rs1*conj(rs2)
//   funct7[1] = start from zero, funct7[2] = also load: rd = word at P, P += 4, P = funct7[4:3]
//
// The flag is set by every instruction that says sat32 or sat16. ACS, ACS2 and CLIP do not set it.
// ============================================================================
package qdsp_pkg;
  localparam logic [6:0] OP_C0 = 7'b0001011, OP_C1 = 7'b0101011, OP_C2 = 7'b1011011, OP_C3 = 7'b1111011;

  // Is a word in one of the four custom opcodes one of the instructions above?
  function automatic logic dsp_legal(input logic [31:0] i);
    logic [2:0] f3; logic [6:0] f7;
    f3 = i[14:12]; f7 = i[31:25];
    unique case (i[6:0])
      OP_C0: unique case (f7)
        7'd0: dsp_legal = 1'b1;
        7'd1: dsp_legal = (f3 != 3'd7);
        7'd2: dsp_legal = (f3[2:1] != 2'b11);
        7'd3, 7'd4: dsp_legal = !f3[2];
        default: dsp_legal = 1'b0;
      endcase
      OP_C1: unique case (f3)
        3'd0: dsp_legal = (f7[6:1] == 6'd0);
        3'd1: dsp_legal = (i[19:15] == 5'd0) && (f7[6:5] == 2'd0) && (f7[3:2] != 2'd3);
        3'd2: dsp_legal = (i[19:15] == 5'd0) && (f7 == 7'd0) && !i[24] && (i[23:20] != 4'd15);
        3'd3: dsp_legal = (i[11:7] == 5'd0)  && (f7 == 7'd0) && !i[24] && (i[23:20] != 4'd15);
        default: dsp_legal = 1'b0;
      endcase
      OP_C2: unique case (f3)
        3'd0, 3'd1, 3'd4, 3'd5: dsp_legal = (i[19:17] == 3'd0);
        3'd2: dsp_legal = (i[19:17] == 3'd0) && (f7 == 7'd0);
        3'd3: dsp_legal = (i[24:20] == 5'd0) && !i[31];
        3'd6: dsp_legal = (i[11:9] == 3'd0) && (f7 == 7'd0);
        default: dsp_legal = 1'b0;
      endcase
      OP_C3: dsp_legal = (f7[6:5] == 2'd0) && (f7[2] || (i[11:7] == 5'd0 && f7[4:3] == 2'd0)) &&
                         !(f3[2:1] == 2'b11 && f7[0]);
      default: dsp_legal = 1'b0;
    endcase
  endfunction

  // Control of the DSP unit, for the instruction in W. One bit for each group of operations.
  typedef struct packed {
    // result at the end of W
    logic       padd, minmax16, pack, minmax32, qadd, clip, acs;
    logic       acs2;                 // with acs: two decisions
    logic       sub_l, sub_h, swap, halve;
    logic       opt;                  // maximum, subtract, unsigned
    // products and accumulators, result at the end of B
    logic       slow;                 // rd is written at the end of B
    logic       pm;                   // lane products instead of complex ones
    logic       sub_r, sub_i;         // real part: l*l - h*h; imaginary part: h*l - l*h
    logic       qmac, qclr, qset;
    logic       r_acc32, r_flag, r_re, r_im, r_pair, r_sel, r_state;
    logic       q31;                  // MULQ31
    logic       a0_we, a1_we;         // 64-bit accumulators
    logic       a_clr, a_neg, a_re, a_im, a_w, a_im1;
    logic       swr;                  // DSPWR to a register of the unit
    logic       round, sat32, sat16;
  } ctl_t;

  function automatic ctl_t dsp_ctl(input logic [31:0] i);
    logic [2:0] f3; logic [2:0] g; logic c0, c1, c3, mul;
    f3 = i[14:12]; g = i[27:25];
    c0 = (i[6:0] == OP_C0); c1 = (i[6:0] == OP_C1); c3 = (i[6:0] == OP_C3);
    mul = c0 && (g == 3'd4);
    dsp_ctl = '0;
    dsp_ctl.padd     = (c0 && g == 3'd0) || (c0 && g == 3'd1 && f3 < 3'd5);
    dsp_ctl.minmax16 = c0 && g == 3'd1 && f3 >= 3'd5;
    dsp_ctl.pack     = c0 && g == 3'd2 && !f3[2];
    dsp_ctl.minmax32 = c0 && g == 3'd2 && f3[2];
    dsp_ctl.qadd     = c0 && g == 3'd3 && !f3[1];
    dsp_ctl.clip     = c0 && g == 3'd3 && f3[1];
    dsp_ctl.acs      = c1 && f3 == 3'd0;
    dsp_ctl.acs2     = c1 && f3 == 3'd0 && g[0];
    dsp_ctl.swap     = f3[2] || (f3[1] && f3[0]);                       // PADDJH16, PSUBJH16
    dsp_ctl.halve    = (f3 != 3'd0);
    if (c0 && g == 3'd0) begin dsp_ctl.swap = 1'b0; dsp_ctl.halve = 1'b0; end          // PADD16
    dsp_ctl.sub_l    = g[0] && (f3 == 3'd0 || f3 == 3'd2 || f3 == 3'd3);
    dsp_ctl.sub_h    = g[0] && (f3 == 3'd0 || f3 == 3'd2 || f3 == 3'd4);
    dsp_ctl.opt      = dsp_ctl.minmax16 ? f3[1] : f3[0];

    dsp_ctl.pm       = mul && f3 == 3'd0;
    dsp_ctl.sub_r    = (c0 && g == 3'd0 && f3 == 3'd6) || (mul && f3 == 3'd1) || (c3 && (f3 == 3'd2 || f3 == 3'd6));
    dsp_ctl.sub_i    = (mul && f3 == 3'd2) || (c3 && (f3 == 3'd4 || f3 == 3'd7));
    if (c0 && g == 3'd0) begin
      dsp_ctl.qmac    = (f3 == 3'd0);
      dsp_ctl.r_acc32 = (f3 == 3'd1);
      dsp_ctl.qclr    = (f3 == 3'd2);
      dsp_ctl.r_flag  = (f3 == 3'd4);
      dsp_ctl.qset    = (f3 == 3'd5);
      dsp_ctl.r_re    = (f3 == 3'd6);
      dsp_ctl.r_im    = (f3 == 3'd7);
      dsp_ctl.padd    = (f3 == 3'd3);
      dsp_ctl.slow    = (f3 != 3'd3) && (f3 != 3'd5);
    end
    if (mul) begin
      dsp_ctl.r_pair = (f3[1:0] != 2'd3);
      dsp_ctl.q31    = (f3[1:0] == 2'd3);
      dsp_ctl.r_sel  = dsp_ctl.q31; dsp_ctl.sat32 = dsp_ctl.q31;
      dsp_ctl.slow   = 1'b1;
    end
    if (c1 && f3 == 3'd1) begin
      dsp_ctl.r_sel = 1'b1; dsp_ctl.slow = 1'b1;
      dsp_ctl.round = i[26]; dsp_ctl.sat32 = i[27]; dsp_ctl.sat16 = i[28];
    end
    dsp_ctl.r_state = (c1 && f3 == 3'd2) || (c0 && g == 3'd0 && (f3 == 3'd1 || f3 == 3'd4));
    if (c1 && f3 == 3'd2) dsp_ctl.slow = 1'b1;
    dsp_ctl.swr     = c1 && f3 == 3'd3 && !i[23];
    if (c3) begin
      dsp_ctl.a0_we = !i[25] || (f3[2:1] == 2'b11);
      dsp_ctl.a1_we =  i[25] || (f3[2:1] == 2'b11);
      dsp_ctl.a_clr = i[26];
      dsp_ctl.a_neg = (f3 == 3'd1);
      dsp_ctl.a_w   = (f3 == 3'd5);
      dsp_ctl.a_re  = (f3 <= 3'd2) || (f3[2:1] == 2'b11);
      dsp_ctl.a_im  = (f3 == 3'd3) || (f3 == 3'd4);
      dsp_ctl.a_im1 = (f3[2:1] == 2'b11);              // A1 takes the imaginary part
    end
  endfunction
endpackage

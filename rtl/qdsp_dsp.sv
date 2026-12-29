// ============================================================================
// qdsp_dsp.sv - DSP unit of QDSP (instructions: qdsp_pkg.sv).
//
//   W : operands a, b (already with the result of the instruction before); packed add, pack,
//       minimum/maximum, clip and ACS finish here; four 16x16 products and the accumulator
//       shift go to registers
//   B : sums, rounding, saturation, accumulators. Everything that changes state does it here,
//       in program order, so a chain of accumulating instructions runs one per cycle.
//
// The 32x32 product comes from the multiplier of the core (p64 is ready in W).
// ============================================================================
module qdsp_dsp
  import qdsp_pkg::*;
(
  input  logic        clk,
  input  logic        rst,
  input  ctl_t        c,           // instruction in W
  input  logic        go,          // it completes W in this cycle
  input  logic [4:0]  rs2f,        // its rs2 field: shift, limit, state number
  input  logic        k,           // its accumulator (bit 25)
  input  logic        sh5,         // bit 5 of the shift
  input  logic [1:0]  packs,       // funct3[1:0]
  input  logic [31:0] a, b,
  input  logic [63:0] p64,
  output logic [31:0] w_res,       // result at the end of W
  output logic [31:0] b_res,       // result at the end of B
  output logic        flag
);
  // ==========================================================================
  // W : results of one cycle
  // ==========================================================================
  wire signed [15:0] al = a[15:0], ah = a[31:16], bl = b[15:0], bh = b[31:16];

  // ---- packed add and subtract ----
  wire signed [15:0] yl = c.swap ? bh : bl, yh = c.swap ? bl : bh;
  wire signed [16:0] sl = {al[15], al} + ({yl[15], yl} ^ {17{c.sub_l}}) + {16'd0, c.sub_l};
  wire signed [16:0] su = {ah[15], ah} + ({yh[15], yh} ^ {17{c.sub_h}}) + {16'd0, c.sub_h};
  wire               ol = !c.halve && (sl[16] != sl[15]), ou = !c.halve && (su[16] != su[15]);
  wire [15:0] rl = c.halve ? sl[16:1] : ol ? {sl[16], {15{!sl[16]}}} : sl[15:0];
  wire [15:0] ru = c.halve ? su[16:1] : ou ? {su[16], {15{!su[16]}}} : su[15:0];

  // ---- minimum, maximum, pack ----
  wire lt_l = (al < bl), lt_h = (ah < bh), lt_w = ($signed(a) < $signed(b));
  wire [31:0] mm16 = {(lt_h ^ c.opt) ? ah : bh, (lt_l ^ c.opt) ? al : bl};
  wire [31:0] mm32 = (lt_w ^ c.opt) ? a : b;
  wire [31:0] pk   = {(packs[0] ? bh : bl), ((packs[0] ^ packs[1]) ? ah : al)};

  // ---- saturating 32-bit add and subtract ----
  wire [32:0] qs   = {a[31], a} + ({b[31], b} ^ {33{c.opt}}) + {32'd0, c.opt};
  wire        qov  = (qs[32] != qs[31]);
  wire [31:0] qr   = qov ? {qs[32], {31{!qs[32]}}} : qs[31:0];

  // ---- clip to 2^n ----
  wire [31:0] cm   = 32'hFFFF_FFFF << rs2f;
  wire        c_hi = !a[31] && ((a & cm) != 32'd0);
  wire        c_lo = a[31] && (c.opt || ((~a & cm) != 32'd0));
  wire [31:0] cr   = c_hi ? ~cm : c_lo ? (c.opt ? 32'd0 : cm) : a;

  // ---- add, compare, select ----
  // The sums are compared before they are limited; a sum above 65535 counts as 65535.
  function automatic logic [16:0] acs(input logic [15:0] m0, m1, d0, d1);
    logic [16:0] s0, s1; logic [15:0] c0, c1; logic lt, v;
    s0 = {1'b0, m0} + {1'b0, d0}; s1 = {1'b0, m1} + {1'b0, d1};
    c0 = s0[15:0] | {16{s0[16]}}; c1 = s1[15:0];                         // c1 is only taken without overflow
    lt = (s1[15:0] < s0[15:0]);
    v = !s1[16] && (s0[16] ? (s1[15:0] != 16'hFFFF) : lt);               // tie: the first one
    acs = {v, v ? c1 : c0};
  endfunction
  wire [16:0] v0 = acs(al, ah, bl, bh), v1 = acs(al, ah, bh, bl);
  wire [31:0] ar = c.acs2 ? {v1[15:0], v0[15:0]} : {15'd0, v0};

  assign w_res = ({32{c.padd}} & {ru, rl}) | ({32{c.minmax16}} & mm16) | ({32{c.pack}} & pk) |
                 ({32{c.minmax32}} & mm32) | ({32{c.qadd}} & qr) | ({32{c.clip}} & cr) | ({32{c.acs}} & ar) |
                 ({32{c.qset}} & a);

  // ==========================================================================
  // W -> B
  // ==========================================================================
  logic [63:0] acc0, acc1;
  logic [31:0] acc32, vr0, vr1;
  ctl_t        d;
  logic        d_go, d_ov, d_s0, d_s1, d_rb;
  logic [2:0]  d_ix;
  logic [31:0] d_a;
  logic [63:0] d_p, d_sh;
  (* use_dsp = "yes" *) logic signed [31:0] m_ll, m_hh, m_hl, m_lh;
  wire signed [15:0] hl_b = c.pm ? bh : bl;
  wire  [63:0] a_rd  = k ? acc1 : acc0;
  wire  [64:0] a_sh  = $unsigned($signed({a_rd, 1'b0}) >>> {sh5, rs2f});   // bit 0 = last bit shifted out
  always_ff @(posedge clk) begin
    d_go <= go && !rst;
    d    <= c;
    d_ix <= (c.r_acc32 || c.r_flag) ? {2'b00, c.r_flag} : rs2f[2:0];
    d_a  <= a;
    d_p  <= p64;
    // MULQ31 uses the same rounding and saturation: its product is shifted by 31
    d_sh <= c.q31 ? {{31{p64[63]}}, p64[63:31]} : a_sh[64:1];
    d_rb <= c.q31 ? p64[30] : (a_sh[0] && c.round);
    d_ov <= (c.padd && (ol || ou)) || (c.qadd && qov);
    d_s0 <= v0[16]; d_s1 <= v1[16];
    // half a unit of the last place for the rounding to Q15 is added inside the DSP blocks
    m_ll <= al * bl   + $signed({17'd0, c.r_pair, 14'd0});
    m_hl <= ah * hl_b + $signed({17'd0, c.r_pair, 14'd0});
    if (c.pm) begin m_hh <= '0; m_lh <= '0; end
    else      begin m_hh <= ah * bh; m_lh <= al * bh; end
  end

  // ==========================================================================
  // B
  // ==========================================================================
  // real and imaginary part (or the two lanes)
  (* use_dsp = "no" *) wire signed [33:0] re;
  (* use_dsp = "no" *) wire signed [33:0] im;
  assign re = 34'(m_ll) + (34'(m_hh) ^ {34{d.sub_r}}) + {33'd0, d.sub_r};
  assign im = 34'(m_hl) + (34'(m_lh) ^ {34{d.sub_i}}) + {33'd0, d.sub_i};

  // ---- Q15: bits 30..15 of the rounded sum, limited to 16 bits ----
  function automatic logic [16:0] q15(input logic signed [33:0] t);      // {saturated, value}
    logic o;
    o = (t[33:30] != 4'h0) && (t[33:30] != 4'hF);
    q15 = {o, o ? {t[33], {15{!t[33]}}} : t[30:15]};
  endfunction
  wire [16:0] q_re = q15(re), q_im = q15(im);

  // ---- 32-bit accumulator: acc32 + product, saturated ----
  // The product is hi:lo. The sum fits if its upper half equals its sign; the comparisons of
  // hi do not wait for the carry of the lower half. The upper half is hi, minus 1 for a negative
  // acc32, plus the carry.
  wire [31:0] p_hi = d_p[63:32];
  wire [32:0] m_lo = {1'b0, acc32} + {1'b0, d_p[31:0]};
  wire        h_0  = (p_hi == 32'd0), h_m1 = (p_hi == 32'hFFFF_FFFF);
  wire        m_eq = (acc32[31] == m_lo[32]);
  // a carry without a negative acc32 leaves bit 31 at 0, a negative acc32 without a carry at 1
  wire        up_0 = m_eq ? h_0  : (!acc32[31] && h_m1);        // upper half of the sum is 0
  wire        up_1 = m_eq ? h_m1 : (acc32[31] && h_0);          // ... is -1
  wire        m_ok = m_lo[31] ? up_1 : up_0;
  wire [31:0] m_r  = m_ok ? m_lo[31:0] : {d_p[63], {31{!d_p[63]}}};

  // ---- accumulator after the shift: round and saturate ----
  wire [33:0] s_lo  = {1'b0, d_sh[32:0]} + {33'd0, d_rb};       // bit 33: carry into the upper part
  wire        s_z   = (d_sh[63:33] == 31'd0), s_n = (d_sh[63:33] == 31'h7FFF_FFFF);
  wire        s_up  = s_lo[33] ? s_n : s_lo[32] ? s_n : s_z;    // the upper part is the sign of bit 32
  wire        s_f32 = s_up && (s_lo[32] == s_lo[31]);
  wire        s_f16 = s_f32 && (s_lo[31:15] == 17'd0 || s_lo[31:15] == 17'h1FFFF);
  wire        s_o   = (d.sat32 && !s_f32) || (d.sat16 && !s_f16);
  wire [31:0] s_r   = !s_o ? s_lo[31:0] : d.sat16 ? {{17{d_sh[63]}}, {15{!d_sh[63]}}} : {d_sh[63], {31{!d_sh[63]}}};

  // ---- state registers ----
  logic [31:0] st;
  always_comb unique case (d_ix)
    3'd0: st = acc32;       3'd1: st = {31'd0, flag};
    3'd2: st = acc0[31:0];  3'd3: st = acc0[63:32];
    3'd4: st = acc1[31:0];  3'd5: st = acc1[63:32];
    3'd6: st = vr0;         3'd7: st = vr1;
  endcase

  assign b_res = ({32{d.qmac}} & m_r) | ({32{d.r_re}} & re[31:0]) | ({32{d.r_im}} & im[31:0]) |
                 ({32{d.r_pair}} & {q_im[15:0], q_re[15:0]}) | ({32{d.r_sel}} & s_r) | ({32{d.r_state}} & st);

  // ---- 64-bit accumulators ----
  wire [63:0] e_re = {{30{re[33]}}, re}, e_im = {{30{im[33]}}, im};
  wire [63:0] add0 = ({64{d.a_re}} & e_re) | ({64{d.a_im}} & e_im) | ({64{d.a_w}} & d_p);
  wire [63:0] add1 = d.a_im1 ? e_im : add0;
  wire        sat_now = d_ov || (d.qmac && !m_ok) || (d.r_pair && (q_re[16] || q_im[16])) || (d.r_sel && s_o);
  always_ff @(posedge clk) begin
    if (rst) begin
      acc0 <= '0; acc1 <= '0; acc32 <= '0; flag <= 1'b0; vr0 <= '0; vr1 <= '0;
    end else if (d_go) begin
      if (d.a0_we) acc0 <= (acc0 & {64{!d.a_clr}}) + (add0 ^ {64{d.a_neg}}) + {63'd0, d.a_neg};
      if (d.a1_we) acc1 <= (acc1 & {64{!d.a_clr}}) + (add1 ^ {64{d.a_neg}}) + {63'd0, d.a_neg};
      if (d.qmac) acc32 <= m_r;
      if (d.qclr) acc32 <= '0;
      if (d.qset) acc32 <= d_a;
      if (d.qclr || d.qset) flag <= 1'b0;
      else if (sat_now)     flag <= 1'b1;
      if (d.acs2) begin vr0 <= {d_s0, vr0[31:1]}; vr1 <= {d_s1, vr1[31:1]}; end
      if (d.swr) unique case (d_ix)
        3'd0: acc32       <= d_a;  3'd1: flag        <= d_a[0];
        3'd2: acc0[31:0]  <= d_a;  3'd3: acc0[63:32] <= d_a;
        3'd4: acc1[31:0]  <= d_a;  3'd5: acc1[63:32] <= d_a;
        3'd6: vr0         <= d_a;  3'd7: vr1         <= d_a;
      endcase
    end
  end
endmodule

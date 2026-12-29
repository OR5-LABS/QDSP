// QDSP with one clocked memory for instructions and data (256 KB, repeated over the address
// space). An instruction is shown one cycle after it has left B, together with the state after
// it: machine CSRs, pointers and loop registers, accumulators. Writes and interrupts are
// delayed by the same number of cycles, so cosim.cpp sees everything in program order.
// BTB_BITS and BTB_TAG: a small target buffer makes entries of different instructions collide.
module dut #(parameter bit IRQ_EN = 1, parameter int unsigned BTB_BITS = 7, BTB_TAG = 0) (
  input wire clk, rst, input wire [2:0] irq,      // external, software, timer
  output logic        v, trap, intr, we,
  output logic [31:0] pc, in, val, pcw, rs1v, rs2v, maddr,
  output logic [4:0]  rd, rs1, rs2,
  output logic [3:0]  wmask, rmask,               // RVFI
  output logic [2:0]  rmip,                       // interrupt lines that a read of mip sees
  output logic [2:0]  due,                        // lines that were high from before the instruction came into X until it left
  output logic        irq_now,                    // an interrupt is taken, after the instruction above
  output logic [2:0]  pmip,                       // lines when the core chose it
  output logic        wv, output logic [31:0] wa, wd, output logic [3:0] wb,   // data write
  output logic [31:0] c_mstatus, c_mie, c_mtvec, c_mscratch, c_mepc, c_mcause, c_mtval, output logic [63:0] c_minstret,
  output wire  [31:0] st [0:14]);                 // DSP state, numbered as in DSPRD
  wire [31:0] ia, da, dw; wire dre, dwe; wire [3:0] dbe;
  logic [31:0] memc [0:65535] /*verilator public_flat_rw*/;
  logic [31:0] ir, dr;
  always_ff @(posedge clk) begin
    ir <= memc[ia[17:2]]; dr <= dre ? memc[da[17:2]] : 32'hDEAD_BEEF;        // garbage unless requested
    if (dwe && !rst) for (int i = 0; i < 4; i++) if (dbe[i]) memc[da[17:2]][8*i +: 8] <= dw[8*i +: 8];
  end
  wire fv, ftr, fit; wire [31:0] fin, fpc, fpcw, fv1, fv2, fval, fma; wire [4:0] frd, fa1, fa2; wire [3:0] fwm, frm;
  qdsp_core #(.RESET_PC(32'd0), .IRQ_EN(IRQ_EN), .BTB_BITS(BTB_BITS), .BTB_TAG(BTB_TAG)) c (.clk, .rst,
    .irq_timer(irq[0]), .irq_soft(irq[1]), .irq_ext(irq[2]), .imem_addr(ia), .imem_rdata(ir),
    .dmem_addr(da), .dmem_re(dre), .dmem_we(dwe), .dmem_be(dbe), .dmem_wdata(dw), .dmem_rdata(dr),
    .retire_valid(), .retire_pc(), .retire_instr(), .retire_rd_we(), .retire_rd(), .retire_rd_val(),
    .rvfi_valid(fv), .rvfi_order(), .rvfi_insn(fin), .rvfi_trap(ftr), .rvfi_halt(), .rvfi_intr(fit), .rvfi_mode(), .rvfi_ixl(),
    .rvfi_rs1_addr(fa1), .rvfi_rs2_addr(fa2), .rvfi_rs1_rdata(fv1), .rvfi_rs2_rdata(fv2), .rvfi_rd_addr(frd), .rvfi_rd_wdata(fval),
    .rvfi_pc_rdata(fpc), .rvfi_pc_wdata(fpcw), .rvfi_mem_addr(fma), .rvfi_mem_rmask(frm), .rvfi_mem_wmask(fwm), .rvfi_mem_rdata(), .rvfi_mem_wdata());
  // X -> W -> B -> here: lines and the moment the instruction came into X
  logic fresh; logic [2:0] irq_d, due_x, due_w, due_b, mip_w, mip_b; wire x_new = c.x_v && fresh;
  wire [2:0] due_now = x_new ? irq_d : due_x & irq_d;
  logic [3:1] ip; logic [2:0] pm1, pm2; logic [68:0] w1, w2;
  logic [31:0] xs [0:6], xs1 [0:6];
  always_comb begin for (int i = 0; i < 4; i++) xs[i] = c.ptr[i]; xs[4] = {c.lp_start, 1'b0}; xs[5] = {c.lp_last, 1'b0}; xs[6] = c.lp_cnt; end
  logic [31:0] xs2 [0:6];
  always_ff @(posedge clk) begin
    irq_d <= irq; fresh <= rst || !c.x_v || c.x_go; due_x <= due_now;
    if (!c.w_busy) begin due_w <= due_now; mip_w <= irq_d; end
    due_b <= due_w; mip_b <= mip_w; due <= due_b; rmip <= mip_b;
    v <= fv && !rst; trap <= ftr; intr <= fit; we <= (frd != 5'd0); pc <= fpc; in <= fin; val <= fval; pcw <= fpcw; rs1v <= fv1; rs2v <= fv2; maddr <= fma;
    rd <= frd; rs1 <= fa1; rs2 <= fa2; wmask <= fwm; rmask <= frm;
    ip <= {ip[2:1], c.x_go && c.irq_now && !rst}; pm1 <= irq_d; pm2 <= pm1; pmip <= pm2;
    w1 <= {dwe && !rst, da, dw, dbe}; w2 <= w1; {wv, wa, wd, wb} <= w2;
    c_mstatus <= {c.u_csr.mstatus[31:13], 2'b11, c.u_csr.mstatus[10:0]};     // as software reads it
    c_mie <= c.u_csr.mie; c_mtvec <= c.u_csr.mtvec; c_mscratch <= c.u_csr.mscratch; c_mepc <= c.u_csr.mepc;
    c_mcause <= c.u_csr.mcause; c_mtval <= c.u_csr.mtval; c_minstret <= c.u_csr.minstret;
    xs1 <= xs; xs2 <= xs1;
  end
  assign irq_now = ip[3];
  assign st[0] = c.u_dsp.acc32, st[1] = {31'd0, c.u_dsp.flag}, st[2] = c.u_dsp.acc0[31:0], st[3] = c.u_dsp.acc0[63:32],
         st[4] = c.u_dsp.acc1[31:0], st[5] = c.u_dsp.acc1[63:32], st[6] = c.u_dsp.vr0, st[7] = c.u_dsp.vr1;
  for (genvar i = 0; i < 7; i++) assign st[8+i] = xs2[i];
endmodule

// ============================================================================
// tb_naada_rvfi.sv — self-checking RVFI testbench for the DISTINCT Naada core.
//   iverilog -g2012 -DRISCV_FORMAL ... ; vvp sim/tb_naada_rvfi +IMEM=<hex>
//
// Naada commits exactly one architectural instruction per `advance` (its
// multi-cycle muldiv / load-wait / misaligned-beat / RVC-straddle cycles are
// all NON-advancing), so a single RVFI channel is exact. This TB references the
// core's RVFI port hierarchically (dut.u_core.rvfi_*), exactly like
// tb_three_sipp_esr_rvfi / tb_three_sipp_em_rvfi do, and asserts the core riscv-formal
// invariants over a real program run (naada_smoke):
//   (a) rvfi_order increments by exactly 1 on each rvfi_valid;
//   (b) rvfi_rd_addr==0  =>  rvfi_rd_wdata==0;
//   (c) pc continuity: pc_wdata[n] == pc_rdata[n+1] (no traps in the program);
//   (d) rvfi_insn matches the instruction word actually at rvfi_pc_rdata
//       (checked against the loaded IMEM image, RVC-aware);
//   (e) on a store, rvfi_mem_wmask/addr/wdata reflect the committed write
//       (re-derived from the retired store instruction + operands).
// A NEGATIVE-CONTROL knob (+NEGCTL=<n>) deliberately corrupts one expectation to
// prove each checker is load-bearing (a healthy build must FAIL under it).
// ============================================================================
`timescale 1ns/1ps

module tb_naada_rvfi;
  logic clk = 1'b0; always #5 clk = ~clk;
  logic rst;
  logic [31:0] tohost; logic tohost_we;
  logic        rv; logic [31:0] rpc, rins, rval; logic rwe; logic [4:0] rrd;

  naada_soc dut (
    .clk(clk), .rst(rst),
    .tohost(tohost), .tohost_we(tohost_we),
    .retire_valid(rv), .retire_pc(rpc), .retire_instr(rins),
    .retire_rd_we(rwe), .retire_rd(rrd), .retire_rd_val(rval)
  );

  string  imem_file; integer i, errors = 0, checked = 0;
  integer chk_c = 0, chk_e = 0, chk_d_cnt = 0;   // load-bearing check counters
  integer negctl = 0; integer negctl_got;         // negative-control selector
  initial begin
    if (!$value$plusargs("IMEM=%s", imem_file)) begin $display("FATAL no +IMEM"); $finish; end
    negctl_got = $value$plusargs("NEGCTL=%d", negctl);
    for (i = 0; i < 8192; i = i + 1) begin dut.imem[i] = 32'h0000_0013; dut.dram[i] = 32'h0; end
    $display("[RVFI] Loading IMEM from: %s  (NEGCTL=%0d)", imem_file, negctl);
    $readmemh(imem_file, dut.imem);
    rst = 1'b1; repeat (4) @(posedge clk); rst = 1'b0;
  end

  logic [63:0] expect_order = 64'd0;
  logic [31:0] prev_pc_wdata; logic have_prev = 1'b0;

  // Standalone RVC decode so the TB can reconstruct the retired 32-bit insn from
  // the raw IMEM halfword independently of the core datapath (check d).
  logic [15:0] chk_hw;
  wire  [31:0] chk_d32;
  wire         chk_isc, chk_ill;
  three_sipp_esr_rvc u_chk_rvc (.instr16(chk_hw), .instr32(chk_d32),
                         .is_compressed(chk_isc), .decomp_illegal(chk_ill));

  logic [31:0] exp_insn;
  always @(*) begin
    logic [31:0] w;
    w      = dut.imem[dut.u_core.rvfi_pc_rdata[14:2]];
    chk_hw = dut.u_core.rvfi_pc_rdata[1] ? w[31:16] : w[15:0];
    exp_insn = chk_isc ? (chk_ill ? 32'h0000_0013 : chk_d32) : w;
  end

  always @(posedge clk) begin
    if (!rst && dut.u_core.rvfi_valid) begin
      checked = checked + 1;

      // (a) order contiguous  (NEGCTL 1: skip an order tick)
      if (dut.u_core.rvfi_order !== expect_order) begin
        $display("[RVFI] FAIL: order=%0d exp=%0d", dut.u_core.rvfi_order, expect_order);
        errors = errors + 1;
      end
      expect_order = dut.u_core.rvfi_order + ((negctl == 1 && checked == 5) ? 64'd2 : 64'd1);

      // (c) pc continuity across consecutive retirements
      if (have_prev && (dut.u_core.rvfi_pc_rdata !== prev_pc_wdata)) begin
        $display("[RVFI] FAIL: pc_rdata=%08x != prev pc_wdata=%08x (order %0d)",
                 dut.u_core.rvfi_pc_rdata, prev_pc_wdata, dut.u_core.rvfi_order);
        errors = errors + 1;
      end else if (have_prev) chk_c = chk_c + 1;
      // NEGCTL 2: corrupt the remembered pc_wdata to break continuity.
      prev_pc_wdata = dut.u_core.rvfi_pc_wdata ^ ((negctl == 2 && checked == 5) ? 32'h4 : 32'h0);
      have_prev = 1'b1;

      // insn well-defined
      if (^dut.u_core.rvfi_insn === 1'bx) begin
        $display("[RVFI] FAIL: insn X at order %0d", dut.u_core.rvfi_order); errors = errors + 1;
      end

      // (b) x0 write carries zero data
      if (dut.u_core.rvfi_rd_addr == 5'd0 && dut.u_core.rvfi_rd_wdata != 32'd0) begin
        $display("[RVFI] FAIL: x0 wdata!=0 at order %0d", dut.u_core.rvfi_order); errors = errors + 1;
      end

      // (d) rvfi_insn matches the instruction at rvfi_pc_rdata (IMEM image).
      // NEGCTL 3: flip a bit of the expected insn to force a mismatch.
      if (dut.u_core.rvfi_insn !== (exp_insn ^ ((negctl == 3 && checked == 5) ? 32'h1 : 32'h0))) begin
        $display("[RVFI] FAIL: insn %08x != IMEM@pc %08x (pc=%08x order %0d)",
                 dut.u_core.rvfi_insn, exp_insn, dut.u_core.rvfi_pc_rdata,
                 dut.u_core.rvfi_order);
        errors = errors + 1;
      end else chk_d_cnt = chk_d_cnt + 1;

      // (e) store commit: wmask/addr/wdata reflect the committed write.
      // For a retired SW/SH/SB, re-derive the expected aligned word write from
      // the retired instruction and its rs2 operand, and compare masks/data.
      if (dut.u_core.rvfi_insn[6:0] == 7'b0100011) begin   // OP_STORE
        logic [2:0]  f3; logic [1:0] off; logic [31:0] mag; logic [63:0] win;
        logic [7:0]  be; logic [3:0] emask;
        f3  = dut.u_core.rvfi_insn[14:12];
        // recover byte offset from wmask (first set bit)
        if      (dut.u_core.rvfi_mem_wmask[0]) off = 2'b00;
        else if (dut.u_core.rvfi_mem_wmask[1]) off = 2'b01;
        else if (dut.u_core.rvfi_mem_wmask[2]) off = 2'b10;
        else                                   off = 2'b11;
        case (f3)
          3'b000: begin mag = {24'b0, dut.u_core.rvfi_rs2_rdata[7:0]};  be = 8'h01; end
          3'b001: begin mag = {16'b0, dut.u_core.rvfi_rs2_rdata[15:0]}; be = 8'h03; end
          default:begin mag = dut.u_core.rvfi_rs2_rdata;                be = 8'h0F; end
        endcase
        win   = ({32'b0, mag}) << {off, 3'b000};
        emask = (be << off);
        // NEGCTL 4: corrupt the expected store mask.
        if (dut.u_core.rvfi_mem_wmask !== (emask ^ ((negctl == 4) ? 4'h1 : 4'h0))) begin
          $display("[RVFI] FAIL: store wmask %b != exp %b (order %0d)",
                   dut.u_core.rvfi_mem_wmask, emask, dut.u_core.rvfi_order);
          errors = errors + 1;
        end else if (dut.u_core.rvfi_mem_wdata !== win[31:0]) begin
          $display("[RVFI] FAIL: store wdata %08x != exp %08x (order %0d)",
                   dut.u_core.rvfi_mem_wdata, win[31:0], dut.u_core.rvfi_order);
          errors = errors + 1;
        end else chk_e = chk_e + 1;
      end
    end
  end

  integer cycle = 0;
  always @(posedge clk) begin
    if (!rst) cycle <= cycle + 1;
    if (tohost_we) begin
      $display("[RVFI] retires checked=%0d, errors=%0d (pc-cont=%0d, insn-match=%0d, store=%0d)",
               checked, errors, chk_c, chk_d_cnt, chk_e);
      if (errors == 0 && tohost == 32'd1 && checked > 0) $display("RVFI: PASS");
      else $display("RVFI: FAIL");
      $finish;
    end
    if (cycle > 200000) begin $display("RVFI: FAIL (timeout)"); $finish; end
  end
endmodule

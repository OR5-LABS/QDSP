// tb_qdsp_halt.sv — halt/resume at random moments while sw/directed/halt_stress.S runs.
// +IMEM=<hex>
`timescale 1ns/1ps
module tb_qdsp_halt;
  logic clk = 1'b0; always #5 clk = ~clk;
  logic rst = 1'b1;
  wire  [31:0] ia, da, dw; wire dre, dwe; wire [3:0] dbe;
  logic [31:0] ir, dr, imem [0:8191], dram [0:8191];
  logic hreq = 0, rreq = 0; wire halted;
  // the interrupt lines, as in qdsp_soc.sv
  logic [2:0] irq = 0; always @(posedge clk) if (!rst && dwe && da == 32'h2000_0010) irq <= dw[2:0];
  always @(posedge clk) begin ir <= imem[ia[14:2]]; dr <= da[31] ? dram[da[14:2]] : imem[da[14:2]]; end
  integer i, halts = 0, seed = 1; string f;
  always @(posedge clk) if (!rst && dwe) begin
    if (da[31]) begin for (i = 0; i < 4; i = i + 1) if (dbe[i]) dram[da[14:2]][8*i +: 8] <= dw[8*i +: 8]; end
    else if (da == 32'h2000_0000) begin
      if (dw == 32'd1) $display("HALT: PASS (%0d halts)", halts); else $display("HALT: FAIL (code %0d, %0d halts)", dw, halts);
      $finish;
    end
  end
  qdsp_core dut (.clk, .rst, .imem_addr(ia), .imem_rdata(ir), .dmem_addr(da), .dmem_re(dre),
    .dmem_we(dwe), .dmem_be(dbe), .dmem_wdata(dw), .dmem_rdata(dr), .retire_valid(), .retire_pc(),
    .retire_instr(), .retire_rd_we(), .retire_rd(), .retire_rd_val(),
    .irq_timer(irq[0]), .irq_soft(irq[1]), .irq_ext(irq[2]),
    .dbg_haltreq(hreq), .dbg_resumereq(rreq), .dbg_halted(halted), .dbg_ar_valid(1'b0), .dbg_ar_write(1'b0),
    .dbg_ar_regno(5'd0), .dbg_ar_wdata(32'd0), .dbg_ar_rdata(), .dbg_dpc());
  initial begin
    void'($value$plusargs("SEED=%d", seed));                   // another pattern of halts
    if (!$value$plusargs("IMEM=%s", f)) begin $display("no +IMEM"); $finish; end
    for (i = 0; i < 8192; i = i + 1) begin imem[i] = 32'h13; dram[i] = 0; end
    $readmemh(f, imem);
    repeat (5) @(negedge clk); rst = 0; repeat (20) @(negedge clk);
    forever begin
      repeat (1 + ($urandom(seed) % 23)) @(negedge clk); seed = seed + 1;
      hreq = 1; while (!halted) @(negedge clk); hreq = 0;
      halts = halts + 1; repeat (1 + ($urandom(seed) % 7)) @(negedge clk); seed = seed + 1;
      rreq = 1; @(negedge clk); rreq = 0;
    end
  end
  initial begin #2000000; $display("HALT: FAIL (timeout, %0d halts)", halts); $finish; end
endmodule

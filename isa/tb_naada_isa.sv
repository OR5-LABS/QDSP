// ============================================================================
// tb_naada_isa.sv — testbench for one official riscv-test image on Naada.
//   vvp sim/tb_naada_isa +HEX=<image.hex> [+TRACE=1]
// The environment (isa/env/riscv_test.h) makes the test store its verdict to
// tohost: 1 = PASS, (TESTNUM<<1)|1 = FAIL at that test case number. No write
// within the cycle budget is a TIMEOUT (a hang, or a test that never reached
// its verdict). One verdict line is always printed:
//   "RESULT: PASS (N cycles)" | "RESULT: FAIL (testnum N)" | "RESULT: TIMEOUT"
// ============================================================================
`timescale 1ns/1ps

module tb_naada_isa;
  logic clk = 1'b0; always #5 clk = ~clk;
  logic rst;
  logic [31:0] tohost; logic tohost_we;
  logic rv; logic [31:0] rpc, rins;

  naada_isa_soc dut (
    .clk(clk), .rst(rst), .tohost(tohost), .tohost_we(tohost_we),
    .retire_valid(rv), .retire_pc(rpc), .retire_instr(rins)
  );

  string hexf; integer i, cyc = 0, do_trace = 0;
  initial begin
    if (!$value$plusargs("HEX=%s", hexf)) begin
      $display("RESULT: FAIL (no +HEX given)"); $finish;
    end
    for (i = 0; i < 16384; i = i + 1) dut.ram[i] = 32'h0;
    $readmemh(hexf, dut.ram);
    if ($value$plusargs("TRACE=%d", do_trace)) ;
    rst = 1'b1; repeat (4) @(posedge clk); rst = 1'b0;
  end

  always @(posedge clk) begin
    if (!rst) cyc <= cyc + 1;
    if (do_trace && rv) $display("[T] cyc=%0d pc=%08x instr=%08x", cyc, rpc, rins);
    if (tohost_we) begin
      if (tohost == 32'd1) $display("RESULT: PASS (%0d cycles)", cyc);
      else                 $display("RESULT: FAIL (testnum %0d)", tohost >> 1);
      $finish;
    end
    if (cyc > 100000) begin $display("RESULT: TIMEOUT"); $finish; end
  end
endmodule

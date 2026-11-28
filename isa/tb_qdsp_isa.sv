// tb_qdsp_isa.sv — run one official riscv-tests image on qdsp_isa_soc.
//   sim/tb_qdsp_isa +HEX=build/isa/add.hex [+TIMEOUT=<cycles>]
// Exactly one RESULT line: PASS (tohost==1), FAIL (testnum n) or TIMEOUT.
`timescale 1ns/1ps
module tb_qdsp_isa;
  localparam int MEM_WORDS = 16384;

  logic clk = 1'b0; always #5 clk = ~clk;
  logic rst = 1'b1;
  logic [31:0] tohost; logic tohost_we;
  logic rv; logic [31:0] rpc, rins;

  qdsp_isa_soc #(.MEM_WORDS(MEM_WORDS)) dut (
    .clk(clk), .rst(rst), .tohost(tohost), .tohost_we(tohost_we),
    .retire_valid(rv), .retire_pc(rpc), .retire_instr(rins)
  );

  string  hexf;
  integer i;
  integer timeout = 2000000;
  integer cycle = 0;

  initial begin
    if (!$value$plusargs("HEX=%s", hexf)) begin
      $display("RESULT: FAIL (no +HEX given)"); $finish;
    end
    void'($value$plusargs("TIMEOUT=%d", timeout));
    for (i = 0; i < MEM_WORDS; i = i + 1) dut.ram[i] = 32'h0;
    $readmemh(hexf, dut.ram);
    repeat (4) @(posedge clk);
    rst = 1'b0;
  end

  always @(posedge clk) begin
    if (!rst) cycle <= cycle + 1;
    if (tohost_we) begin
      if (tohost == 32'd1) $display("RESULT: PASS");
      else $display("RESULT: FAIL (testnum %0d, tohost 0x%08x)", tohost >> 1, tohost);
      $finish;
    end
    if (cycle > timeout) begin
      $display("RESULT: TIMEOUT (%0d cycles, pc=%08x)", cycle, rpc);
      $finish;
    end
  end
endmodule

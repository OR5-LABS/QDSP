// tb_naada.sv — smoke testbench for the Naada DSP MAC SoC.
//   sim/tb_naada +IMEM=programs/build/naada_smoke.hex
// tohost == 1 -> PASS, else FAIL.
`timescale 1ns/1ps
module tb_naada;
  logic clk = 1'b0; always #5 clk = ~clk;
  logic rst;
  logic [31:0] tohost; logic tohost_we;
  logic rv; logic [31:0] rpc, rins, rval; logic rwe; logic [4:0] rrd;

  naada_soc dut(
    .clk(clk), .rst(rst), .tohost(tohost), .tohost_we(tohost_we),
    .retire_valid(rv), .retire_pc(rpc), .retire_instr(rins),
    .retire_rd_we(rwe), .retire_rd(rrd), .retire_rd_val(rval)
  );

  string imem_file; integer i;
  integer cycle = 0, maxcyc = 50000000;
  integer n_ret = 0;
  initial begin
    if (!$value$plusargs("IMEM=%s", imem_file)) begin $display("FATAL: no +IMEM"); $finish; end
    if ($value$plusargs("MAXCYC=%d", maxcyc)) ;
    for (i = 0; i < 8192; i = i + 1) begin dut.imem[i] = 32'h0000_0013; dut.dram[i] = 32'h0; end
    $display("[TB] Loading IMEM from: %s", imem_file);
    $readmemh(imem_file, dut.imem);
    rst = 1'b1; repeat (4) @(posedge clk); rst = 1'b0;
    $display("[TB] Reset released (maxcyc=%0d)", maxcyc);
  end

  always @(posedge clk) if (!rst) begin
    dut.dram[8191] <= cycle;
    if (dut.dmem_we && dut.dmem_addr == 32'h1000_0000) begin
      $write("%c", dut.dmem_wdata[7:0]);
      $fflush();
    end
  end

  always @(posedge clk) begin
    if (!rst) cycle <= cycle + 1;
    if (!rst && rv) n_ret <= n_ret + 1;
    if (tohost_we) begin
      $display("[TB] tohost = 0x%08x at cycle %0d", tohost, cycle);
      $display("[TB] retired = %0d", n_ret);
      if (tohost == 32'd1) $display("[TB] PASS");
      else $display("[TB] FAIL (code %0d)", tohost);
      $finish;
    end
    if (cycle > maxcyc) begin
      $display("[TB] TIMEOUT at cycle %0d (maxcyc=%0d) pc=0x%08x instr=0x%08x", cycle, maxcyc, rpc, rins);
      $finish;
    end
  end
endmodule

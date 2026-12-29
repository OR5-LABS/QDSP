// QDSP with the memory interface of verif/oldcore/cmp.cpp
module new_top (input wire clk, rst, input wire [2:0] irq, output wire [31:0] imem_addr, dmem_addr, dmem_wdata, input wire [31:0] imem_rdata, dmem_rdata,
  output wire dmem_re, dmem_we, output wire [3:0] dmem_be, output wire retire_valid, retire_rd_we, output wire [31:0] retire_pc, retire_instr, retire_rd_val, output wire [4:0] retire_rd);
  qdsp_core c (.clk, .rst, .irq_timer(irq[0]), .irq_soft(irq[1]), .irq_ext(irq[2]), .*);
endmodule

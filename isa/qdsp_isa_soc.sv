// ============================================================================
// qdsp_isa_soc.sv — QDSP SoC for the official riscv-tests (run_isa.sh).
//
// qdsp_core with ONE unified RAM at 0x8000_0000 serving both the instruction
// and data ports (the riscv-tests keep code and data in a single writable
// image), plus the tohost register at 0x2000_0000.  The core's RESET_PC is
// 0x8000_0000.  Written for this repo; same memory-access behaviour as
// qdsp_soc.sv (word-addressed RAM, byte enables merged on write).
// ============================================================================
`include "three_sipp_esr_pkg.sv"

module qdsp_isa_soc
  import three_sipp_esr_pkg::*;
#(
  parameter int unsigned MEM_WORDS   = 16384,
  parameter logic [XLEN-1:0] TOHOST_ADDR = 32'h2000_0000,
  parameter logic [XLEN-1:0] RAM_BASE    = 32'h8000_0000
)(
  input  logic            clk,
  input  logic            rst,
  output logic [XLEN-1:0] tohost,
  output logic            tohost_we,
  output logic            retire_valid,
  output logic [XLEN-1:0] retire_pc,
  output logic [XLEN-1:0] retire_instr
);
  localparam int AW = $clog2(MEM_WORDS);

  logic [XLEN-1:0] ram [0:MEM_WORDS-1];

  logic [XLEN-1:0] imem_addr, imem_rdata;
  logic [XLEN-1:0] dmem_addr, dmem_wdata, dmem_rdata;
  logic            dmem_re, dmem_we;
  logic [3:0]      dmem_be;
  logic            retire_rd_we;
  logic [4:0]      retire_rd;
  logic [XLEN-1:0] retire_rd_val;

  qdsp_core #(.RESET_PC(RAM_BASE)) u_core (
    .clk(clk), .rst(rst),
    .imem_addr(imem_addr), .imem_rdata(imem_rdata),
    .dmem_addr(dmem_addr), .dmem_re(dmem_re), .dmem_we(dmem_we),
    .dmem_be(dmem_be), .dmem_wdata(dmem_wdata), .dmem_rdata(dmem_rdata),
    .retire_valid(retire_valid), .retire_pc(retire_pc),
    .retire_instr(retire_instr), .retire_rd_we(retire_rd_we),
    .retire_rd(retire_rd), .retire_rd_val(retire_rd_val)
  );

  wire [XLEN-1:0] i_off = imem_addr - RAM_BASE;
  wire [XLEN-1:0] d_off = dmem_addr - RAM_BASE;
  wire i_in = (imem_addr >= RAM_BASE) && (i_off[XLEN-1:2] < MEM_WORDS);
  wire d_in = (dmem_addr >= RAM_BASE) && (d_off[XLEN-1:2] < MEM_WORDS);
  wire [AW-1:0] i_idx = i_off[AW+1:2];
  wire [AW-1:0] d_idx = d_off[AW+1:2];

  assign imem_rdata = i_in ? ram[i_idx] : 32'h0;
  assign dmem_rdata = d_in ? ram[d_idx] : 32'h0;

  logic            tohost_we_r;
  logic [XLEN-1:0] tohost_r;
  assign tohost    = tohost_r;
  assign tohost_we = tohost_we_r;

  wire [XLEN-1:0] cur_word = ram[d_idx];
  wire [XLEN-1:0] merged_word = {
    dmem_be[3] ? dmem_wdata[31:24] : cur_word[31:24],
    dmem_be[2] ? dmem_wdata[23:16] : cur_word[23:16],
    dmem_be[1] ? dmem_wdata[15:8]  : cur_word[15:8],
    dmem_be[0] ? dmem_wdata[7:0]   : cur_word[7:0]
  };

  always_ff @(posedge clk) begin
    tohost_we_r <= 1'b0;
    if (!rst && dmem_we) begin
      if (d_in) ram[d_idx] <= merged_word;
      else if (dmem_addr == TOHOST_ADDR) begin
        tohost_r <= dmem_wdata; tohost_we_r <= 1'b1;
      end
    end
  end
endmodule

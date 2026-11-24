// ============================================================================
// naada_isa_soc.sv — SoC wrapper used ONLY by run_isa.sh / tb_naada_isa.sv to
// run the official riscv-tests on the real naada_core.
//
// It differs from rtl/naada_soc.sv in exactly one way: the official tests link
// their code AND their data contiguously into one read/write region, so this
// wrapper gives the core a single unified RAM at 0x8000_0000 (instruction fetch
// and load/store both index it) instead of the product SoC's separate IMEM@0 /
// DRAM@0x8000_0000 split. naada_core is instantiated with RESET_PC set to the
// same base, so the tests execute at their real link addresses — no aliasing.
// tohost stays at the family-standard 0x2000_0000; a store there ends the run.
// ============================================================================
`include "three_sipp_esr_pkg.sv"

module naada_isa_soc
  import three_sipp_esr_pkg::*;
#(
  parameter int unsigned RAM_WORDS = 16384,               // 64 KB unified RAM
  parameter logic [XLEN-1:0] BASE        = 32'h8000_0000,
  parameter logic [XLEN-1:0] TOHOST_ADDR = 32'h2000_0000
)(
  input  logic            clk,
  input  logic            rst,
  output logic [XLEN-1:0] tohost,
  output logic            tohost_we,
  output logic            retire_valid,
  output logic [XLEN-1:0] retire_pc,
  output logic [XLEN-1:0] retire_instr
);
  localparam int AW = $clog2(RAM_WORDS);
  logic [XLEN-1:0] ram [0:RAM_WORDS-1];

  logic [XLEN-1:0] imem_addr, imem_rdata;
  logic [XLEN-1:0] dmem_addr, dmem_wdata, dmem_rdata;
  logic            dmem_re, dmem_we;
  logic [3:0]      dmem_be;
  logic [XLEN-1:0] r_val;
  logic            r_rdwe;
  logic [4:0]      r_rd;

  naada_core #(.RESET_PC(BASE)) u_core (
    .clk(clk), .rst(rst),
    .imem_addr(imem_addr), .imem_rdata(imem_rdata),
    .dmem_addr(dmem_addr), .dmem_re(dmem_re), .dmem_we(dmem_we),
    .dmem_be(dmem_be), .dmem_wdata(dmem_wdata), .dmem_rdata(dmem_rdata),
    .retire_valid(retire_valid), .retire_pc(retire_pc),
    .retire_instr(retire_instr), .retire_rd_we(r_rdwe), .retire_rd(r_rd),
    .retire_rd_val(r_val)
  );

  // ---- unified RAM: BASE is 64 KB-aligned, so the low bits index it --------
  wire [AW-1:0] iidx = imem_addr[AW+1:2];
  wire [AW-1:0] didx = dmem_addr[AW+1:2];
  wire          in_ram = (dmem_addr[31:16] == BASE[31:16]);

  assign imem_rdata = ram[iidx];
  assign dmem_rdata = in_ram ? ram[didx] : 32'h0;

  logic            twe;
  logic [XLEN-1:0] tr;
  assign tohost = tr; assign tohost_we = twe;

  wire [XLEN-1:0] cur = ram[didx];
  wire [XLEN-1:0] merged = {
    dmem_be[3] ? dmem_wdata[31:24] : cur[31:24],
    dmem_be[2] ? dmem_wdata[23:16] : cur[23:16],
    dmem_be[1] ? dmem_wdata[15:8]  : cur[15:8],
    dmem_be[0] ? dmem_wdata[7:0]   : cur[7:0]
  };

  always_ff @(posedge clk) begin
    twe <= 1'b0;
    if (rst) begin
      // nothing
    end else if (dmem_we) begin
      if (in_ram) ram[didx] <= merged;
      else if (dmem_addr == TOHOST_ADDR) begin tr <= dmem_wdata; twe <= 1'b1; end
    end
  end
endmodule

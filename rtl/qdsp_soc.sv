// ============================================================================
// qdsp_soc.sv - simulation SoC for QDSP: clocked memories, read data one cycle after the address.
//   0x0000_0000 instruction memory (data port read-only)   0x8000_0000 data memory
//   0x2000_0000 W: tohost    0x2000_0010 W: interrupt lines {external, software, timer}
// ============================================================================
`include "three_sipp_esr_pkg.sv"

module qdsp_soc
  import three_sipp_esr_pkg::*;
#(
  parameter int unsigned IMEM_WORDS = 8192,
  parameter int unsigned DRAM_WORDS = 8192,
  parameter logic [XLEN-1:0] TOHOST_ADDR = 32'h2000_0000,
  parameter logic [XLEN-1:0] DRAM_BASE   = 32'h8000_0000
)(
  input  logic              clk,
  input  logic              rst,
  output logic [XLEN-1:0]   tohost,
  output logic              tohost_we,
  output logic              retire_valid,
  output logic [XLEN-1:0]   retire_pc,
  output logic [XLEN-1:0]   retire_instr,
  output logic              retire_rd_we,
  output logic [4:0]        retire_rd,
  output logic [XLEN-1:0]   retire_rd_val
);
  localparam int IAW = $clog2(IMEM_WORDS), DAW = $clog2(DRAM_WORDS);
  logic [XLEN-1:0] imem [0:IMEM_WORDS-1];
  logic [XLEN-1:0] dram [0:DRAM_WORDS-1];
  logic [XLEN-1:0] iaddr, irdata, daddr, dwdata, drdata;
  logic            dre, dwe;
  logic [3:0]      dbe;
  logic [2:0]      irq;

  qdsp_core u_core (.clk, .rst, .irq_timer(irq[0]), .irq_soft(irq[1]), .irq_ext(irq[2]),
    .imem_addr(iaddr), .imem_rdata(irdata),
    .dmem_addr(daddr), .dmem_re(dre), .dmem_we(dwe), .dmem_be(dbe), .dmem_wdata(dwdata), .dmem_rdata(drdata),
    .retire_valid, .retire_pc, .retire_instr, .retire_rd_we, .retire_rd, .retire_rd_val);

  wire in_dram = (daddr >= DRAM_BASE) && (daddr < DRAM_BASE + DRAM_WORDS*4);
  wire in_imem = (daddr < IMEM_WORDS*4);
  always_ff @(posedge clk) begin
    irdata    <= imem[iaddr[IAW+1:2]];
    drdata    <= in_dram ? dram[daddr[DAW+1:2]] : in_imem ? imem[daddr[IAW+1:2]] : 32'h0;
    tohost_we <= 1'b0;
    if (rst) irq <= 3'd0;
    else if (dwe) begin
      if (in_dram) begin
        for (int i = 0; i < 4; i++) if (dbe[i]) dram[daddr[DAW+1:2]][8*i +: 8] <= dwdata[8*i +: 8];
      end else if (daddr == TOHOST_ADDR) begin tohost <= dwdata; tohost_we <= 1'b1; end
      else if (daddr == TOHOST_ADDR + 32'd16) irq <= dwdata[2:0];
    end
  end
endmodule

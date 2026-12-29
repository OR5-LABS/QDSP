// ============================================================================
// tb_qdsp_debug_mem.sv — "the bus is quiet while the hart is parked".
//
// While qdsp_core is halted in debug mode, the abstract-command interface
// hijacks regfile read port 1 (rs1), so every address the datapath derives from
// rs1 is bogus. The core must therefore drive NO data-memory access at all
// while dbg_halted is high, and the instruction that was in EX at the halt must
// commit its memory effect exactly once, after the resume.
//
// Two instruction shapes can be sitting in EX at a halt with a memory write
// still owed, because their access takes two beats and only the second beat is
// an advancing cycle (the only kind of cycle a halt may be entered on):
//   (A) AMOADD.W — the read-modify-write store beat;
//   (B) a word store at a misaligned address — the high-word beat.
// Each is run as a tight loop and halted at 16 different phases so both beats
// are covered, and after every halt the testbench checks:
//   1. dmem_we never asserts while dbg_halted;
//   2. the target DRAM word does not change while halted;
//   3. the core resumes and the loop makes progress again.
//
//   iverilog -g2012 -DRISCV_DEBUG ... ; vvp sim/tb_qdsp_debug_mem
// ============================================================================
`timescale 1ns/1ps

module tb_qdsp_debug_mem;
  logic clk = 1'b0; always #5 clk = ~clk;
  logic rst;

  localparam int IMEM_WORDS = 8192;
  localparam int DRAM_WORDS = 8192;
  localparam logic [31:0] DRAM_BASE = 32'h8000_0000;
  logic [31:0] imem [0:IMEM_WORDS-1];
  logic [31:0] dram [0:DRAM_WORDS-1];

  logic [31:0] imem_addr, imem_rdata;
  logic [31:0] dmem_addr, dmem_wdata, dmem_rdata;
  logic        dmem_re, dmem_we;
  logic [3:0]  dmem_be;
  logic        rv; logic [31:0] rpc, rins, rval; logic rwe; logic [4:0] rrd;

  logic        dbg_haltreq, dbg_resumereq, dbg_halted;
  logic        dbg_ar_valid, dbg_ar_write;
  logic [4:0]  dbg_ar_regno;
  logic [31:0] dbg_ar_wdata, dbg_ar_rdata, dbg_dpc;

  qdsp_core u_core (
    .clk(clk), .rst(rst), .irq_timer(1'b0), .irq_soft(1'b0), .irq_ext(1'b0),
    .imem_addr(imem_addr), .imem_rdata(imem_rdata),
    .dmem_addr(dmem_addr), .dmem_re(dmem_re), .dmem_we(dmem_we),
    .dmem_be(dmem_be), .dmem_wdata(dmem_wdata), .dmem_rdata(dmem_rdata),
    .retire_valid(rv), .retire_pc(rpc), .retire_instr(rins),
    .retire_rd_we(rwe), .retire_rd(rrd), .retire_rd_val(rval),
    .dbg_haltreq(dbg_haltreq), .dbg_resumereq(dbg_resumereq), .dbg_halted(dbg_halted),
    .dbg_ar_valid(dbg_ar_valid), .dbg_ar_write(dbg_ar_write),
    .dbg_ar_regno(dbg_ar_regno), .dbg_ar_wdata(dbg_ar_wdata),
    .dbg_ar_rdata(dbg_ar_rdata), .dbg_dpc(dbg_dpc)
  );

  always_ff @(posedge clk) imem_rdata <= imem[imem_addr[$clog2(IMEM_WORDS)+1:2]];      // clocked: data one cycle after the address

  wire in_dram = (dmem_addr >= DRAM_BASE) && (dmem_addr < DRAM_BASE + DRAM_WORDS*4);
  wire [$clog2(DRAM_WORDS)-1:0] dram_idx =
        dmem_addr[$clog2(DRAM_WORDS)+1:2] - DRAM_BASE[$clog2(DRAM_WORDS)+1:2];
  always_ff @(posedge clk) dmem_rdata <= in_dram ? dram[dram_idx] : 32'h0;
  wire [31:0] cur_w = dram[dram_idx];
  wire [31:0] merged = {
    dmem_be[3] ? dmem_wdata[31:24] : cur_w[31:24],
    dmem_be[2] ? dmem_wdata[23:16] : cur_w[23:16],
    dmem_be[1] ? dmem_wdata[15:8]  : cur_w[15:8],
    dmem_be[0] ? dmem_wdata[7:0]   : cur_w[7:0]
  };
  always_ff @(posedge clk)
    if (!rst && dmem_we && in_dram) dram[dram_idx] <= merged;

  integer errors = 0;
  integer i, d, k, phase, wr_seen, prog;
  reg [31:0] snap;

  // ---- the two test loops (hand-assembled, word-addressed) -----------------
  // (A) AMOADD.W loop:                      (B) misaligned SW loop:
  //  0x00 lui a0, 0x80000                    0x00 lui a0, 0x80000
  //  0x04 li  a1, 1                          0x04 addi a0, a0, 1   (misaligned)
  //  0x08 sw  x0, 0(a0)                      0x08 li  a1, 0x11223344
  //  0x0c amoadd.w x0, a1, (a0)              0x0c sw  a1, 0(a0)
  //  0x10 j   -4                             0x10 j   -4
  task automatic load_program(input integer which);
    begin
      for (i = 0; i < IMEM_WORDS; i = i + 1) imem[i] = 32'h0000_0013;  // nop
      for (i = 0; i < DRAM_WORDS; i = i + 1) dram[i] = 32'h0;
      if (which == 0) begin
        imem[0] = 32'h8000_0537;   // lui  a0, 0x80000
        imem[1] = 32'h0010_0593;   // li   a1, 1
        imem[2] = 32'h0005_2023;   // sw   x0, 0(a0)
        imem[3] = 32'h00B5_202F;   // amoadd.w x0, a1, (a0)
        imem[4] = 32'hFFDF_F06F;   // j    -4
      end else begin
        imem[0] = 32'h8000_0537;   // lui  a0, 0x80000
        imem[1] = 32'h0015_0513;   // addi a0, a0, 1     -> misaligned word addr
        imem[2] = 32'h1122_35B7;   // lui  a1, 0x11223
        imem[3] = 32'h3445_8593;   // addi a1, a1, 0x344
        imem[4] = 32'h00B5_2023;   // sw   a1, 0(a0)
        imem[5] = 32'hFFDF_F06F;   // j    -4
      end
    end
  endtask

  initial begin
    dbg_haltreq = 1'b0; dbg_resumereq = 1'b0;
    dbg_ar_valid = 1'b0; dbg_ar_write = 1'b0; dbg_ar_regno = 5'd0; dbg_ar_wdata = 32'd0;

    for (phase = 0; phase < 2; phase = phase + 1) begin
      load_program(phase);
      for (d = 0; d < 16; d = d + 1) begin
        rst = 1'b1; repeat (4) @(posedge clk); rst = 1'b0;
        repeat (10 + d) @(posedge clk);

        // ---- halt ----------------------------------------------------------
        @(negedge clk); dbg_haltreq = 1'b1;
        for (i = 0; i < 40; i = i + 1) begin
          @(posedge clk); if (dbg_halted) i = 40;
        end
        @(negedge clk); dbg_haltreq = 1'b0;
        if (!dbg_halted) begin
          $display("[DBGMEM] FAIL phase %0d delay %0d: core did not halt", phase, d);
          errors = errors + 1;
        end else begin
          // ---- (1)+(2) the bus must stay quiet and memory must not change ---
          snap = dram[0]; wr_seen = 0;
          for (k = 0; k < 20; k = k + 1) begin
            @(posedge clk); #1;
            if (dmem_we && wr_seen == 0) begin
              $display("[DBGMEM] FAIL phase %0d delay %0d: dmem write while halted (addr=%08x data=%08x be=%b)",
                       phase, d, dmem_addr, dmem_wdata, dmem_be);
              wr_seen = 1; errors = errors + 1;
            end
          end
          if (dram[0] !== snap) begin
            $display("[DBGMEM] FAIL phase %0d delay %0d: DRAM[0] changed while halted: %08x -> %08x",
                     phase, d, snap, dram[0]);
            errors = errors + 1;
          end

          // ---- (3) resume and check the loop runs again ---------------------
          @(negedge clk); dbg_resumereq = 1'b1;
          @(posedge clk);
          @(negedge clk); dbg_resumereq = 1'b0;
          prog = 0;
          for (k = 0; k < 40; k = k + 1) begin
            @(posedge clk); #1;
            if (!dbg_halted && rv) prog = prog + 1;
          end
          if (prog == 0) begin
            $display("[DBGMEM] FAIL phase %0d delay %0d: no instruction retired after resume",
                     phase, d);
            errors = errors + 1;
          end
        end
      end
      if (phase == 0) $display("[DBGMEM] ok   phase 0 (AMOADD.W) swept 16 halt phases");
      else            $display("[DBGMEM] ok   phase 1 (misaligned SW) swept 16 halt phases");
    end

    if (errors == 0) $display("DEBUGMEM: PASS");
    else             $display("DEBUGMEM: FAIL (%0d errors)", errors);
    $finish;
  end

  initial begin #5000000; $display("DEBUGMEM: FAIL (timeout)"); $finish; end
endmodule

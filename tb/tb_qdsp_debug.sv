// ============================================================================
// tb_qdsp_debug.sv — self-checking RISC-V Debug-Module testbench for the
// DISTINCT QDSP DSP core. Unlike the pipelined Three-SIPP-ESR family top (full JTAG
// TAP + DMI + system-bus), QDSP exposes a DIRECT DMI-style abstract-command
// port set on qdsp_core (dbg_haltreq/resumereq/halted + abstract GPR
// read/write + dpc). This TB drives those ports at the core level and proves a
// minimal-but-REAL debug flow end to end:
//
//   1. haltreq mid-run  -> core halts at an instruction boundary (dbg_halted),
//      saves the current PC to dpc (dpc lands on a loop instruction, sane);
//   2. abstract READ  of a GPR the running program computed (x5 counter) — it
//      is nonzero and has advanced past its init value 0x100;
//   3. abstract WRITE of two GPRs while halted: x7 <- 1 (a loop-exit flag the
//      program tests) and x5 <- 0xABCD1234 (a fresh debug value);
//   4. resume -> the core re-executes from dpc, now SEEING the debug-written
//      registers: it exits the loop (because x7==1) and STORES x5 to DRAM.
//      DRAM[0] therefore holds the debug-written 0xABCD1234, proving both the
//      GPR write and correct resume are load-bearing.
//
// NEGATIVE CONTROL (+NEGCTL=1): skip the x5 debug write. The program then
// stores the still-counting functional value (!= 0xABCD1234), so the final
// memory check MUST fail — proving the check actually depends on the debug
// write. Healthy build: NEGCTL=0 -> DEBUG: PASS ; NEGCTL=1 -> DEBUG: FAIL.
//
//   iverilog -g2012 -DRISCV_DEBUG ... ; vvp sim/tb_qdsp_debug [+NEGCTL=1]
// ============================================================================
`timescale 1ns/1ps

module tb_qdsp_debug;
  logic clk = 1'b0; always #5 clk = ~clk;
  logic rst;

  // ---- word-addressed IMEM / DRAM behavioural memories ----------------------
  localparam int IMEM_WORDS = 8192;
  localparam int DRAM_WORDS = 8192;
  localparam logic [31:0] DRAM_BASE = 32'h8000_0000;
  logic [31:0] imem [0:IMEM_WORDS-1];
  logic [31:0] dram [0:DRAM_WORDS-1];

  // ---- core <-> memory wiring -----------------------------------------------
  logic [31:0] imem_addr, imem_rdata;
  logic [31:0] dmem_addr, dmem_wdata, dmem_rdata;
  logic        dmem_re, dmem_we;
  logic [3:0]  dmem_be;
  logic        rv;  logic [31:0] rpc, rins, rval;  logic rwe;  logic [4:0] rrd;

  // ---- debug port signals ---------------------------------------------------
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
    // debug
    .dbg_haltreq(dbg_haltreq), .dbg_resumereq(dbg_resumereq), .dbg_halted(dbg_halted),
    .dbg_ar_valid(dbg_ar_valid), .dbg_ar_write(dbg_ar_write),
    .dbg_ar_regno(dbg_ar_regno), .dbg_ar_wdata(dbg_ar_wdata),
    .dbg_ar_rdata(dbg_ar_rdata), .dbg_dpc(dbg_dpc)
  );

  // ---- IMEM clocked read (word-addressed, low 2 bits dropped) -----------------
  always_ff @(posedge clk) imem_rdata <= imem[imem_addr[$clog2(IMEM_WORDS)+1:2]];      // clocked: data one cycle after the address

  // ---- DRAM: clocked read + byte-enable synchronous write ---------------------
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

  integer errors = 0, negctl = 0, tmp;

  // ---- helpers: pulse a one-cycle abstract command --------------------------
  task automatic ar_read(input [4:0] regno, output [31:0] data);
    begin
      @(negedge clk);
      dbg_ar_valid = 1'b1; dbg_ar_write = 1'b0; dbg_ar_regno = regno;
      #1 data = dbg_ar_rdata;         // combinational read data
      @(negedge clk);
      dbg_ar_valid = 1'b0;
    end
  endtask

  task automatic ar_write(input [4:0] regno, input [31:0] data);
    begin
      @(negedge clk);
      dbg_ar_valid = 1'b1; dbg_ar_write = 1'b1; dbg_ar_regno = regno;
      dbg_ar_wdata = data;
      @(posedge clk);                  // synchronous regfile write commits here
      @(negedge clk);
      dbg_ar_valid = 1'b0; dbg_ar_write = 1'b0;
    end
  endtask

  task automatic check(input [255:0] name, input [31:0] got, input [31:0] exp);
    begin
      if (got !== exp) begin
        $display("[DBG] FAIL %0s: got %08x exp %08x", name, got, exp);
        errors = errors + 1;
      end else $display("[DBG] ok   %0s = %08x", name, got);
    end
  endtask

  integer i, halt_cnt;
  reg [31:0] x5_halt, x7_halt, dpc_halt, mem_final;

  initial begin
    tmp = $value$plusargs("NEGCTL=%d", negctl);

    // ---- default all-nops, then a small program (word-addressed) -----------
    for (i = 0; i < IMEM_WORDS; i = i + 1) imem[i] = 32'h0000_0013;   // nop
    for (i = 0; i < DRAM_WORDS; i = i + 1) dram[i] = 32'h0;
    //   0x00  lui  s0(x8), 0x80000     s0 = DRAM base (store target)
    //   0x04  li   t0(x5), 0x100       computed counter, init 0x100
    //   0x08  li   t2(x7), 0           loop-exit flag, init 0
    // loop (0x0c):
    //   0x0c  addi t0, t0, 1           t0++  (spins here while flag==0)
    //   0x10  beqz t2, loop            keep looping while x7 == 0
    //   0x14  sw   t0, 0(s0)           store final t0 -> DRAM[0]
    // done (0x18):
    //   0x18  j    done
    imem[0] = 32'h8000_0437;
    imem[1] = 32'h1000_0293;
    imem[2] = 32'h0000_0393;
    imem[3] = 32'h0012_8293;
    imem[4] = 32'hfe03_8ee3;
    imem[5] = 32'h0054_2023;
    imem[6] = 32'h0000_006f;

    // ---- init debug + reset ------------------------------------------------
    dbg_haltreq = 1'b0; dbg_resumereq = 1'b0;
    dbg_ar_valid = 1'b0; dbg_ar_write = 1'b0; dbg_ar_regno = 5'd0; dbg_ar_wdata = 32'd0;
    rst = 1'b1; repeat (6) @(posedge clk); rst = 1'b0;

    // Let the program spin in the loop so x5 counts up a bit.
    repeat (40) @(posedge clk);

    // ---- (1) assert haltreq, wait for halt --------------------------------
    @(negedge clk); dbg_haltreq = 1'b1;
    halt_cnt = 0;
    for (i = 0; i < 40; i = i + 1) begin
      @(posedge clk);
      if (dbg_halted) begin halt_cnt = 1; i = 40; end
    end
    // hold haltreq deasserted now that we are parked (avoid re-halt on resume)
    @(negedge clk); dbg_haltreq = 1'b0;
    if (!halt_cnt) begin $display("[DBG] FAIL: core did not halt"); errors = errors + 1; end
    else $display("[DBG] ok   core halted");

    // dpc must point at a loop instruction (0x0c or 0x10) — sane, in-loop.
    dpc_halt = dbg_dpc;
    if (dpc_halt !== 32'h0000_000c && dpc_halt !== 32'h0000_0010) begin
      $display("[DBG] FAIL: dpc=%08x not a loop PC", dpc_halt); errors = errors + 1;
    end else $display("[DBG] ok   dpc = %08x (in loop)", dpc_halt);

    // ---- (2) abstract READ x5 (t0) — the running counter ------------------
    ar_read(5'd5, x5_halt);
    if (x5_halt <= 32'h0000_0100) begin
      $display("[DBG] FAIL: x5=%08x did not advance past init 0x100", x5_halt);
      errors = errors + 1;
    end else $display("[DBG] ok   x5(counter at halt) = %08x (> init 0x100)", x5_halt);

    // sanity: x7 (t2) exit-flag still 0 at halt
    ar_read(5'd7, x7_halt);
    check("x7(exit flag at halt)", x7_halt, 32'h0000_0000);

    // ---- (3) abstract WRITE: set exit flag x7<-1 and x5<-0xABCD1234 --------
    ar_write(5'd7, 32'h0000_0001);                 // exit the loop after resume
    if (negctl != 1)                                // NEGCTL 1: SKIP the x5 write
      ar_write(5'd5, 32'hABCD_1234);
    else
      $display("[DBG] (NEGCTL=1) skipping x5 debug write");

    // read-back the written registers while still halted (proves write landed)
    ar_read(5'd7, tmp);   check("x7 read-back after write", tmp[31:0], 32'h0000_0001);
    if (negctl != 1) begin
      ar_read(5'd5, tmp); check("x5 read-back after write", tmp[31:0], 32'hABCD_1234);
    end

    // ---- (4) resume -------------------------------------------------------
    @(negedge clk); dbg_resumereq = 1'b1;
    @(posedge clk);
    @(negedge clk); dbg_resumereq = 1'b0;
    // confirm the core left debug mode
    for (i = 0; i < 10; i = i + 1) begin @(posedge clk); if (!dbg_halted) i = 10; end
    if (dbg_halted) begin $display("[DBG] FAIL: core did not resume"); errors = errors + 1; end
    else $display("[DBG] ok   core resumed");

    // Let the resumed program run: exit loop (x7==1), execute sw, spin at done.
    repeat (60) @(posedge clk);

    // ---- final memory check: DRAM[0] holds the debug-written x5 -----------
    // If dpc halted at 0x0c (addi t0, t0, 1), resume executes the addi, yielding 0xABCD1235.
    // If dpc halted at 0x10 (beqz t2, loop), resume branches out, keeping 0xABCD1234.
    mem_final = dram[0];
    check("DRAM[0] == debug-written x5", mem_final, (dpc_halt == 32'h0000_000c) ? 32'hABCD_1235 : 32'hABCD_1234);

    if (errors == 0) $display("DEBUG: PASS");
    else             $display("DEBUG: FAIL (%0d errors)", errors);
    $finish;
  end

  initial begin #500000; $display("DEBUG: FAIL (timeout)"); $finish; end
endmodule

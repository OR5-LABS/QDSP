// ============================================================================
// qdsp_core.sv - QDSP: RV32IMAC_Zicsr_Zifencei with a fixed-point signal processing unit.
//
//   F : qdsp_fetch (synchronous instruction memory, BTB + gshare + return stack, loop registers)
//   X : decode, register read, ALU, branch resolve, CSR/trap/interrupt, data-memory address phase
//   W : load data, multiply sum; packed DSP operations; products of the DSP unit
//   B : result register: sums, rounding, accumulators, register write
//
// The DSP instructions and their encoding are listed in qdsp_pkg.sv; the datapath is qdsp_dsp.sv.
// 16-bit operations take their operands from a W bypass, so they never wait for a preceding
// load. Pointers and loop registers belong to X, everything else of the DSP state to B.
//
// Machine mode only; timer, software and external interrupt.
// ============================================================================
`include "three_sipp_esr_pkg.sv"

module qdsp_core
  import three_sipp_esr_pkg::*;
  import qdsp_pkg::*;
#(
  parameter logic [XLEN-1:0] RESET_PC    = 32'h0000_0000,
  parameter bit              BPRED       = 1'b1,
  parameter int unsigned     BHT_BITS    = 8,
  parameter int unsigned     BTB_BITS    = 7,
  parameter int unsigned     BTB_TAG     = 0,      // tag bits of the target buffer, 0 = all
  parameter bit              IRQ_EN      = 1'b1
)(
  input  logic              clk,
  input  logic              rst,
  input  logic              irq_timer, irq_soft, irq_ext,   // level, synchronous to clk
  // Memories are read synchronously: address in one cycle, data in the next.
  output logic [XLEN-1:0]   imem_addr,
  input  logic [XLEN-1:0]   imem_rdata,
  output logic [XLEN-1:0]   dmem_addr,
  output logic              dmem_re,
  output logic              dmem_we,
  output logic [3:0]        dmem_be,
  output logic [XLEN-1:0]   dmem_wdata,
  input  logic [XLEN-1:0]   dmem_rdata,
  // retire trace, one event per retired instruction
  output logic              retire_valid,
  output logic [XLEN-1:0]   retire_pc,
  output logic [XLEN-1:0]   retire_instr,
  output logic              retire_rd_we,
  output logic [4:0]        retire_rd,
  output logic [XLEN-1:0]   retire_rd_val
`ifdef RISCV_DEBUG
  ,
  // halt, resume, and one general register read or written per cycle while halted
  input  logic              dbg_haltreq,
  input  logic              dbg_resumereq,
  output logic              dbg_halted,
  input  logic              dbg_ar_valid,
  input  logic              dbg_ar_write,
  input  logic [4:0]        dbg_ar_regno,
  input  logic [XLEN-1:0]   dbg_ar_wdata,
  output logic [XLEN-1:0]   dbg_ar_rdata,  // valid in the same cycle
  output logic [XLEN-1:0]   dbg_dpc
`endif
`ifdef RISCV_FORMAL
  ,
  output logic              rvfi_valid,
  output logic [63:0]       rvfi_order,
  output logic [31:0]       rvfi_insn,
  output logic              rvfi_trap,
  output logic              rvfi_halt,
  output logic              rvfi_intr,
  output logic [1:0]        rvfi_mode,
  output logic [1:0]        rvfi_ixl,
  output logic [4:0]        rvfi_rs1_addr,
  output logic [4:0]        rvfi_rs2_addr,
  output logic [XLEN-1:0]   rvfi_rs1_rdata,
  output logic [XLEN-1:0]   rvfi_rs2_rdata,
  output logic [4:0]        rvfi_rd_addr,
  output logic [XLEN-1:0]   rvfi_rd_wdata,
  output logic [XLEN-1:0]   rvfi_pc_rdata,
  output logic [XLEN-1:0]   rvfi_pc_wdata,
  output logic [XLEN-1:0]   rvfi_mem_addr,
  output logic [3:0]        rvfi_mem_rmask,
  output logic [3:0]        rvfi_mem_wmask,
  output logic [XLEN-1:0]   rvfi_mem_rdata,
  output logic [XLEN-1:0]   rvfi_mem_wdata
`endif
);
  localparam logic [6:0] OP_AMO     = 7'b0101111;

  // ==========================================================================
  // Pipeline control
  // ==========================================================================
  logic            x_stall;            // X keeps its instruction
  logic            w_busy;             // W needs another cycle
  logic            rdr_q;              // registered redirect: flushes F and X
  logic [XLEN-1:0] rdr_tgt_q;
  logic            dbg_freeze, dbg_mode;

  // ==========================================================================
  // F
  // ==========================================================================
  logic            fx_valid, x_comp, x_ptaken, x_csr_ok;
  logic [XLEN-1:0] f_pc, x_pc, x_instr, x_ptarget;
  logic            ras_go, upd_en, upd_cond, upd_taken, upd_call, upd_ret;
  logic [XLEN-1:0] upd_target, x_seq;

  logic            x_dsp_ok, x_last, x_ploop;
  logic [XLEN-1:1] lp_start, lp_last;  // hardware loop: first and last instruction, passes left
  logic [XLEN-1:0] lp_cnt;
  qdsp_fetch #(.RESET_PC(RESET_PC), .RVC(1'b1), .BPRED(BPRED),
               .BHT_BITS(BHT_BITS), .BTB_BITS(BTB_BITS), .BTB_TAG(BTB_TAG)) u_fetch (
    .clk, .rst, .imem_addr, .imem_rdata,
    .hold(x_stall), .freeze(dbg_freeze), .rdr(rdr_q), .rdr_tgt(rdr_tgt_q), .f_pc,
    .x_valid(fx_valid), .x_pc, .x_instr, .x_comp, .x_csr_ok, .x_dsp_ok, .x_last, .x_ploop, .x_ptaken, .x_ptarget,
    .lp_start, .lp_last, .lp_cnt,
    .ras_go, .upd_en, .upd_cond, .upd_taken, .upd_call, .upd_ret, .upd_target, .upd_seq(x_seq));

  wire x_v = fx_valid && !rdr_q;       // X holds a right-path instruction

  // ==========================================================================
  // X : decode
  // ==========================================================================
  wire [6:0] opcode = x_instr[6:0];
  wire [4:0] rd     = x_instr[11:7];
  wire [2:0] funct3 = x_instr[14:12];
  wire [4:0] rs1    = x_instr[19:15];
  wire [4:0] rs2    = x_instr[24:20];
  wire [6:0] funct7 = x_instr[31:25];

  logic [XLEN-1:0] imm_i, imm_s, imm_b, imm_u, imm_j;
  three_sipp_esr_immgen u_imm (.instr(x_instr), .imm_i, .imm_s, .imm_b, .imm_u, .imm_j);

  logic legal, is_lui, is_auipc, is_jal, is_jalr, is_branch, is_load, is_store;
  logic is_mul, is_div, is_custom, is_fencei, wr_rd;
  logic is_csr, is_ecall, is_mret;
  logic is_ebreak;
  logic is_amo;
  wire  is_lr      = is_amo && (funct7[6:2] == 5'b00010);
  wire  is_sc      = is_amo && (funct7[6:2] == 5'b00011);
  wire  is_amo_rmw = is_amo && !is_lr && !is_sc;
  logic uses1, uses2;                  // operands needed in X
  logic d_xops;                        // uses the 32x32 multiplier (operands in X)
  logic d_sel;                         // RDACC
  logic d_xrd, d_wr;                   // DSPRD of a pointer or loop register, DSPWR
  logic d_ptr, d_loop;                 // access through a pointer, LOOP
  always_comb begin
    legal = 1'b1; wr_rd = 1'b0; uses1 = 1'b0; uses2 = 1'b0;
    is_lui = 1'b0; is_auipc = 1'b0; is_jal = 1'b0; is_jalr = 1'b0; is_branch = 1'b0;
    is_load = 1'b0; is_store = 1'b0; is_mul = 1'b0; is_div = 1'b0; is_custom = 1'b0;
    is_fencei = 1'b0; is_ebreak = 1'b0;
    is_csr = 1'b0; is_ecall = 1'b0; is_mret = 1'b0;
    is_amo = 1'b0;
    d_xops = 1'b0; d_sel = 1'b0; d_xrd = 1'b0; d_wr = 1'b0; d_ptr = 1'b0; d_loop = 1'b0;
    unique case (opcode)
      OP_LUI:   begin is_lui = 1'b1; wr_rd = 1'b1; end
      OP_AUIPC: begin is_auipc = 1'b1; wr_rd = 1'b1; end
      OP_JAL:   begin is_jal = 1'b1; wr_rd = 1'b1; end
      OP_JALR:  begin is_jalr = 1'b1; wr_rd = 1'b1; uses1 = 1'b1; legal = (funct3 == 3'b000); end
      OP_BRANCH: begin
        is_branch = 1'b1; uses1 = 1'b1; uses2 = 1'b1; legal = (funct3[2:1] != 2'b01);
      end
      OP_LOAD: begin
        is_load = 1'b1; wr_rd = 1'b1; uses1 = 1'b1;
        legal = (funct3[1:0] != 2'b11) && (funct3 != 3'b110);
      end
      OP_STORE: begin
        is_store = 1'b1; uses1 = 1'b1; uses2 = 1'b1; legal = !funct3[2] && (funct3 != 3'b011);
      end
      OP_OPIMM: begin
        wr_rd = 1'b1; uses1 = 1'b1;
        if (funct3 == 3'b001) legal = (funct7 == 7'd0);
        if (funct3 == 3'b101) legal = ({funct7[6], funct7[4:0]} == 6'd0);
      end
      OP_OP: begin
        wr_rd = 1'b1; uses1 = 1'b1; uses2 = 1'b1;
        if (funct7 == 7'b0000001) begin is_div = funct3[2]; is_mul = !funct3[2]; end
        else legal = (funct7 == 7'd0) ||
                     (funct7 == 7'b0100000 && (funct3 == 3'b000 || funct3 == 3'b101));
      end
      OP_AMO: begin
        is_amo = 1'b1; wr_rd = 1'b1; uses1 = 1'b1; uses2 = 1'b1;
        unique case (funct7[6:2])
          5'b00010: legal = (rs2 == 5'd0);
          5'b00011, 5'b00001, 5'b00000, 5'b00100, 5'b01100, 5'b01000,
          5'b10000, 5'b10100, 5'b11000, 5'b11100: ;
          default: legal = 1'b0;
        endcase
        if (funct3 != 3'b010) legal = 1'b0;
      end
      OP_C0: begin
        is_custom = 1'b1; legal = x_dsp_ok;
        wr_rd = !(funct7 == 7'd0 && funct3 == 3'd2);                               // QCLR
        d_xops = (funct7 == 7'd0 && funct3 == 3'd0) || (funct7 == 7'd4 && funct3 == 3'd3);   // QMAC, MULQ31
        uses1 = d_xops; uses2 = d_xops;
      end
      OP_C1: begin
        is_custom = 1'b1; legal = x_dsp_ok; wr_rd = (funct3 != 3'd3);
        d_sel = (funct3 == 3'd1);
        d_xrd = (funct3 == 3'd2) && x_instr[23];
        d_wr  = (funct3 == 3'd3); uses1 = d_wr;
      end
      OP_C2: begin
        is_custom = 1'b1; legal = x_dsp_ok;
        d_ptr = (funct3 != 3'd3); d_loop = !d_ptr;
        is_load = d_ptr && !funct3[2]; is_store = funct3[2]; wr_rd = is_load;
        uses1 = d_loop || (funct3 == 3'd6); uses2 = funct3[2] || (funct3 == 3'd2);
      end
      OP_C3: begin
        is_custom = 1'b1; legal = x_dsp_ok;
        d_ptr = funct7[2]; is_load = funct7[2]; wr_rd = funct7[2];
        uses1 = (funct3 == 3'd5); uses2 = uses1;                                   // MACW
      end
      OP_FENCE: begin is_fencei = (funct3 == 3'b001); legal = (funct3[2:1] == 2'b00); end
      OP_SYSTEM: begin
        if (funct3 == 3'b000) begin
          if ({rd, rs1} != 10'd0) legal = 1'b0;
          else unique case (x_instr[31:20])
            12'h000: is_ecall  = 1'b1;
            12'h001: is_ebreak = 1'b1;
            12'h302: is_mret   = 1'b1;
            12'h105: ;                          // WFI completes at once
            default: legal = 1'b0;
          endcase
        end else begin
          is_csr = 1'b1; wr_rd = 1'b1; uses1 = !funct3[2]; legal = (funct3 != 3'b100);
        end
      end
      default: legal = 1'b0;
    endcase
  end
  wire  d_half   = is_custom && funct3[0];                       // halfword access through a pointer
  wire  d_lpset  = d_loop || (d_wr && x_instr[23] && x_instr[22]);   // the loop registers change
  ctl_t x_ctl;
  assign x_ctl   = dsp_ctl(x_instr);

  // ==========================================================================
  // X : registers and forwarding
  // Results reach the register file through the result register B behind W:
  //   computed in X                 : bypassed from W (w_alu) and B (b_val), no delay
  //   loads, multiplies, DSP in W   : bypassed from B, one cycle of use delay
  //   DSP results of B              : read from the register file, two cycles
  // The DSP unit reads its operands in W, where the previous instruction's result is in B
  // (w_late*), so it does not wait for a load or multiply. DSP instructions that need an
  // operand in X (32x32 product, store data, steps, state writes) wait like any other.
  // ==========================================================================
  logic            w_valid, w_we, w_slow;       // w_we implies rd != 0
  logic [4:0]      w_rd;
  logic [XLEN-1:0] w_alu, w_val;
  logic            b_valid, b_we;               // result register behind W
  logic [4:0]      b_rd;
  logic [XLEN-1:0] b_val;                        // result of W
  logic            w_acc;                        // changes a 64-bit accumulator
  logic            w_slow2, b_slow;              // the result is only ready at the end of B
  logic [XLEN-1:0] b_res;                        // what B writes to the register file
  logic            rf_we;
  logic [4:0]      rf_wa, rf_ra1;
  logic [XLEN-1:0] rf_wd, rf_rd1, rf_rd2;
  three_sipp_esr_regfile #(.WRITE_FIRST(0)) u_rf (.clk, .ra1(rf_ra1), .ra2(rs2),
    .rd1(rf_rd1), .rd2(rf_rd2), .we(rf_we), .wa(rf_wa), .wd(rf_wd));
  wire w_wr = w_valid && w_we;
  wire b_wr = b_valid && b_we;
  wire m1   = w_wr && (w_rd == rs1);
  wire m2   = w_wr && (w_rd == rs2);
  wire n1   = b_wr && (b_rd == rs1);
  wire n2   = b_wr && (b_rd == rs2);
  wire [XLEN-1:0] op1 = m1 ? w_alu : n1 ? b_val : rf_rd1;
  wire [XLEN-1:0] op2 = m2 ? w_alu : n2 ? b_val : rf_rd2;
  wire hz_slow = (uses1 && (m1 ? w_slow : (n1 && b_slow))) || (uses2 && (m2 ? w_slow : (n2 && b_slow))) ||
                 (is_custom && w_slow2 && (m1 || m2)) || (d_sel && w_acc);

  // ==========================================================================
  // X : execute
  // ==========================================================================
  // opcode[5] tells OP from OP-IMM; for every other instruction alu_y is not used
  wire [XLEN-1:0] alu_b   = opcode[5] ? op2 : imm_i;
  wire            alu_alt = funct7[5] && (opcode[5] || funct3 == 3'b101);
  logic [XLEN-1:0] alu_y;
  qdsp_alu u_alu (.op(funct3), .alt(alu_alt), .a(op1), .b(alu_b), .y(alu_y));

  // load/store/JALR address: its own adder, outside the ALU result mux
  wire [XLEN-1:0] ls_addr = op1 + (is_amo ? 32'd0 : is_store ? imm_s : imm_i);
  wire [1:0]      ls_off  = ls_addr[1:0];
  wire [1:0]      m_width = !d_ptr ? funct3[1:0] : (opcode == OP_C2 && d_half) ? 2'd1 : 2'd2;

  logic br_taken;
  wire  cmp_eq  = (op1 == op2);
  wire  cmp_ltu = (op1 < op2);
  wire  cmp_lt  = (op1[31] != op2[31]) ? op1[31] : cmp_ltu;
  always_comb unique case (funct3[2:1])
    2'b00:   br_taken = cmp_eq  ^ funct3[0];
    2'b10:   br_taken = cmp_lt  ^ funct3[0];
    default: br_taken = cmp_ltu ^ funct3[0];
  endcase

  assign x_seq = x_pc + (x_comp ? 32'd2 : 32'd4);
  wire [XLEN-1:0] x_pcrel  = x_pc + (is_auipc ? imm_u : is_jal ? imm_j : imm_b);
  wire [XLEN-1:0] x_jalr   = {ls_addr[XLEN-1:1], 1'b0};
  // hardware loop: the instruction at lp_last goes back to lp_start while passes remain. A
  // branch, a jump, MRET or a write of the loop registers in that place ignores the loop.
  logic            lp_more;            // lp_cnt > 1
  logic            lp_some;            // lp_cnt > 0
  wire            lp_here  = x_last && lp_some && !(is_branch || is_jal || is_jalr || is_mret || d_lpset);
  wire            x_loop   = lp_here && lp_more;
  wire            is_cti   = legal && (is_branch || is_jal || is_jalr);
  wire            x_taken  = legal && (is_jal || is_jalr || (is_branch && br_taken));
  wire [XLEN-1:0] x_target = is_jalr ? x_jalr : x_pcrel;
  // Every prediction is checked, also on instructions that are not control transfers
  // (a stale entry after code was modified). The two targets are compared separately so
  // that the PC-relative one does not wait for the register operands.
  wire            tgt_ok   = is_jalr ? (x_ptarget == x_jalr) : (x_ptarget == x_pcrel);
  wire            x_mispred = x_loop ? !x_ploop : x_taken ? !(x_ptaken && !x_ploop && tgt_ok) : x_ptaken;

  wire  [11:0]     csr_num = x_instr[31:20];
  wire             csr_wen = is_csr && ((funct3[1:0] == 2'b01) || (rs1 != 5'd0));
  // ---- divider --------------------------------------------------------------
  logic            irq_now;            // an interrupt takes the place of the instruction in X
  logic            div_start, div_busy, div_done;
  logic [XLEN-1:0] div_result;
  qdsp_div u_div (.clk, .rst, .start(div_start), .is_signed(!funct3[0]), .is_rem(funct3[1]),
    .a(op1), .b(op2), .busy(div_busy), .done(div_done), .result(div_result));
  wire x_div = x_v && is_div && !irq_now;
  logic div_run;                       // the divide in X has been started
  assign div_start = x_div && !div_run && !hz_slow && !w_busy;
  always_ff @(posedge clk) begin
    if (rst || div_done) div_run <= 1'b0;
    else if (div_start)  div_run <= 1'b1;
  end
  // A CSR instruction stays in X for three cycles: older instructions reach the counters
  // (one cycle after they leave X), the CSR is read into a register, the write happens. One
  // that writes stays for a fourth cycle, so that an interrupt it enables is seen in time.
  logic [1:0] csr_st;
  wire  csr_wait = x_v && is_csr && !irq_now && (csr_st != (csr_wen ? 2'd3 : 2'd2));
  wire  x_hold   = w_busy || (x_v && hz_slow) || (x_div && !div_done);
  assign x_stall = x_hold || csr_wait;
  always_ff @(posedge clk) begin
    if (rst || !csr_wait) csr_st <= 2'd0;
    else if (!x_hold)     csr_st <= csr_st + 2'd1;
  end
  // Interrupts: the request comes from a register and replaces the instruction in X, unless
  // that instruction has already started something.
  logic       irq_req, irq_q;
  logic [3:0] irq_cause, irq_cause_q;
  always_ff @(posedge clk) begin
    irq_q <= irq_req && IRQ_EN && !rst; irq_cause_q <= irq_cause;
  end
  assign irq_now = irq_q && !div_run && (csr_st == 2'd0);

  wire x_go = x_v && !x_stall;         // the instruction in X leaves it this cycle

  // ==========================================================================
  // X : CSRs and traps (shared machine-mode CSR file)
  // ==========================================================================
  wire             x_ebrk_dbg;         // EBREAK entering debug mode: does not retire
  wire  [XLEN-1:0] csr_src = funct3[2] ? {27'd0, rs1} : op1;
  logic [XLEN-1:0] csr_rdata, csr_rnow, csr_wdata;
  always_ff @(posedge clk) csr_rdata <= csr_rnow;
  always_comb begin
    unique case (funct3[1:0])
      2'b01:   csr_wdata = csr_src;
      2'b10:   csr_wdata = csr_rdata |  csr_src;
      default: csr_wdata = csr_rdata & ~csr_src;
    endcase
  end
  wire csr_bad   = is_csr && (!x_csr_ok || (csr_wen && csr_num[11:10] == 2'b11));
  wire csr_do    = x_v && csr_wen && legal && !csr_bad && !x_hold && (csr_st == 2'd2);   // the write
  wire exc_ill   = !legal || csr_bad;
  wire amo_mis   = is_amo && legal && (op1[1:0] != 2'b00);   // atomics must be aligned
  wire x_exc     = irq_now || ((exc_ill || is_ebreak || is_ecall || amo_mis) && !x_ebrk_dbg);
  wire [3:0]      exc_cause = irq_now ? irq_cause_q : exc_ill ? CAUSE_ILLEGAL : is_ecall ? CAUSE_ECALL_M :
                              amo_mis ? (is_lr ? 4'd4 : 4'd6) : CAUSE_BREAKPOINT;
  wire [XLEN-1:0] exc_tval  = irq_now ? 32'd0 : exc_ill ? x_instr : is_ecall ? 32'd0 : amo_mis ? op1 : x_pc;
  wire x_kill    = x_exc || x_ebrk_dbg;
  wire x_commit  = x_go && !x_kill;
  // Trap state and counters are updated one cycle after the instruction left X. Nothing
  // can observe it: a trap flushes two slots, and CSR instructions wait (csr_st).
  logic            q_trap, q_int, q_mret, q_retire;
  logic [3:0]      q_cause, q_ev;
  logic [XLEN-1:0] q_pc, q_tval;
  always_ff @(posedge clk) begin
    q_trap   <= x_go && x_exc && !rst;
    q_int    <= irq_now;
    q_mret   <= x_commit && is_mret && !rst;
    // writing minstret suppresses the increment of the writing instruction itself
    q_retire <= x_commit && !(csr_wen && (csr_num == CSR_MINSTRET || csr_num == CSR_MINSTRETH)) && !rst;
    q_ev     <= {4{x_commit && !rst}} & {is_store, is_load, is_branch && br_taken, is_branch};
    q_cause  <= exc_cause; q_pc <= x_pc; q_tval <= exc_tval;
  end
  logic [XLEN-1:0] mtvec_val, mret_target;
  three_sipp_esr_csr #(
    .MISA_VAL((32'b01 << 30) | (1 << 0) /*A*/ | (1 << 2) /*C*/ | (1 << 8) /*I*/ |
              (1 << 12) /*M*/ | (1 << 23) /*X*/),
    .MIE_MASK(IRQ_EN ? 32'h0000_0888 : 32'h0)
  ) u_csr (
    .clk, .rst, .csr_addr(csr_num), .csr_rdata(csr_rnow),
    .csr_we(csr_do), .csr_wdata,
    .priv_o(), .fetch_m_o(), .data_m_o(), .mmwp_o(), .mml_o(), .pmpcfg_o(), .pmpaddr_o(), .tw_o(),
    .trap_set(q_trap), .trap_cause({1'b0, q_cause}), .trap_interrupt(q_int),
    .trap_epc(q_pc), .trap_tval(q_tval), .mret(q_mret),
    .retire({1'b0, q_retire}),
    .ev_branch(q_ev[0]), .ev_brtaken(q_ev[1]), .ev_load(q_ev[2]), .ev_store(q_ev[3]),
    .irq_timer(IRQ_EN && irq_timer), .irq_soft(IRQ_EN && irq_soft), .irq_ext(IRQ_EN && irq_ext),
    .mtvec_o(mtvec_val), .mepc_o(mret_target), .irq_req, .irq_cause);
  wire [XLEN-1:0] trap_target = {mtvec_val[XLEN-1:2], 2'b00};

  // ==========================================================================
  // X : redirect, applied from a register one cycle later
  // ==========================================================================
  wire rdr_d = x_go && (x_kill || is_mret || is_fencei || d_lpset || x_mispred);
  logic            dbg_resume;
  logic [XLEN-1:0] dpc;
  always_ff @(posedge clk) begin
    if (rst) rdr_q <= 1'b0;
    else     rdr_q <= rdr_d || dbg_resume;
    rdr_tgt_q <= dbg_resume ? dpc :
                 x_ebrk_dbg ? x_pc :
                 x_kill     ? trap_target :
                 is_mret    ? mret_target :
                 x_loop     ? {lp_start, 1'b0} :
                 x_taken    ? x_target : x_seq;
  end

  wire x_link  = (rd == 5'd1) || (rd == 5'd5);
  wire x_rlink = (rs1 == 5'd1) || (rs1 == 5'd5);
  assign ras_go     = x_go && is_cti;
  assign upd_en     = x_commit && is_cti;
  assign upd_cond   = is_branch;
  assign upd_taken  = x_taken;
  assign upd_call   = !is_branch && x_link;
  assign upd_ret    = is_jalr && x_rlink && !x_link;
  assign upd_target = x_target;

  // ==========================================================================
  // X : pointers and loop registers of the DSP instructions
  // ==========================================================================
  logic [XLEN-1:0] ptr [0:3];
  wire [1:0]       p_ix   = (opcode == OP_C3) ? funct7[4:3] : (funct3 == 3'd6) ? rd[1:0] : rs1[1:0];
  wire [XLEN-1:0]  p_addr = ptr[p_ix];
  wire [XLEN-1:0]  p_step = (opcode == OP_C3) ? 32'd4 : (funct3 == 3'd6) ? op1 : (funct3 == 3'd2) ? op2 :
                            funct3[2] ? imm_s : imm_i;
  logic [XLEN-1:0] x_state;
  always_comb unique case (rs2[2:0])
    3'd4:    x_state = {lp_start, 1'b0};
    3'd5:    x_state = {lp_last, 1'b0};
    3'd6:    x_state = lp_cnt;
    default: x_state = ptr[rs2[1:0]];
  endcase
  wire x_swr = x_commit && d_wr && rs2[3];
  always_ff @(posedge clk) begin
    if (rst) begin
      for (int i = 0; i < 4; i++) ptr[i] <= '0;
      lp_start <= '0; lp_last <= '0; lp_cnt <= '0; lp_more <= 1'b0; lp_some <= 1'b0;
    end else begin
      if (x_commit && d_ptr)        ptr[p_ix] <= p_addr + p_step;
      else if (x_swr && !rs2[2])    ptr[rs2[1:0]] <= op1;
      if (x_commit && d_loop) begin
        lp_start <= x_seq[XLEN-1:1]; lp_last <= x_pcrel[XLEN-1:1]; lp_cnt <= op1;
      end else if (x_swr && rs2[2]) begin
        if (rs2[1:0] == 2'd0) lp_start <= op1[XLEN-1:1];
        if (rs2[1:0] == 2'd1) lp_last  <= op1[XLEN-1:1];
        if (rs2[1:0] == 2'd2) lp_cnt   <= op1;
      end else if (x_commit && lp_here) lp_cnt <= lp_cnt - 32'd1;
      // current when the next instruction is in X: a write of lp_cnt flushes the pipeline
      lp_more <= (x_commit && lp_here) ? (lp_cnt > 32'd2) : (lp_cnt > 32'd1);
      lp_some <= (x_commit && lp_here) ? (lp_cnt > 32'd1) : (lp_cnt != 32'd0);
    end
  end

  // ==========================================================================
  // X : result, multiplier partial products
  // ==========================================================================
  logic [XLEN-1:0] x_res;
  logic            resv_valid;         // LR/SC reservation (single hart)
  logic [XLEN-1:2] resv_addr;
  wire             sc_ok = resv_valid && (resv_addr == op1[XLEN-1:2]);
  // the ALU result passes one level of selection only
  logic [XLEN-1:0] x_early;
  always_comb begin
    if      (is_lui)            x_early = imm_u;
    else if (is_auipc)          x_early = x_pcrel;
    else if (is_csr)            x_early = csr_rdata;
    else if (is_div)            x_early = div_result;
    else if (d_ptr)             x_early = p_addr;              // W needs the address
    else if (d_xrd)             x_early = x_state;
    else                        x_early = x_seq;               // JAL, JALR
  end
  wire x_is_alu = (opcode[6:0] == OP_OPIMM) || (opcode[6:0] == OP_OP && !is_div);
  wire x_is_ls  = (is_load || is_store || is_amo) && !d_ptr;                                 // W needs the address
  assign x_res = ({XLEN{x_is_alu}} & alu_y) | ({XLEN{x_is_ls}} & ls_addr) |
                 ({XLEN{!x_is_alu && !x_is_ls}} & x_early);

  wire               mul_sa = is_custom || funct3[1:0] == 2'b01 || funct3[1:0] == 2'b10;
  wire               mul_sb = is_custom || funct3[1:0] == 2'b01;
  wire signed [16:0] mul_ah = {mul_sa & op1[31], op1[31:16]};
  wire signed [16:0] mul_bh = {mul_sb & op2[31], op2[31:16]};
  wire signed [16:0] mul_al = {1'b0, op1[15:0]};
  wire signed [16:0] mul_bl = {1'b0, op2[15:0]};
  (* use_dsp = "yes" *) logic signed [33:0] mul_ll, mul_lh, mul_hl, mul_hh;
  always_ff @(posedge clk) if (!w_busy) begin
    mul_ll <= mul_al * mul_bl; mul_lh <= mul_al * mul_bh;
    mul_hl <= mul_ah * mul_bl; mul_hh <= mul_ah * mul_bh;
  end
  wire signed [34:0] mul_mid = mul_lh + mul_hl;
  wire        [63:0] mul_p   = {mul_hh[31:0], mul_ll[31:0]} + {{13{mul_mid[34]}}, mul_mid, 16'b0};

  // ==========================================================================
  // X/W register
  // ==========================================================================
  logic [XLEN-1:0] w_pc, w_instr, w_opa, w_opb;
  logic            w_late1, w_late2;
  logic            w_plain;                      // the result of X as it is
  logic            w_dspw;                       // the result comes from the DSP unit
  logic            w_load, w_mul, w_custom, w_mul_hi, w_unsigned;
  logic [1:0]      w_width;
  logic [2:0]      w_f3;
  ctl_t            w_ctl;
  logic            w_store, w_amo, w_lr, w_sc, w_sc_ok, w_rmw;
  logic [4:0]      w_amo_f5;
  logic            w_trap;
  wire x_slow = is_load || is_mul || (is_custom && !d_xrd) || is_amo;

  always_ff @(posedge clk) begin
    if (rst) begin
      w_valid <= 1'b0; w_we <= 1'b0; w_slow <= 1'b0;
      w_trap <= 1'b0;
    end else if (w_busy) begin
      // the instruction before leaves B: keep what the bypass delivers
      w_opa <= wa; w_opb <= wb; w_late1 <= 1'b0; w_late2 <= 1'b0;
    end else begin
      w_valid    <= x_commit || (x_go && x_exc && !irq_now);     // a trapping instruction is reported
      w_trap     <= x_exc;
      w_we       <= wr_rd && legal && (rd != 5'd0) && !x_kill;
      w_slow     <= x_slow;
      w_rd       <= rd;
      w_pc       <= x_pc;
      w_instr    <= x_instr;
      w_alu      <= x_res;
      w_opa      <= m1 ? w_alu : n1 ? b_res : rf_rd1;
      w_opb      <= m2 ? w_alu : n2 ? b_res : rf_rd2;
      w_late1    <= m1;
      w_late2    <= m2;
      w_f3       <= funct3;
      w_width    <= m_width;
      w_unsigned <= funct3[2] && !d_ptr;
      w_load     <= is_load;
      w_mul      <= is_mul;
      w_mul_hi   <= (funct3[1:0] != 2'b00);
      w_custom   <= is_custom && legal;
      w_dspw     <= is_custom && !d_ptr && !d_xrd;
      w_plain    <= !(is_load || is_mul || is_amo || (is_custom && !d_xrd));
      w_ctl      <= x_ctl;
      w_acc      <= legal && !x_kill && x_go && (x_ctl.a0_we || x_ctl.a1_we || x_ctl.swr);
      w_slow2    <= x_ctl.slow && !d_xrd;
      w_store    <= is_store && legal && !x_kill;
      w_amo      <= is_amo && legal && !x_kill;
      w_lr       <= is_lr;
      w_sc       <= is_sc;
      w_sc_ok    <= sc_ok;
      w_rmw      <= is_amo_rmw && legal && !x_kill;
      w_amo_f5   <= funct7[6:2];
    end
  end

  // Operands of units in W. The previous instruction's result, if it is one, is in B.
  wire [XLEN-1:0] wa = w_late1 ? b_val : w_opa;
  wire [XLEN-1:0] wb = w_late2 ? b_val : w_opb;

  // ==========================================================================
  // Data memory: X drives the address phase
  // ==========================================================================
  // W takes the bus over for further beats, with X held:
  //   crossing a word : beat 0 keeps word 0 and requests word 1, beat 1 completes
  //   AMO<op>         : beat 0 keeps the old word, beat 1 writes, beat 2 completes
  logic [1:0]      mbeat;
  logic [XLEN-1:0] w0_q;               // first word
  wire             w_cross = w_valid && (w_load || w_store) &&
                             ((w_width == 2'd2 && w_alu[1:0] != 2'b00) || (w_width == 2'd1 && w_alu[1:0] == 2'b11));
  wire             w_xb0   = w_cross && (mbeat == 2'd0);
  wire             w_rmwv  = w_valid && w_rmw;
  assign w_busy = w_xb0 || (w_rmwv && mbeat != 2'd2);
  always_ff @(posedge clk) begin
    if (rst) mbeat <= 2'd0;
    else     mbeat <= w_busy ? mbeat + 2'd1 : 2'd0;
    if (mbeat == 2'd0) w0_q <= dmem_rdata;
  end

  logic [XLEN-1:0] amo_res;
  always_comb unique case (w_amo_f5)
    5'b00000: amo_res = w0_q + w_opb;
    5'b00100: amo_res = w0_q ^ w_opb;
    5'b01100: amo_res = w0_q & w_opb;
    5'b01000: amo_res = w0_q | w_opb;
    5'b10000: amo_res = ($signed(w0_q) < $signed(w_opb)) ? w0_q : w_opb;
    5'b10100: amo_res = ($signed(w0_q) > $signed(w_opb)) ? w0_q : w_opb;
    5'b11000: amo_res = (w0_q < w_opb) ? w0_q : w_opb;
    5'b11100: amo_res = (w0_q > w_opb) ? w0_q : w_opb;
    default:  amo_res = w_opb;                                   // SWAP
  endcase

  wire x_mem_go = x_go && legal && !amo_mis && !irq_now;      // the only traps a memory access can take
  wire [3:0]  x_mask = is_amo ? 4'b1111 : (m_width == 2'd0) ? 4'b0001 :
                       (m_width == 2'd1) ? 4'b0011 : 4'b1111;
  wire [3:0]  w_mask = (w_width == 2'd1) ? 4'b0011 : 4'b1111;      // only halves and words cross
  wire [7:0]  w_be8  = {4'b0, w_mask} << w_alu[1:0];
  wire [63:0] w_st8  = {32'd0, w_opb} << {w_alu[1:0], 3'b000};
  wire [1:0]  x_off  = is_amo ? 2'b00 : d_ptr ? p_addr[1:0] : ls_off;

  assign dmem_addr  = w_busy ? {w_alu[XLEN-1:2] + (w_rmw ? 30'd0 : 30'd1), 2'b00} : {d_ptr ? p_addr[XLEN-1:2] : ls_addr[XLEN-1:2], 2'b00};
  assign dmem_re    = w_busy ? (w_xb0 && w_load) : (x_mem_go && (is_load || is_lr || is_amo_rmw));
  assign dmem_we    = w_busy ? ((w_xb0 && w_store) || (w_rmw && mbeat == 2'd1))
                             : (x_mem_go && (is_store || (is_sc && sc_ok)));
  assign dmem_be    = w_busy ? (w_rmw ? 4'b1111 : w_be8[7:4]) : (x_mask << x_off);
  assign dmem_wdata = w_busy ? (w_rmw ? amo_res : w_st8[63:32]) : (op2 << {x_off, 3'b000});

  // Any store, SC or AMO clears the reservation.
  always_ff @(posedge clk) begin
    if (rst) resv_valid <= 1'b0;
    else if (x_mem_go && (is_store || is_amo)) resv_valid <= is_lr;
    if (x_mem_go && is_lr) resv_addr <= op1[XLEN-1:2];
  end

  wire [63:0] ld_64 = (mbeat[0] ? {dmem_rdata, w0_q} : {32'd0, dmem_rdata}) >> {w_alu[1:0], 3'b000};
  wire [31:0] ld_sh = ld_64[31:0];
  wire [XLEN-1:0] ld_val = (w_width == 2'd0) ? {{24{!w_unsigned & ld_sh[7]}},  ld_sh[7:0]} :
                           (w_width == 2'd1) ? {{16{!w_unsigned & ld_sh[15]}}, ld_sh[15:0]} : ld_sh;

  // ==========================================================================
  // W, B : DSP unit
  // ==========================================================================
  logic [XLEN-1:0] dsp_w, dsp_b;
  logic            dsp_flag;
  qdsp_dsp u_dsp (.clk, .rst, .c(w_ctl), .go(w_done && w_custom && !w_trap),
    .rs2f(w_instr[24:20]), .k(w_instr[25]), .sh5(w_instr[29]), .packs(w_f3[1:0]),
    .a(wa), .b(wb), .p64(mul_p), .w_res(dsp_w), .b_res(dsp_b), .flag(dsp_flag));
  always_ff @(posedge clk) b_slow <= w_slow2 && !rst;
  assign b_res = b_slow ? dsp_b : b_val;

  // ==========================================================================
  // W : writeback and retirement
  // ==========================================================================
  wire [XLEN-1:0] amo_val = w_lr ? dmem_rdata : w_sc ? {31'd0, !w_sc_ok} : w0_q;
  assign w_val = ({XLEN{w_load}} & ld_val) | ({XLEN{w_mul}} & (w_mul_hi ? mul_p[63:32] : mul_p[31:0])) |
                 ({XLEN{w_amo}} & amo_val) | ({XLEN{w_dspw}} & dsp_w) | ({XLEN{w_plain}} & w_alu);
  wire w_done = w_valid && !w_busy;

  logic [XLEN-1:0] b_pc, b_instr;
  always_ff @(posedge clk) begin
    if (rst) begin
      b_valid <= 1'b0; b_we <= 1'b0;
    end else begin
      b_valid <= w_done;
      b_we    <= w_we;
    end
    b_rd <= w_rd; b_val <= w_val; b_pc <= w_pc; b_instr <= w_instr;
  end

  logic            dbg_gpr_we;
  logic [4:0]      dbg_gpr_no;
  logic [XLEN-1:0] dbg_gpr_wd;
  assign rf_ra1 = dbg_mode ? dbg_gpr_no : rs1;
  assign rf_we  = dbg_gpr_we || b_wr;
  assign rf_wa  = dbg_gpr_we ? dbg_gpr_no : b_rd;
  assign rf_wd  = dbg_gpr_we ? dbg_gpr_wd : b_res;
  assign retire_valid  = b_valid;
  assign retire_pc     = b_pc;
  assign retire_instr  = b_instr;
  assign retire_rd_we  = b_wr;
  assign retire_rd     = b_rd;
  assign retire_rd_val = b_res;

`ifdef RISCV_DEBUG
  // ==========================================================================
  // Debug. A halt request (or an EBREAK) stops instruction issue; everything already
  // issued completes; then the core parks with dpc = the next instruction. No
  // instruction is dropped or executed twice.
  // ==========================================================================
  logic ebrk_pend;
  assign dbg_halted = dbg_mode;
  assign dbg_dpc    = dpc;
  assign dbg_freeze = dbg_mode || dbg_haltreq || ebrk_pend;
  wire   dbg_enter  = !dbg_mode && dbg_freeze && !fx_valid && !w_valid && !b_valid && !rdr_q;
  assign x_ebrk_dbg = is_ebreak && legal && !irq_now;
  assign dbg_resume = dbg_mode && dbg_resumereq;
  assign dbg_gpr_we = dbg_mode && dbg_ar_valid && dbg_ar_write;
  assign dbg_gpr_no = dbg_ar_regno;
  assign dbg_gpr_wd = dbg_ar_wdata;
  assign dbg_ar_rdata = rf_rd1;
  always_ff @(posedge clk) begin
    if (rst) begin
      dbg_mode <= 1'b0; ebrk_pend <= 1'b0; dpc <= '0;
    end else begin
      if (x_go && x_ebrk_dbg) ebrk_pend <= 1'b1;
      if (dbg_enter) begin dbg_mode <= 1'b1; ebrk_pend <= 1'b0; dpc <= f_pc; end
      if (dbg_resume) dbg_mode <= 1'b0;
    end
  end
`else
  assign dbg_mode = 1'b0; assign dbg_freeze = 1'b0; assign dbg_resume = 1'b0; assign dpc = '0;
  assign x_ebrk_dbg = 1'b0;
  assign dbg_gpr_we = 1'b0; assign dbg_gpr_no = 5'd0; assign dbg_gpr_wd = '0;
`endif

`ifdef RISCV_FORMAL
  // ==========================================================================
  // RVFI: one instruction per retirement, all fields describe the instruction in B.
  // Registers an instruction does not read are reported as x0. Accesses that cross a
  // word report their first word; atomics report no memory access (both are limits of
  // this trace, not of the core).
  // ==========================================================================
  logic [63:0]     order_q;
  logic [4:0]      w_rs1a, w_rs2a;
  logic [XLEN-1:0] w_pcn;
  // state reads and pointer accesses with an immediate step name no source register
  wire             x_nord = is_custom && (opcode == OP_C1 && (d_sel || funct3 == 3'd2)) || (opcode == OP_C2 && !uses1 && !uses2);
  wire             x_rd1 = (uses1 || is_custom) && legal && !x_nord, x_rd2 = (uses2 || is_custom) && legal && !x_nord && !(opcode == OP_AMO && is_lr);
  always_ff @(posedge clk) begin
    if (rst) order_q <= 64'd0;
    else if (b_valid) order_q <= order_q + 64'd1;
    if (!w_busy) begin
      w_rs1a <= x_rd1 ? rs1 : 5'd0;
      w_rs2a <= x_rd2 ? rs2 : 5'd0;
      w_pcn  <= x_kill ? trap_target : is_mret ? mret_target : x_loop ? {lp_start, 1'b0} : x_taken ? x_target : x_seq;
    end
  end
  wire [3:0] w_lane = ((w_width == 2'd0) ? 4'b0001 : (w_width == 2'd1) ? 4'b0011 : 4'b1111) << w_alu[1:0];
  logic [4:0]      b_rs1a, b_rs2a;
  logic [XLEN-1:0] b_rs1v, b_rs2v, b_pcn, b_maddr, b_mrd, b_mwd;
  logic [3:0]      b_rm, b_wm;
  logic            b_trap;
  always_ff @(posedge clk) begin
    b_rs1a <= w_rs1a; b_rs1v <= (w_rs1a == 5'd0) ? '0 : wa;
    b_rs2a <= w_rs2a; b_rs2v <= (w_rs2a == 5'd0) ? '0 : wb;
    b_pcn  <= w_pcn;  b_maddr <= {w_alu[XLEN-1:2], 2'b00};
    b_rm   <= (w_load && !w_trap) ? w_lane : 4'd0;
    b_wm   <= w_store ? w_lane : 4'd0;
    b_mrd  <= (mbeat == 2'd0) ? dmem_rdata : w0_q;
    b_mwd  <= (w_opb & ((w_width == 2'd0) ? 32'h0000_00FF : (w_width == 2'd1) ? 32'h0000_FFFF
                                                          : 32'hFFFF_FFFF)) << {w_alu[1:0], 3'b000};
    b_trap <= w_trap;
  end
  assign rvfi_valid     = b_valid;
  assign rvfi_order     = order_q;
  assign rvfi_insn      = b_instr;
  assign rvfi_trap      = b_trap;
  assign rvfi_halt      = 1'b0;
  logic f_int;                         // an interrupt was taken: the next one starts the handler
  always_ff @(posedge clk) f_int <= !rst && (q_int && q_trap ? 1'b1 : b_valid ? 1'b0 : f_int);
  assign rvfi_intr      = f_int && b_valid;
  assign rvfi_mode      = 2'b11;
  assign rvfi_ixl       = 2'b01;
  assign rvfi_rs1_addr  = b_rs1a;
  assign rvfi_rs2_addr  = b_rs2a;
  assign rvfi_rs1_rdata = b_rs1v;
  assign rvfi_rs2_rdata = b_rs2v;
  assign rvfi_rd_addr   = b_we ? b_rd  : 5'd0;
  assign rvfi_rd_wdata  = b_we ? b_res : 32'd0;
  assign rvfi_pc_rdata  = b_pc;
  assign rvfi_pc_wdata  = b_pcn;
  assign rvfi_mem_addr  = b_maddr;
  assign rvfi_mem_rmask = b_rm;
  assign rvfi_mem_wmask = b_wm;
  assign rvfi_mem_rdata = b_mrd;
  assign rvfi_mem_wdata = b_mwd;
`endif
endmodule

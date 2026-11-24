// ============================================================================
// naada_core.sv — "Naada" DSP-class RV32IM core (DISTINCT implementation).
//
// This is an ORIGINAL, from-scratch core for the OR5 family. It does NOT
// instantiate three_sipp_esr_core; it has its own fetch/decode/execute/writeback
// datapath. Only the STATELESS shared math leaf cells are reused:
//   three_sipp_esr_alu, three_sipp_esr_muldiv, three_sipp_esr_regfile, three_sipp_esr_immgen.
//
// Microarchitecture (3 lines):
//   * Two-phase in-order pipeline: IF stage latches PC+instr; a single combined
//     DECODE/EXECUTE/MEM/WB stage does everything else in one cycle. Multi-cycle
//     RV32M ops stall the pipe via a `busy` handshake to three_sipp_esr_muldiv; loads
//     use a 1-cycle memory-wait FSM so synchronous DMEM read data settles.
//   * Register writeback is combinational into three_sipp_esr_regfile (WRITE_FIRST=0),
//     avoiding read->write->read loops the multi-cycle style would otherwise form.
//   * A DEDICATED architectural DSP datapath: a signed 32-bit accumulator `dsp_acc`
//     plus a sticky saturation flag, driven by REAL in-pipeline custom-0 (0x0B)
//     instructions decoded and executed inside THIS core — not an MMIO block.
//
// Custom-0 DSP ISA (opcode 0x0B, funct3 selects the op):
//   funct3=0x0 QMAC  rd, rs1, rs2 : dsp_acc += rs1*rs2 (signed 32x32->64), the
//                                    64-bit running sum is CLAMPED to INT32 range
//                                    (saturating MAC). rd <- new dsp_acc.
//   funct3=0x1 QRDACC rd          : rd <- dsp_acc (read accumulator).
//   funct3=0x2 QCLR   (rd ignored): dsp_acc <- 0, sat flag <- 0.
//   funct3=0x3 PADD16 rd, rs1, rs2: packed dual-16 SIMD signed add with per-lane
//                                    saturation to INT16 range; hi/lo halfwords
//                                    added independently and clamped. rd <- result.
//   funct3=0x4 QRDSAT rd          : rd <- {31'b0, sat_flag} (read sticky sat flag).
//   funct3=0x5 QSETACC rd, rs1    : dsp_acc <- rs1, sat flag <- 0 (seed accumulator).
//   funct3=0x6 CMULR  rd, rs1, rs2: complex-multiply REAL part. rs1={b:hi16,a:lo16}
//                                    rs2={d:hi16,c:lo16} interpreted as two signed
//                                    16-bit complex operands (a+bi)*(c+di). Computes
//                                    rd <- (a*c - b*d) as a full 32-bit signed result
//                                    (16x16 products, exact — fits INT32, no clamp).
//   funct3=0x7 CMULI  rd, rs1, rs2: complex-multiply IMAG part. rd <- (a*d + b*c),
//                                    exact 32-bit signed. Together CMULR/CMULI form
//                                    the twiddle-factor multiply at the heart of an
//                                    FFT radix-2 butterfly / any complex-MAC kernel.
//
// Custom-1 DSP ISA (opcode 0x2B, funct3 selects the op):
//   funct3=0x0 ACS   rd, rs1, rs2: Viterbi Add-Compare-Select butterfly.
//                                   rs1={pm1:hi16, pm0:lo16}  rs2={bm1:hi16, bm0:lo16}
//                                   are two UNSIGNED-16 path metrics + two UNSIGNED-16
//                                   branch metrics. Computes the two candidate path
//                                   metrics c0=pm0+bm0, c1=pm1+bm1 (17-bit adds,
//                                   clamped to the 16-bit unsigned max 0xFFFF so the
//                                   trellis metric never wraps), selects the SMALLER
//                                   (survivor), and returns
//                                     rd = {15'b0, survivor_bit, min16[15:0]}
//                                   where survivor_bit (rd[16]) is 0 if c0<=c1 (upper
//                                   predecessor / bit0) else 1. On a tie c0 wins
//                                   (survivor 0), the conventional ACS tie-break. This
//                                   is the inner loop of a Viterbi convolutional
//                                   decoder: one ACS per trellis state per step.
// ============================================================================
`include "three_sipp_esr_pkg.sv"

module naada_core
  import three_sipp_esr_pkg::*;
#(
  // Reset vector. The product SoC (rtl/naada_soc.sv) boots from IMEM 0 and
  // leaves this at 0; the ISA-test SoC (isa/naada_isa_soc.sv) sets it to the
  // 0x8000_0000 base the official riscv-tests link at.
  parameter logic [XLEN-1:0] RESET_PC = 32'h0000_0000
)(
  input  logic              clk,
  input  logic              rst,
  // instruction memory (async read)
  output logic [XLEN-1:0]   imem_addr,
  input  logic [XLEN-1:0]   imem_rdata,
  // data memory
  output logic [XLEN-1:0]   dmem_addr,
  output logic              dmem_re,
  output logic              dmem_we,
  output logic [3:0]        dmem_be,
  output logic [XLEN-1:0]   dmem_wdata,
  input  logic [XLEN-1:0]   dmem_rdata,
  // retire trace (for tb visibility / parity with family)
  output logic              retire_valid,
  output logic [XLEN-1:0]   retire_pc,
  output logic [XLEN-1:0]   retire_instr,
  output logic              retire_rd_we,
  output logic [4:0]        retire_rd,
  output logic [XLEN-1:0]   retire_rd_val
`ifdef RISCV_DEBUG
  ,
  // ---- RISC-V Debug Module interface (minimal-but-real) ---------------------
  // Guarded by RISCV_DEBUG so the compliance/SoC build (which neither defines
  // RISCV_DEBUG nor connects these ports) is byte-identical to the core without
  // debug. A direct DMI-style abstract-command interface: halt/resume plus
  // single-cycle abstract GPR read/write while halted.
  input  logic              dbg_haltreq,    // request the hart to halt
  input  logic              dbg_resumereq,  // request the hart to resume
  output logic              dbg_halted,     // hart is in debug mode (parked)
  // Abstract command: while halted, pulse dbg_ar_valid for one cycle to READ
  // (dbg_ar_write=0) or WRITE (dbg_ar_write=1) GPR dbg_ar_regno. Read data is
  // available combinationally on dbg_ar_rdata; the access completes in-cycle.
  input  logic              dbg_ar_valid,   // abstract-command strobe
  input  logic              dbg_ar_write,   // 1=write GPR, 0=read GPR
  input  logic [4:0]        dbg_ar_regno,   // GPR number x0..x31
  input  logic [XLEN-1:0]   dbg_ar_wdata,   // write data (dbg_ar_write=1)
  output logic [XLEN-1:0]   dbg_ar_rdata,   // read data  (dbg_ar_write=0)
  output logic [XLEN-1:0]   dbg_dpc         // saved debug PC (for tb visibility)
`endif
`ifdef RISCV_FORMAL
  ,
  // ---- RVFI (RISC-V Formal Interface) : one channel, retire-aligned ---------
  // Guarded by RISCV_FORMAL so the compliance/SoC build (which does not connect
  // these ports) is byte-identical to the pre-RVFI core.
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
  // ---- custom-0 DSP opcode & funct3 selects --------------------------------
  localparam logic [6:0] OP_CUSTOM0 = 7'b0001011;   // 0x0B
  localparam logic [2:0] F3_QMAC    = 3'h0;
  localparam logic [2:0] F3_QRDACC  = 3'h1;
  localparam logic [2:0] F3_QCLR    = 3'h2;
  localparam logic [2:0] F3_PADD16  = 3'h3;
  localparam logic [2:0] F3_QRDSAT  = 3'h4;
  localparam logic [2:0] F3_QSETACC = 3'h5;
  localparam logic [2:0] F3_CMULR   = 3'h6;
  localparam logic [2:0] F3_CMULI   = 3'h7;

  // ---- custom-1 DSP opcode & funct3 selects (Viterbi ACS) ------------------
  localparam logic [6:0] OP_CUSTOM1 = 7'b0101011;   // 0x2B
  localparam logic [2:0] F3_ACS     = 3'h0;         // Add-Compare-Select butterfly

  localparam logic signed [31:0] S32_MAX = 32'sh7FFF_FFFF;
  localparam logic signed [31:0] S32_MIN = 32'sh8000_0000;
  localparam logic signed [15:0] S16_MAX = 16'sh7FFF;
  localparam logic signed [15:0] S16_MIN = 16'sh8000;

  // ==========================================================================
  // Stage 1 — Instruction Fetch  (RV32C: 16-bit compressed + straddling 32-bit)
  // ==========================================================================
  // The PC is halfword (2-byte) granular. imem is word-addressed (the SoC drops
  // the low 2 bits when indexing), so the word at PC always contains the low
  // halfword of the instruction; a 32-bit instr whose PC has bit[1]=1 straddles
  // into the NEXT word and needs a second fetch beat (`straddle`).
  logic [XLEN-1:0] pc;         // architectural PC of the instruction in EX (2-byte granular)
  logic [XLEN-1:0] instr;      // fully-expanded 32-bit instruction word
  logic            straddle;   // registered: mid 2-beat fetch of a straddling 32b instr
  logic [15:0]     strad_lo;   // low halfword captured on the straddle's 1st beat

  // On the straddle beat, fetch the next word (aligned PC + 4); else the PC word.
  assign imem_addr = straddle ? ({pc[XLEN-1:2], 2'b00} + 32'd4) : pc;

  // Halfword at PC: low or high half of the fetched word.
  wire [15:0] fetch_half = pc[1] ? imem_rdata[31:16] : imem_rdata[15:0];
  wire [31:0] c_instr32;
  wire        c_is_comp, c_illegal;
  three_sipp_esr_rvc u_rvc (.instr16(fetch_half), .instr32(c_instr32),
                     .is_compressed(c_is_comp), .decomp_illegal(c_illegal));

  // A full (uncompressed) 32-bit instr at an odd halfword straddles two words.
  wire need_straddle = !c_is_comp && pc[1] && !straddle;

  // Assembled instruction: straddle joins {high-half-of-next-word, captured-low};
  // compressed expands via the RVC leaf cell; else it is the raw fetched word.
  assign instr = straddle  ? {imem_rdata[15:0], strad_lo}
               : c_is_comp ? c_instr32
                           : imem_rdata;
  // instruction length in bytes: 2 for compressed, 4 otherwise.
  wire [2:0] instr_len = (straddle || !c_is_comp) ? 3'd4 : 3'd2;

  // ---- field extraction ----------------------------------------------------
  wire [6:0] opcode = instr[6:0];
  wire [4:0] rd     = instr[11:7];
  wire [2:0] funct3 = instr[14:12];
  wire [4:0] rs1_a  = instr[19:15];
  wire [4:0] rs2_a  = instr[24:20];
  wire [6:0] funct7 = instr[31:25];

  // ---- immediates (shared leaf cell) ---------------------------------------
  wire [XLEN-1:0] imm_i, imm_s, imm_b, imm_u, imm_j;
  three_sipp_esr_immgen u_imm (
    .instr(instr), .imm_i(imm_i), .imm_s(imm_s),
    .imm_b(imm_b), .imm_u(imm_u), .imm_j(imm_j)
  );

  // ---- register file (combinational writeback => WRITE_FIRST=0) -------------
  logic [XLEN-1:0] rf_wd;
  logic            rf_we;
  logic [XLEN-1:0] rs1_v, rs2_v;
`ifdef RISCV_DEBUG
  // Debug abstract GPR access hijacks read-port-1 and the single write port
  // while the hart is halted (the pipeline is frozen, so no functional read/
  // write is in flight). rd1 then returns the abstract-read GPR; a debug write
  // drives the regfile's one write port. All muxes collapse to the plain
  // functional connections when !dbg_mode, and vanish entirely when RISCV_DEBUG
  // is undefined — keeping the compliance build byte-identical.
  logic            dbg_mode;                       // parked-in-debug state
  logic [XLEN-1:0] dpc_r;                           // saved debug PC (dpc CSR)
  logic [2:0]      dcsr_cause;                      // dcsr.cause (3=haltreq,1=ebreak)
  assign           dbg_halted = dbg_mode;
  assign           dbg_dpc    = dpc_r;
  wire             dbg_ar_wr  = dbg_mode && dbg_ar_valid &&  dbg_ar_write;
  wire [4:0]       rf_ra1_mux = dbg_mode ? dbg_ar_regno : rs1_a;
  wire             rf_we_mux  = dbg_mode ? dbg_ar_wr    : rf_we;
  wire [4:0]       rf_wa_mux  = dbg_mode ? dbg_ar_regno : rd;
  wire [XLEN-1:0]  rf_wd_mux  = dbg_mode ? dbg_ar_wdata : rf_wd;
  three_sipp_esr_regfile #(.WRITE_FIRST(0)) u_rf (
    .clk(clk), .ra1(rf_ra1_mux), .ra2(rs2_a), .rd1(rs1_v), .rd2(rs2_v),
    .we(rf_we_mux), .wa(rf_wa_mux), .wd(rf_wd_mux)
  );
  // Abstract read data = whatever rd1 returns for the addressed GPR (async).
  assign dbg_ar_rdata = rs1_v;
`else
  three_sipp_esr_regfile #(.WRITE_FIRST(0)) u_rf (
    .clk(clk), .ra1(rs1_a), .ra2(rs2_a), .rd1(rs1_v), .rd2(rs2_v),
    .we(rf_we), .wa(rd), .wd(rf_wd)
  );
`endif

  // ==========================================================================
  // Decode: control signals
  // ==========================================================================
  wire is_lui    = (opcode == OP_LUI);
  wire is_auipc  = (opcode == OP_AUIPC);
  wire is_jal    = (opcode == OP_JAL);
  wire is_jalr   = (opcode == OP_JALR);
  wire is_branch = (opcode == OP_BRANCH);
  wire is_load   = (opcode == OP_LOAD);
  wire is_store  = (opcode == OP_STORE);
  wire is_opimm  = (opcode == OP_OPIMM);
  wire is_op     = (opcode == OP_OP);
  wire is_system = (opcode == OP_SYSTEM);
  wire is_fence  = (opcode == OP_FENCE);
  wire is_custom = (opcode == OP_CUSTOM0);
  wire is_custom1 = (opcode == OP_CUSTOM1);

  // RV32M: OP with funct7 == 0000001
  wire is_muldiv = is_op && (funct7 == 7'b0000001);

`ifdef RISCV_DEBUG
  // EBREAK = SYSTEM opcode with funct12=0x000, rd=rs1=0, funct3=0.
  wire is_ebreak = is_system && (funct3 == 3'b000) && (instr[31:20] == 12'h001)
                              && (rd == 5'd0) && (rs1_a == 5'd0);
`endif

  // ---- RV32A atomics (opcode 0101111, funct3=010 word) ---------------------
  // funct5 = instr[31:27] selects the op. Address is rs1 (no immediate); rs2 is
  // the operand. LR arms a reservation; SC stores iff the reservation matches.
  localparam logic [6:0] OP_AMO = 7'b0101111;
  wire        is_amo     = (opcode == OP_AMO) && (funct3 == 3'b010);
  wire [4:0]  amo_f5     = instr[31:27];
  wire        is_lr      = is_amo && (amo_f5 == 5'b00010);   // LR.W (rs2 must be 0)
  wire        is_sc      = is_amo && (amo_f5 == 5'b00011);   // SC.W
  wire        is_amo_rmw = is_amo && !is_lr && !is_sc;        // AMO<op>.W

  // ---- ALU operand & op selection ------------------------------------------
  alu_op_e alu_op;
  always_comb begin
    alu_op = ALU_ADD;
    if (is_op && !is_muldiv) begin
      unique case (funct3)
        3'b000: begin if (funct7[5]) alu_op = ALU_SUB; else alu_op = ALU_ADD; end
        3'b001: alu_op = ALU_SLL;
        3'b010: alu_op = ALU_SLT;
        3'b011: alu_op = ALU_SLTU;
        3'b100: alu_op = ALU_XOR;
        3'b101: begin if (funct7[5]) alu_op = ALU_SRA; else alu_op = ALU_SRL; end
        3'b110: alu_op = ALU_OR;
        3'b111: alu_op = ALU_AND;
      endcase
    end else if (is_opimm) begin
      unique case (funct3)
        3'b000: alu_op = ALU_ADD;
        3'b001: alu_op = ALU_SLL;
        3'b010: alu_op = ALU_SLT;
        3'b011: alu_op = ALU_SLTU;
        3'b100: alu_op = ALU_XOR;
        3'b101: begin if (funct7[5]) alu_op = ALU_SRA; else alu_op = ALU_SRL; end
        3'b110: alu_op = ALU_OR;
        3'b111: alu_op = ALU_AND;
      endcase
    end else if (is_lui) begin
      alu_op = ALU_PASS_B;
    end else begin
      alu_op = ALU_ADD;   // AUIPC / loads / stores / JAL(R) address math
    end
  end

  // operand A: rs1, or PC for AUIPC/JAL, or 0 for LUI
  logic [XLEN-1:0] op_a;
  always_comb begin
    if (is_lui)                       op_a = 32'd0;
    else if (is_auipc || is_jal)      op_a = pc;
    else                              op_a = rs1_v;
  end

  // operand B: immediate or rs2
  logic [XLEN-1:0] op_b;
  always_comb begin
    if (is_op)                        op_b = rs2_v;      // R-type (incl. muldiv but muldiv path bypasses ALU)
    else if (is_opimm)                op_b = imm_i;
    else if (is_lui || is_auipc)      op_b = imm_u;
    else if (is_load)                 op_b = imm_i;
    else if (is_store)                op_b = imm_s;
    else                              op_b = 32'd0;
  end

  // ---- ALU (shared leaf cell) ----------------------------------------------
  wire [XLEN-1:0] alu_y;
  three_sipp_esr_alu u_alu (.op(alu_op), .a(op_a), .b(op_b), .y(alu_y));

  // ==========================================================================
  // RV32M multi-cycle unit (shared leaf cell) + handshake FSM
  // ==========================================================================
  md_op_e md_op;
  always_comb begin
    unique case (funct3)
      3'b000: md_op = MD_MUL;
      3'b001: md_op = MD_MULH;
      3'b010: md_op = MD_MULHSU;
      3'b011: md_op = MD_MULHU;
      3'b100: md_op = MD_DIV;
      3'b101: md_op = MD_DIVU;
      3'b110: md_op = MD_REM;
      default: md_op = MD_REMU;
    endcase
  end

  logic md_start;
  logic md_busy, md_done;
  logic [XLEN-1:0] md_result;
  three_sipp_esr_muldiv u_md (
    .clk(clk), .rst(rst), .start(md_start), .op(md_op),
    .a(rs1_v), .b(rs2_v), .busy(md_busy), .done(md_done), .result(md_result)
  );

  // md sequencing: fire once, hold result until consumed
  logic            md_inflight;   // a muldiv is in progress for the current instr
  logic            md_have;       // result captured, ready to writeback
  logic [XLEN-1:0] md_val;

  // ==========================================================================
  // Load/store path — unified shift recipe with HARDWARE misaligned 2-beat.
  // ==========================================================================
  // A misaligned data access crosses a 32-bit word boundary and must be split
  // into two aligned beats over two cycles: beat0 touches the low word at the
  // aligned base, beat2 touches the high word at base+4. The pipeline freezes
  // for the extra beat via mem_beat_stall (see advance logic below).
  wire [XLEN-1:0] mem_addr = alu_y;         // base + imm (add)
  wire [1:0]      mem_off  = mem_addr[1:0];  // byte offset within the word
  logic           ld_wait;                   // high while waiting for load data

  // width: 0=byte, 1=half, 2=word (LW/SW); derived from funct3 low bits.
  wire [1:0] mem_width = (funct3[1:0] == 2'b00) ? 2'd0 :   // LB/LBU/SB
                         (funct3[1:0] == 2'b01) ? 2'd1 :   // LH/LHU/SH
                                                  2'd2;    // LW/SW
  wire mem_unsigned = funct3[2];              // LBU/LHU

  // A misaligned (word-crossing) access: word at off!=0, or half at off==3.
  wire mem_mis = (is_load || is_store) &&
                 ((mem_width == 2'd2 && mem_off != 2'b00) ||
                  (mem_width == 2'd1 && mem_off == 2'b11));

  // beat2: registered — high on the cycle driving the 2nd (high-word) beat.
  logic            beat2;
  logic [31:0]     ld_w0;   // captured low word of a misaligned load / AMO old word

  // ---- AMO reservation + RMW sequencing ------------------------------------
  // AMO<op>.W is a 2-beat read-modify-write: beat0 (frozen) loads the word into
  // ld_w0, beat2 writes op(ld_w0, rs2). LR is a 1-beat load that arms the
  // reservation; SC stores rs2 iff the reservation still matches.
  logic            resv_valid;
  logic [XLEN-1:0] resv_addr;
  wire [XLEN-1:0]  amo_addr_al = {rs1_v[XLEN-1:2], 2'b00};       // word-aligned rs1
  wire             sc_ok       = resv_valid && (resv_addr == amo_addr_al);
  wire             amo_rmw_b1  = is_amo_rmw && !beat2;           // load (frozen) beat
  wire             amo_rmw_b2  = is_amo_rmw && beat2;            // store beat
  wire             amo_do_load = is_lr || amo_rmw_b1;
  wire             amo_do_store= (is_sc && sc_ok) || amo_rmw_b2;

  // AMO<op> combinational result op(old_word, rs2), written back on the store beat.
  logic [XLEN-1:0] amo_res;
  always_comb unique case (amo_f5)
    5'b00001: amo_res = rs2_v;                                              // SWAP
    5'b00000: amo_res = ld_w0 + rs2_v;                                      // ADD
    5'b00100: amo_res = ld_w0 ^ rs2_v;                                      // XOR
    5'b01100: amo_res = ld_w0 & rs2_v;                                      // AND
    5'b01000: amo_res = ld_w0 | rs2_v;                                      // OR
    5'b10000: amo_res = ($signed(ld_w0) < $signed(rs2_v)) ? ld_w0 : rs2_v; // MIN
    5'b10100: amo_res = ($signed(ld_w0) > $signed(rs2_v)) ? ld_w0 : rs2_v; // MAX
    5'b11000: amo_res = (ld_w0 < rs2_v) ? ld_w0 : rs2_v;                    // MINU
    5'b11100: amo_res = (ld_w0 > rs2_v) ? ld_w0 : rs2_v;                    // MAXU
    default:  amo_res = rs2_v;
  endcase

  // Aligned base word address; +4 on the 2nd beat. AMO uses word-aligned rs1.
  assign dmem_addr = is_amo
                       ? amo_addr_al
                       : (is_load || is_store)
                         ? ({mem_addr[XLEN-1:2], 2'b00} + (beat2 ? 32'd4 : 32'd0))
                         : 32'd0;

  // ---- store: place the value in an 8-byte window at the byte offset --------
  wire [31:0] st_raw = (mem_width == 2'd0) ? {24'b0, rs2_v[7:0]}  :
                       (mem_width == 2'd1) ? {16'b0, rs2_v[15:0]} :
                                             rs2_v;
  wire [63:0] st_win = {32'b0, st_raw} << {mem_off, 3'b000};
  wire [7:0]  be_win = (((mem_width == 2'd0) ? 8'h01 :
                         (mem_width == 2'd1) ? 8'h03 : 8'h0F)) << mem_off;

  assign dmem_wdata = amo_rmw_b2         ? amo_res            // AMO<op>: op(old,rs2)
                    : (is_amo && is_sc)  ? rs2_v              // SC: store rs2
                    : beat2 ? st_win[63:32] : st_win[31:0];
  assign dmem_be    = is_amo
                        ? 4'b1111                             // AMO/LR/SC are full-word
                        : (is_store)
                          ? (beat2 ? be_win[7:4] : be_win[3:0])
                          : 4'b0000;

  // ---- load assembly: {word1,word0} >> off*8, then width-extract ------------
  wire [63:0] ld_comb = beat2 ? {dmem_rdata, ld_w0} : {32'b0, dmem_rdata};
  wire [63:0] ld_sh   = ld_comb >> {mem_off, 3'b000};
  wire [7:0]  lb_byte = ld_sh[7:0];
  wire [15:0] lh_half = ld_sh[15:0];
  logic [XLEN-1:0] ld_data;
  always_comb begin
    unique case (mem_width)
      2'd0:    ld_data = mem_unsigned ? {24'b0, lb_byte}
                                      : {{24{lb_byte[7]}}, lb_byte};
      2'd1:    ld_data = mem_unsigned ? {16'b0, lh_half}
                                      : {{16{lh_half[15]}}, lh_half};
      default: ld_data = ld_sh[31:0];
    endcase
  end

  // ==========================================================================
  // DSP datapath — architectural accumulator + sticky saturation flag
  // ==========================================================================
  logic signed [31:0] dsp_acc;
  logic               dsp_sat;

  // QMAC: dsp_acc += rs1*rs2, clamp 64-bit sum to INT32
  wire signed [63:0] mac_prod = $signed(rs1_v) * $signed(rs2_v);
  wire signed [63:0] mac_sum  = $signed({{32{dsp_acc[31]}}, dsp_acc}) + mac_prod;
  wire               mac_ovf_hi = mac_sum > $signed(64'sh0000_0000_7FFF_FFFF);
  wire               mac_ovf_lo = mac_sum < $signed(64'shFFFF_FFFF_8000_0000);
  wire signed [31:0] mac_next   = mac_ovf_hi ? S32_MAX :
                                  mac_ovf_lo ? S32_MIN : mac_sum[31:0];
  wire               mac_clamped = mac_ovf_hi | mac_ovf_lo;

  // PADD16: packed dual-16 signed add with per-lane saturation.
  // Each 17-bit signed lane sum is clamped to INT16; a clamp asserts the flag.
  wire signed [16:0] lane_lo_sum = $signed({rs1_v[15],  rs1_v[15:0]})  +
                                   $signed({rs2_v[15],  rs2_v[15:0]});
  wire signed [16:0] lane_hi_sum = $signed({rs1_v[31],  rs1_v[31:16]}) +
                                   $signed({rs2_v[31],  rs2_v[31:16]});
  wire lane_lo_hi = lane_lo_sum > $signed(17'sd32767);
  wire lane_lo_lo = lane_lo_sum < $signed(-17'sd32768);
  wire lane_hi_hi = lane_hi_sum > $signed(17'sd32767);
  wire lane_hi_lo = lane_hi_sum < $signed(-17'sd32768);
  wire [15:0] padd_lo = lane_lo_hi ? 16'h7FFF : lane_lo_lo ? 16'h8000 : lane_lo_sum[15:0];
  wire [15:0] padd_hi = lane_hi_hi ? 16'h7FFF : lane_hi_lo ? 16'h8000 : lane_hi_sum[15:0];
  wire [XLEN-1:0] padd_res     = {padd_hi, padd_lo};
  wire            padd_clamped  = lane_lo_hi | lane_lo_lo | lane_hi_hi | lane_hi_lo;

  // CMULR / CMULI: complex multiply (a+bi)*(c+di), the FFT twiddle multiply.
  //   rs1 = {b:hi16, a:lo16}   rs2 = {d:hi16, c:lo16}   (all signed 16-bit)
  //   real = a*c - b*d      imag = a*d + b*c
  // Each 16x16 signed product is 32-bit; the sum/difference of two such products
  // fits exactly in signed 32-bit (max |result| < 2^31), so no saturation.
  wire signed [15:0] cx_a = $signed(rs1_v[15:0]);
  wire signed [15:0] cx_b = $signed(rs1_v[31:16]);
  wire signed [15:0] cx_c = $signed(rs2_v[15:0]);
  wire signed [15:0] cx_d = $signed(rs2_v[31:16]);
  wire signed [31:0] cx_ac = cx_a * cx_c;
  wire signed [31:0] cx_bd = cx_b * cx_d;
  wire signed [31:0] cx_ad = cx_a * cx_d;
  wire signed [31:0] cx_bc = cx_b * cx_c;
  wire signed [31:0] cmulr_res = cx_ac - cx_bd;   // real part
  wire signed [31:0] cmuli_res = cx_ad + cx_bc;   // imag part

  // ==========================================================================
  // Viterbi Add-Compare-Select (ACS) — custom-1 (0x2B), funct3=0x0
  // ==========================================================================
  // The inner-loop butterfly of a Viterbi convolutional decoder. Two incoming
  // path metrics (pm0, pm1) each get their branch metric (bm0, bm1) ADDED, the
  // two candidates are COMPARED, and the SMALLER is SELECTED as the new path
  // metric for this trellis state; the survivor bit records which predecessor
  // won (needed later for the traceback). Metrics are unsigned 16-bit; the adds
  // are done in 17 bits and clamped to 0xFFFF so a growing metric saturates
  // rather than wrapping (standard fixed-width Viterbi metric handling).
  wire [16:0] acs_c0_raw = {1'b0, rs1_v[15:0]}  + {1'b0, rs2_v[15:0]};   // pm0+bm0
  wire [16:0] acs_c1_raw = {1'b0, rs1_v[31:16]} + {1'b0, rs2_v[31:16]};  // pm1+bm1
  wire [15:0] acs_c0 = acs_c0_raw[16] ? 16'hFFFF : acs_c0_raw[15:0];     // sat to u16
  wire [15:0] acs_c1 = acs_c1_raw[16] ? 16'hFFFF : acs_c1_raw[15:0];
  // Compare: survivor=0 when c0<=c1 (tie -> c0 wins), else survivor=1.
  wire        acs_surv = (acs_c0 <= acs_c1) ? 1'b0 : 1'b1;
  wire [15:0] acs_min  = acs_surv ? acs_c1 : acs_c0;
  // Result: new path metric in [15:0], survivor bit in [16].
  wire [XLEN-1:0] acs_res = {15'b0, acs_surv, acs_min};

  // custom-1 result to rd (only ACS today; funct3-extensible)
  logic [XLEN-1:0] dsp1_rd_val;
  always_comb begin
    unique case (funct3)
      F3_ACS:  dsp1_rd_val = acs_res;
      default: dsp1_rd_val = 32'd0;
    endcase
  end
  wire dsp1_writes_rd = is_custom1 && (funct3 == F3_ACS);

  // DSP result to rd (for QMAC/QRDACC/PADD16/QRDSAT/QSETACC)
  logic [XLEN-1:0] dsp_rd_val;
  always_comb begin
    unique case (funct3)
      F3_QMAC:    dsp_rd_val = mac_next;
      F3_QRDACC:  dsp_rd_val = dsp_acc;
      F3_PADD16:  dsp_rd_val = padd_res;
      F3_QRDSAT:  dsp_rd_val = {31'b0, dsp_sat};
      F3_QSETACC: dsp_rd_val = rs1_v;      // returns seeded value too
      F3_CMULR:   dsp_rd_val = cmulr_res;  // complex-multiply real part
      F3_CMULI:   dsp_rd_val = cmuli_res;  // complex-multiply imag part
      default:    dsp_rd_val = 32'd0;      // QCLR etc.
    endcase
  end

  wire dsp_writes_rd = is_custom &&
       (funct3 == F3_QMAC || funct3 == F3_QRDACC || funct3 == F3_PADD16 ||
        funct3 == F3_QRDSAT || funct3 == F3_QSETACC ||
        funct3 == F3_CMULR || funct3 == F3_CMULI);

  // AMO writeback: LR -> loaded word; SC -> 0 (ok)/1 (fail); AMO<op> -> old word.
  wire [XLEN-1:0] amo_wb = is_lr ? dmem_rdata
                         : is_sc ? (sc_ok ? 32'd0 : 32'd1)
                                 : ld_w0;   // AMO<op>: old memory word

  // ==========================================================================
  // Writeback value & rd-write enable
  // ==========================================================================
  logic [XLEN-1:0] wb_val;
  logic            wb_we;
  always_comb begin
    wb_we  = 1'b0;
    wb_val = alu_y;
    if (is_lui || is_auipc || is_opimm ||
        (is_op && !is_muldiv)) begin
      wb_we  = 1'b1;
      wb_val = alu_y;
    end else if (is_muldiv) begin
      wb_we  = 1'b1;
      wb_val = md_val;
    end else if (is_load) begin
      wb_we  = 1'b1;
      wb_val = ld_data;
    end else if (is_jal || is_jalr) begin
      wb_we  = 1'b1;
      wb_val = pc + {29'd0, instr_len};   // link addr = PC + instr length (2 or 4)
    end else if (dsp_writes_rd) begin
      wb_we  = 1'b1;
      wb_val = dsp_rd_val;
    end else if (dsp1_writes_rd) begin
      wb_we  = 1'b1;
      wb_val = dsp1_rd_val;
    end else if (is_amo) begin
      wb_we  = 1'b1;      // LR/SC/AMO<op> all write rd
      wb_val = amo_wb;
    end
  end

  // ==========================================================================
  // Branch / jump resolution
  // ==========================================================================
  wire signed [XLEN-1:0] rs1_s = $signed(rs1_v);
  wire signed [XLEN-1:0] rs2_s = $signed(rs2_v);
  logic branch_taken;
  always_comb begin
    branch_taken = 1'b0;
    if (is_branch) begin
      unique case (funct3)
        3'b000: branch_taken = (rs1_v == rs2_v);        // BEQ
        3'b001: branch_taken = (rs1_v != rs2_v);        // BNE
        3'b100: branch_taken = (rs1_s <  rs2_s);        // BLT
        3'b101: branch_taken = (rs1_s >= rs2_s);        // BGE
        3'b110: branch_taken = (rs1_v <  rs2_v);        // BLTU
        3'b111: branch_taken = (rs1_v >= rs2_v);        // BGEU
        default: branch_taken = 1'b0;
      endcase
    end
  end

  // Next sequential PC advances by the instruction length (2 for compressed).
  wire [XLEN-1:0] pc_next_seq = pc + {29'd0, instr_len};
  wire [XLEN-1:0] br_target = pc + imm_b;
  wire [XLEN-1:0] jal_target  = pc + imm_j;
  wire [XLEN-1:0] jalr_target = (rs1_v + imm_i) & ~32'd1;

  logic [XLEN-1:0] next_pc;
  always_comb begin
    if (is_jal)                    next_pc = jal_target;
    else if (is_jalr)              next_pc = jalr_target;
    else if (is_branch && branch_taken) next_pc = br_target;
    else                           next_pc = pc_next_seq;
  end

  // ==========================================================================
  // Pipeline control: stall logic for multi-cycle muldiv and load-wait
  // ==========================================================================
  // muldiv sequencing
  wire md_needed = is_muldiv;
  // We are stalled (do not advance PC / commit) while a muldiv is inflight and
  // not yet captured, or during the single load-wait cycle.
  wire stall_md  = md_needed && !md_have;
  wire stall_ld  = is_load && !ld_wait;

  // A misaligned access freezes the pipe for its first (low-word) beat; the
  // 2nd beat runs the cycle beat2 is asserted. An AMO<op> RMW freezes for its
  // load beat too (amo_rmw_b1), then commits the store on beat2.
  wire mem_beat_stall = (mem_mis && !beat2) || amo_rmw_b1;

  // A straddling 32-bit instruction spends one beat fetching its high half; the
  // decoded `instr` is not valid until the join beat, so this beat commits
  // NOTHING (no rd write, no memory access, no muldiv start).
  wire advance_raw = !stall_md && !stall_ld && !mem_beat_stall && !need_straddle;

`ifdef RISCV_DEBUG
  // ==========================================================================
  // Debug halt gating
  // ==========================================================================
  // dbg_mode is the "parked in debug" state (declared with the regfile muxes).
  // While halted the pipeline commits NOTHING: no rd write, no PC advance, no
  // memory access, no muldiv start — the abstract command interface may then
  // freely read/write GPRs via the hijacked regfile ports.
  //
  // Entry happens at an instruction boundary: the instruction currently in EX
  // is NOT retired (its PC is saved to dpc); execution resumes from dpc. Entry
  // fires when (a) a haltreq is pending, or (b) an EBREAK is decoded — but only
  // on a cycle the pipe would otherwise advance_raw (a clean boundary, not mid
  // multi-cycle op / straddle).
  wire dbg_enter = advance_raw && !dbg_mode &&
                   (dbg_haltreq || is_ebreak);
  // Effective advance: suppressed while halted or on the entry cycle so the
  // halting instruction does not retire.
  wire advance = advance_raw && !dbg_mode && !dbg_enter;
  // The memory strobes need the same suppression as the rd write: the halting
  // instruction does not retire, so its access must not be issued either, and
  // once parked the abstract command hijacks regfile read port 1 — every
  // address derived from rs1 would be bogus. `pipe_frozen` additionally holds
  // the misaligned/AMO beat sequencer still, so the halted instruction resumes
  // on the beat it was on instead of restarting mid-access.
  wire mem_en      = !dbg_mode && !dbg_enter;
  wire pipe_frozen = dbg_mode;
`else
  wire advance     = advance_raw;
  wire mem_en      = 1'b1;
  wire pipe_frozen = 1'b0;
`endif

  // ---- rd write drive to regfile -------------------------------------------
  // Commit the writeback only on the cycle we actually advance.
  assign rf_we = wb_we && advance && (rd != 5'd0);
  assign rf_wd = wb_val;

  // ---- data-memory strobes -------------------------------------------------
  // Aligned store: single write on advance. Misaligned store: write the low
  // word on the frozen 1st beat and the high word on the advancing 2nd beat.
  // AMO: LR/AMO<op>-b1 read; SC(ok)/AMO<op>-b2 write. All suppressed during a
  // straddle beat (the decoded instr is not yet valid).
  assign dmem_we = mem_en && !need_straddle &&
                   ((is_store && (advance || mem_beat_stall)) || amo_do_store);
  assign dmem_re = mem_en && !need_straddle && (is_load || amo_do_load);

  // ==========================================================================
  // Sequential state
  // ==========================================================================
  always_ff @(posedge clk) begin
    if (rst) begin
      pc          <= RESET_PC;
      dsp_acc     <= 32'sd0;
      dsp_sat     <= 1'b0;
      md_inflight <= 1'b0;
      md_have     <= 1'b0;
      md_val      <= 32'd0;
      ld_wait     <= 1'b0;
      md_start    <= 1'b0;
      beat2       <= 1'b0;
      ld_w0       <= 32'b0;
      resv_valid  <= 1'b0;
      resv_addr   <= 32'b0;
      straddle    <= 1'b0;
      strad_lo    <= 16'b0;
`ifdef RISCV_DEBUG
      dbg_mode    <= 1'b0;
      dpc_r       <= 32'b0;
      dcsr_cause  <= 3'b0;
`endif
    end else if (need_straddle) begin
      // ---- RVC straddle 1st beat: capture low half, fetch high half next -----
      // Freeze everything else; the join happens next cycle (straddle=1).
      md_start <= 1'b0;
      strad_lo <= imem_rdata[31:16];   // low half of the 32-bit instr
      straddle <= 1'b1;
    end else begin
      md_start <= 1'b0;
`ifdef RISCV_DEBUG
      // ---- Debug halt / resume --------------------------------------------
      if (dbg_mode) begin
        // Parked. The abstract-command interface may read/write GPRs (handled
        // combinationally via the hijacked regfile ports). On a resume request,
        // restore dpc -> PC and leave debug mode; execution continues from the
        // instruction that was about to retire when we halted, now seeing any
        // debug-written register values.
        if (dbg_resumereq) begin
          pc       <= dpc_r;
          dbg_mode <= 1'b0;
        end
      end else if (dbg_enter) begin
        // Enter debug at this instruction boundary: the instruction in EX does
        // NOT retire; its PC is saved to dpc so resume re-executes it.
        dbg_mode   <= 1'b1;
        dpc_r      <= pc;
        dcsr_cause <= is_ebreak ? 3'd1 : 3'd3;   // 1=ebreak, 3=haltreq
      end
`endif
      // Hold the straddle join for the WHOLE time this instruction sits in EX.
      // A straddling 32-bit op (e.g. a multi-cycle MUL/DIV or a load at an odd
      // halfword) stalls the pipe for several cycles. `straddle` must stay
      // asserted across all of them so `instr` remains the assembled 32-bit word
      // and `need_straddle` does NOT re-fire (which would otherwise oscillate the
      // fetch FSM and never let the muldiv/load handshake run → hang). Clear it
      // only when the instruction actually advances/retires.
      if (advance) straddle <= 1'b0;

      // ---- LR/SC reservation (single hart) ---------------------------------
      // LR arms the reservation on the aligned address; SC and any plain store
      // clear it. Updated on the cycle the AMO/store commits (advance).
      if (advance) begin
        if (is_lr)              begin resv_valid <= 1'b1; resv_addr <= amo_addr_al; end
        else if (is_sc)         resv_valid <= 1'b0;
        else if (is_store)      resv_valid <= 1'b0;
      end

      // ---- misaligned 2-beat sequencing ------------------------------------
      // On the frozen 1st beat, capture the low word (for loads) and arm the
      // 2nd beat for next cycle.
      if (!pipe_frozen) begin
        if (mem_beat_stall) ld_w0 <= dmem_rdata;
        beat2 <= mem_beat_stall;
      end

      // ---- muldiv handshake --------------------------------------------------
      if (md_needed) begin
        if (!md_inflight && !md_have) begin
          md_start    <= 1'b1;     // kick off
          md_inflight <= 1'b1;
        end else if (md_inflight && md_done) begin
          md_val      <= md_result;
          md_have     <= 1'b1;
          md_inflight <= 1'b0;
        end
      end

      // ---- load-wait -------------------------------------------------------
      if (is_load && !ld_wait) begin
        ld_wait <= 1'b1;           // one wait cycle, then data valid next edge
      end

      // ---- advance / commit ------------------------------------------------
      if (advance) begin
        pc      <= next_pc;
        md_have <= 1'b0;           // clear for next instr
        ld_wait <= 1'b0;

        // DSP architectural updates commit only on advance
        if (is_custom) begin
          unique case (funct3)
            F3_QMAC: begin
              dsp_acc <= mac_next;
              if (mac_clamped) dsp_sat <= 1'b1;
            end
            F3_QCLR: begin
              dsp_acc <= 32'sd0;
              dsp_sat <= 1'b0;
            end
            F3_PADD16: begin
              if (padd_clamped) dsp_sat <= 1'b1;
            end
            F3_QSETACC: begin
              dsp_acc <= $signed(rs1_v);
              dsp_sat <= 1'b0;
            end
            default: ; // QRDACC / QRDSAT: no state change
          endcase
        end
      end
    end
  end

  // ==========================================================================
  // Retire trace
  // ==========================================================================
  assign retire_valid   = advance && !rst;
  assign retire_pc      = pc;
  assign retire_instr   = instr;
  assign retire_rd_we   = rf_we;
  assign retire_rd      = rd;
  assign retire_rd_val  = wb_val;

`ifdef RISCV_FORMAL
  // ==========================================================================
  // RVFI — RISC-V Formal Interface (retire-aligned, one instruction per commit)
  // ==========================================================================
  // Naada commits exactly one architectural instruction per `advance` (the
  // multi-cycle muldiv / load-wait / misaligned-beat / straddle cycles are all
  // NON-advancing, so they do not produce spurious RVFI channels). Every RVFI
  // field therefore reflects the SAME instruction that is committing this cycle.
  logic [63:0] rvfi_order_r;
  always_ff @(posedge clk) begin
    if (rst)          rvfi_order_r <= 64'd0;
    else if (advance) rvfi_order_r <= rvfi_order_r + 64'd1;   // +1 per retire
  end

  // Byte-mask of the access, positioned at the byte offset within the word.
  wire [3:0] rvfi_bmask = (mem_width == 2'd0) ? (4'b0001 << mem_off) :
                          (mem_width == 2'd1) ? (4'b0011 << mem_off) :
                                                 4'b1111;

  assign rvfi_valid     = advance && !rst;
  assign rvfi_order     = rvfi_order_r;
  assign rvfi_insn      = instr;                 // expanded 32-bit (family convention)
  assign rvfi_trap      = 1'b0;                  // naada has no trap on the tested ISA
  assign rvfi_halt      = 1'b0;
  assign rvfi_intr      = 1'b0;                  // no interrupts in this core
  assign rvfi_mode      = 2'b11;                 // M-mode
  assign rvfi_ixl       = 2'b01;                 // XLEN=32
  assign rvfi_rs1_addr  = rs1_a;
  assign rvfi_rs2_addr  = rs2_a;
  assign rvfi_rs1_rdata = rs1_v;
  assign rvfi_rs2_rdata = rs2_v;
  // rd channel: 0/0 when no architectural write (x0 target or non-writing op).
  assign rvfi_rd_addr   = (wb_we && rd != 5'd0) ? rd     : 5'd0;
  assign rvfi_rd_wdata  = (wb_we && rd != 5'd0) ? wb_val : 32'd0;
  assign rvfi_pc_rdata  = pc;
  assign rvfi_pc_wdata  = next_pc;
  // Committed data-memory access (word-aligned addr + per-byte masks).
  assign rvfi_mem_addr  = {mem_addr[XLEN-1:2], 2'b00};
  assign rvfi_mem_rmask = is_load  ? rvfi_bmask : 4'd0;
  assign rvfi_mem_wmask = is_store ? rvfi_bmask : 4'd0;
  assign rvfi_mem_rdata = dmem_rdata;
  assign rvfi_mem_wdata = dmem_wdata;
`endif

endmodule

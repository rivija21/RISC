package ooo_pkg;

  localparam int XLEN = 32;
  localparam int W = 2; // fetch/decode/rename/commit width
  localparam int ROB_N = 32;
  localparam int ROB_W = $clog2(ROB_N);
  localparam int PRF_N = 64;
  localparam int PREG_W = $clog2(PRF_N);
  localparam int IQ_INT_N = 16;
  localparam int IQ_MEM_N = 8;
  localparam int IQ_MD_N = 4;
  localparam int LQ_N = 8;
  localparam int LQ_W = $clog2(LQ_N);
  localparam int SQ_N = 8;
  localparam int SQ_W = $clog2(SQ_N);
  localparam int NBR = 4; // max unresolved branches in flight
  localparam int BRT_W = $clog2(NBR);
  localparam int FB_N = 8;
  localparam int BTB_N = 64;
  localparam int GHR_W = 10;
  localparam int RAS_N = 8;
  localparam int RAS_W = $clog2(RAS_N);
  localparam int NPORT = 4;
  localparam int NWAKE = 4;
  localparam int NHPM = 8;

  localparam logic [31:0] RESET_PC = 32'h8000_0000;

  // extra msb wrap bit distinguishes full vs empty and lets us compare age
  typedef logic [XLEN-1:0] word_t;
  typedef logic [PREG_W-1:0] preg_t;
  typedef logic [ROB_W:0] rob_ptr_t;
  typedef logic [LQ_W:0] lq_ptr_t;
  typedef logic [SQ_W:0] sq_ptr_t;
  typedef logic [NBR-1:0] brmask_t;
  typedef logic [BRT_W-1:0] brtag_t;
  typedef logic [GHR_W-1:0] ghr_t;
  typedef logic [RAS_W-1:0] ras_ptr_t;

  typedef enum logic [1:0] { IQ_NONE, IQ_INT, IQ_MEM, IQ_MD } iq_e;
  typedef enum logic [1:0] { SYS_NONE, SYS_CSR, SYS_MRET, SYS_FENCEI } sys_e;
  typedef enum logic [3:0] { ALU_ADD, ALU_SUB, ALU_SLL, ALU_SLT, ALU_SLTU, ALU_XOR,
                             ALU_SRL, ALU_SRA, ALU_OR, ALU_AND } alu_e;
  typedef enum logic [1:0] { BT_COND, BT_JUMP, BT_CALL, BT_RET } btb_type_e;

  localparam logic [3:0] EXC_IADDR_MISALIGN = 4'd0, EXC_ILLEGAL = 4'd2, EXC_BREAKPOINT = 4'd3,
                         EXC_LD_MISALIGN = 4'd4, EXC_ST_MISALIGN = 4'd6, EXC_ECALL_M = 4'd11;

  typedef struct packed {
    word_t pc;
    word_t inst;
    logic pred_taken;
    word_t pred_npc;
    ghr_t ghr;
    ras_ptr_t ras_ptr;
    word_t ras_top;
    logic [31:0] id;
  } fb_entry_t;

  typedef struct packed {
    logic valid;
    word_t pc;
    word_t inst;
    iq_e iq;
    alu_e alu_op;
    logic [2:0] funct3;
    logic src1_pc;
    logic src2_imm;
    logic is_br;
    logic br_cond;
    logic is_jal, is_jalr, is_call, is_ret;
    logic is_ld, is_st;
    logic rs1_en, rs2_en, rd_en;
    logic [4:0] rs1, rs2, rd;
    word_t imm;
    sys_e sys;
    logic exc;
    logic [3:0] exc_cause;
    word_t exc_tval;
    logic pred_taken;
    word_t pred_npc;
    ghr_t ghr;
    ras_ptr_t ras_ptr;
    word_t ras_top;
    logic [31:0] id;
  } dec_uop_t;

  typedef struct packed {
    word_t pc;
    word_t imm;
    alu_e alu_op;
    logic [2:0] funct3;
    logic src1_pc, src2_imm;
    logic is_br, br_cond, is_jal, is_jalr, is_call, is_ret;
    logic is_ld, is_st;
    logic rs1_en, rs2_en, rd_en;
    preg_t prs1, prs2, pdst;
    rob_ptr_t rob;
    lq_ptr_t lq; // load: own slot; store: first younger load
    sq_ptr_t sq; // store: own slot; load: first younger store
    brmask_t br_mask;
    brtag_t br_tag;
    word_t pred_npc;
    logic [31:0] id;
  } uop_t;

  typedef struct packed {
    word_t pc;
    word_t inst;
    logic rd_en;
    logic [4:0] rd;
    preg_t pdst, old_pdst, prs1;
    logic rs1_en;
    logic is_ld, is_st, is_br, br_cond, is_call, is_ret, is_jalr;
    sys_e sys;
    logic [2:0] funct3;
    logic done;
    logic exc;
    logic [3:0] cause;
    word_t tval;
    ghr_t ghr;
    logic [31:0] id;
  } rob_alloc_t;

  typedef struct packed {
    logic valid;
    preg_t tag;
  } wake_t;

  typedef struct packed {
    logic valid;
    preg_t tag;
    word_t data;
  } prf_wr_t;

  typedef struct packed {
    logic valid;
    rob_ptr_t rob;
    logic exc;
    logic [3:0] cause;
    word_t tval;
    logic mispred;
    logic taken;
    word_t target;
    logic replay;
  } cmpl_t;

  typedef struct packed {
    logic valid;
    logic mispredict;
    brtag_t tag;
    rob_ptr_t rob;
    word_t target;
    word_t pc;
    logic taken, br_cond, is_call, is_ret;
  } br_res_t;

  function automatic brmask_t tag_oh(brtag_t t);
    return brmask_t'(1) << t;
  endfunction

  function automatic logic br_killed(brmask_t m, br_res_t r);
    return r.valid && r.mispredict && ((m & tag_oh(r.tag)) != '0);
  endfunction

  function automatic brmask_t br_clear(brmask_t m, br_res_t r);
    return r.valid ? (m & ~tag_oh(r.tag)) : m;
  endfunction

  function automatic logic woken(preg_t p, wake_t [NWAKE-1:0] w);
    logic hit = 1'b0;
    for (int i = 0; i < NWAKE; i++) hit |= w[i].valid && (w[i].tag == p);
    return hit;
  endfunction

endpackage

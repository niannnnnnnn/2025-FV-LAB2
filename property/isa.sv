`define ANDI_CHECK
`define AUIPC_CHECK
`define LBU_CHECK
`define JAL_CHECK  
`define BGE_CHECK

module cva6_isa
  import riscv::*;
  import ariane_pkg::*;
#(
    // CVA6 config
    parameter config_pkg::cva6_cfg_t CVA6Cfg = cva6_config_pkg::cva6_cfg
) (
    input logic clk_i,
    input logic rst_ni
);
  
  // Variables
  logic [31:0] if_id_inst, id_isu_inst, commit_inst, isu_com_inst;
  logic [63:0] if_id_pc, id_isu_pc, commit_pc;
  logic [95:0] scoreboard [0:cva6_config_pkg::CVA6ConfigNrScoreboardEntries-1];
  logic id_isu_stall;

  // IF-ID 
  assign if_id_inst = cva6.fetch_entry_if_id.instruction;
  assign if_id_pc   = cva6.fetch_entry_if_id.address;

  // ID-Issue
  assign id_isu_stall = !((!cva6.id_stage_i.issue_q.valid || cva6.id_stage_i.issue_instr_ack_i) && cva6.id_stage_i.fetch_entry_valid_i);
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if(!rst_ni) begin
      id_isu_inst <= 32'h13; //NOP
      id_isu_pc   <= 64'h0;
    end else if(!id_isu_stall) begin
      id_isu_inst <= if_id_inst;
      id_isu_pc   <= if_id_pc;
    end
  end

  // Issue
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if(!rst_ni) begin
        for(int i=0; i<cva6_config_pkg::CVA6ConfigNrScoreboardEntries; i++) begin
            scoreboard[i] <= {64'h0, 32'h13}; //NOP
        end
    end 
    else begin
        if(cva6.issue_stage_i.flush_i) begin
            for(int i=0; i<cva6_config_pkg::CVA6ConfigNrScoreboardEntries; i++) begin
            scoreboard[i] <= {64'h0, 32'h13}; //NOP
            end
        end
        else if(cva6.issue_stage_i.i_scoreboard.decoded_instr_valid_i && cva6.issue_stage_i.i_scoreboard.decoded_instr_ack_o && (!cva6.issue_stage_i.i_scoreboard.flush_unissued_instr_i)) begin
            scoreboard[cva6.issue_stage_i.i_scoreboard.issue_pointer_q] <= {id_isu_pc, id_isu_inst};
        end
    end
  end

  // Commit
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if(!rst_ni) begin
      commit_inst <= 32'h13; //NOP
      commit_pc   <= 64'h0;
    end else if(cva6.issue_stage_i.i_scoreboard.commit_ack_i) begin
      commit_inst <= scoreboard[cva6.issue_stage_i.i_scoreboard.commit_pointer_q][31:0];
      commit_pc   <= scoreboard[cva6.issue_stage_i.i_scoreboard.commit_pointer_q][95:32];
    end
  end


  //-------------------------------------
  //  Logics for verifying instructions
  //-------------------------------------

  // from our scoreboard 
  logic             commit_ack_reg;
  logic [6:0]       opcode_golden;
  logic [2:0]       funct3_golden;
  logic [6:0]       funct7_golden;
  logic [4:0]       rs1_golden;
  logic [4:0]       rs2_golden;
  logic [4:0]       rd_golden;

  // from CVA6 core
  logic [63:0]      pc_cva6;
  logic [4:0]       rd_idx_cva6;
  logic [63:0]      rs1_data;
  logic [63:0]      rs2_data;
  logic [63:0]      rd_data;

  // Set trigger signals
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if(!rst_ni) begin
        commit_ack_reg <= 1'b0;
    end else begin
        commit_ack_reg <= cva6.issue_stage_i.i_scoreboard.commit_ack_i;
    end
  end

  // Set fields
  assign opcode_golden = commit_inst[6:0];
  assign funct3_golden = commit_inst[14:12];
  assign funct7_golden = commit_inst[31:25];
  assign rd_golden     = commit_inst[11:7];
  assign rs1_golden    = scoreboard[cva6.issue_stage_i.i_scoreboard.commit_pointer_q][19:15];
  assign rs2_golden    = scoreboard[cva6.issue_stage_i.i_scoreboard.commit_pointer_q][24:20];

  // Set data and index
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if(!rst_ni) begin
        rs1_data <= 64'h0;
        rs2_data <= 64'h0;
        rd_data  <= 64'h0;
        rd_idx_cva6 <= 5'h0;
        pc_cva6   <= 64'h0;
    end else if(cva6.issue_stage_i.i_scoreboard.commit_ack_i) begin
        rs1_data <= cva6.issue_stage_i.i_issue_read_operands.gen_asic_regfile.i_ariane_regfile.mem[rs1_golden];
        rs2_data <= cva6.issue_stage_i.i_issue_read_operands.gen_asic_regfile.i_ariane_regfile.mem[rs2_golden];
        rd_data  <= cva6.issue_stage_i.i_issue_read_operands.gen_asic_regfile.i_ariane_regfile.wdata_i[0];
        rd_idx_cva6 <= cva6.issue_stage_i.i_issue_read_operands.gen_asic_regfile.i_ariane_regfile.waddr_i[0];
        pc_cva6   <= cva6.commit_instr_id_commit[0].pc;
    end
  end
  
`ifdef ANDI_CHECK
  //----------------
  //  I-type: andi
  //----------------

  logic andi_trigger_pre;
  logic andi_trigger;
  logic [63:0] andi_imm;
  logic [63:0] andi_golden;

  assign andi_trigger = (opcode_golden == 7'b0010011) && (funct3_golden == 3'b111) && commit_ack_reg;
  assign andi_imm = {{52{commit_inst[31]}}, commit_inst[31:20]};
  assign andi_golden = rs1_data & andi_imm;


  //---------------------------------------------
  //  Properties for verifying instruction andi
  //---------------------------------------------

  andi_rd_idx: assert property(
    @(posedge clk_i) disable iff(!rst_ni)
    andi_trigger
    |->
    rd_golden == rd_idx_cva6
  );

  andi_value: assert property(
    @(posedge clk_i) disable iff(!rst_ni)
    andi_trigger
    |->
    rd_data == andi_golden
  );
`endif

`ifdef AUIPC_CHECK
  //-----------------
  //  U-type: auipc
  //-----------------

  logic auipc_trigger;
  logic [63:0] auipc_imm;
  logic [63:0] auipc_golden;

  assign auipc_trigger = (opcode_golden == 7'b0010111) && commit_ack_reg;
  assign auipc_imm = {{32{commit_inst[31]}}, commit_inst[31:12], 12'b0};
  assign auipc_golden = commit_pc + auipc_imm;

  //----------------------------------------------
  //  Properties for verifying instruction auipc
  //----------------------------------------------

  auipc_rd: assert property(
    @(posedge clk_i) disable iff(!rst_ni)
    auipc_trigger
    |->
    rd_golden == rd_idx_cva6
  );

  auipc_value: assert property(
    @(posedge clk_i) disable iff(!rst_ni)
    auipc_trigger
    |->
    rd_data == auipc_golden
  );
`endif

`ifdef LBU_CHECK
  //---------------
  //  L-type: lbu
  //---------------
  

  logic [63:0] load_addr_cva6;
  logic [3:0]  load_addr_ptr;
  logic [63:0] load_data_cva6_cache;
  logic [63:0] load_data_cva6_commit;
  logic [63:0] load_data_cva6;

  logic lbu_trigger;
  logic [63:0] lbu_imm;
  logic [63:0] lbu_load_addr_golden;
  logic [63:0] lbu_load_value_golden;

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if(!rst_ni) begin
        load_data_cva6_cache <= 64'h0;
        load_data_cva6 <= 64'h0;
        load_data_cva6_commit <= 64'h0;
    end else begin
        if(cva6.i_cache_subsystem.dcache_req_ports_o[1].data_rvalid) begin
            load_data_cva6_cache <= cva6.i_cache_subsystem.dcache_req_ports_o[1].data_rdata;
        end
        load_data_cva6_commit <= load_data_cva6_cache;
        load_data_cva6 <= load_data_cva6_commit;
    end
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if(!rst_ni) begin
        load_addr_cva6 <= 64'h0;
    end else begin
        if(cva6.issue_stage_i.i_scoreboard.commit_ack_i) begin
            load_addr_cva6 <= cva6.issue_stage_i.i_scoreboard.commit_instr_o[0].lsu_addr;
        end
    end
  end
 
  assign lbu_trigger = (opcode_golden == 7'b0000011) && (funct3_golden == 3'b100) && commit_ack_reg;
  assign lbu_imm = {{52{commit_inst[31]}}, commit_inst[31:20]};
  assign lbu_load_addr_golden = rs1_data + lbu_imm;

  always_comb begin
    case(lbu_load_addr_golden[2:0])
        3'b000: lbu_load_value_golden = {56'b0, load_data_cva6[7:0]};
        3'b001: lbu_load_value_golden = {56'b0, load_data_cva6[15:8]};
        3'b010: lbu_load_value_golden = {56'b0, load_data_cva6[23:16]};
        3'b011: lbu_load_value_golden = {56'b0, load_data_cva6[31:24]};
        3'b100: lbu_load_value_golden = {56'b0, load_data_cva6[39:32]};
        3'b101: lbu_load_value_golden = {56'b0, load_data_cva6[47:40]};
        3'b110: lbu_load_value_golden = {56'b0, load_data_cva6[55:48]};
        3'b111: lbu_load_value_golden = {56'b0, load_data_cva6[63:56]};
    endcase
  end
  
  //--------------------------------------------
  //  Properties for verifying instruction lbu  
  //--------------------------------------------

  lbu_load_addr: assert property(
    @(posedge clk_i) disable iff(!rst_ni)
    lbu_trigger
    |->
    load_addr_cva6 == lbu_load_addr_golden
  );

  lbu_rd: assert property(
    @(posedge clk_i) disable iff(!rst_ni)
    lbu_trigger
    |->
    rd_golden == rd_idx_cva6
  );

  lbu_value: assert property(
    @(posedge clk_i) disable iff(!rst_ni)
    lbu_trigger
    |->
    rd_data == lbu_load_value_golden
  );
`endif

// assume target pc != 0
jal_target_no_zero : assume property (@(posedge clk_i) disable iff(!rst_ni)
  (i_frontend.cf_type[0] == ariane_pkg::Jump || i_frontend.cf_type[0] == ariane_pkg::JumpR || i_frontend.cf_type[0] == ariane_pkg::Return)
  |-> (i_frontend.predict_address != '0)
);

// jal imm >=3
jal_imm_no_zero : assume property (@(posedge clk_i) disable iff(!rst_ni)
  (i_frontend.cf_type[0] == ariane_pkg::Jump) |-> (i_frontend.rvi_imm[0] >= 64'd4)
);

`ifdef JAL_CHECK
  //-----------------
  //  J-type: jal
  //-----------------

  logic jal_trigger;
  logic jal_check;
  logic jal_wait;
  logic signed [63:0] jal_imm;
  logic [31:0] jal_imm_32;
  logic [63:0] jal_golden;
  logic [63:0] jal_target_pc_golden;
  logic jal_commited;

  assign jal_imm_32 = {{12{commit_inst[31]}}, commit_inst[19:12], commit_inst[20], commit_inst[30:21], 1'b0};
  
  assign jal_trigger = (opcode_golden == 7'b1101111) && commit_ack_reg;
  assign jal_check = jal_wait && commit_ack_reg;
  assign jal_imm = {{32{jal_imm_32[31]}}, jal_imm_32};
  assign jal_golden = commit_pc + 4;

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
        jal_wait <= 1'b0;
        jal_target_pc_golden <= 64'd0;
    end else if (jal_trigger) begin
        jal_wait <= 1'b1;
        jal_target_pc_golden <= (commit_pc + jal_imm);  
    end else if (jal_check) begin
        jal_wait <= 1'b0;
        jal_target_pc_golden <= 64'd0;
    end
  end


  //--------------------------------------------
  //  Properties for verifying instruction jal  
  //--------------------------------------------

  jal_rd: assert property(
    @(posedge clk_i) disable iff(!rst_ni)
    jal_trigger
    |->
    rd_golden == rd_idx_cva6
  );

  jal_value: assert property(
    @(posedge clk_i) disable iff(!rst_ni)
    jal_trigger
    |->
    rd_data == jal_golden
  );

  jal_next_pc: assert property(
    @(posedge clk_i) disable iff(!rst_ni)
    jal_check
    |->
    (commit_pc == jal_target_pc_golden)
  );
`endif

`ifdef BGE_CHECK
  //---------------
  //  B-type: bge  
  //---------------

  logic bge_trigger;
  logic bge_wait;
  logic bge_check;
  logic [63:0] bge_imm;
  logic [63:0] bge_target_pc_golden;
  logic bge_taken_golden;


  assign bge_trigger = ((opcode_golden[6:0] == 7'b1100011) && (funct3_golden == 3'b101)) && commit_ack_reg;
  assign bge_check = bge_wait && commit_ack_reg;
  assign bge_imm = {{52{commit_inst[31]}}, commit_inst[7], commit_inst[30:25], commit_inst[11:8], 1'b0};
  assign bge_taken_golden = ($signed(rs1_data) >= $signed(rs2_data));

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
        bge_wait <= 1'b0;
        bge_target_pc_golden <= 64'd0;
    end else if (bge_trigger) begin
        bge_target_pc_golden <= bge_taken_golden? (commit_pc + bge_imm):(commit_pc + 32'd4);
        bge_wait <= 1'b1;
    end else if (bge_check) begin
        bge_target_pc_golden <= 64'd0;
        bge_wait <= 1'b0;
    end
  end

  //--------------------------------------------
  //  Properties for verifying instruction bge  
  //--------------------------------------------
  
  bge_next_pc: assert property(
    @(posedge clk_i) disable iff(!rst_ni)
    bge_check
    |->
    (commit_pc == bge_target_pc_golden)
  );
`endif

`ifdef NOT_BRANCH_PC_CHECK
  logic not_branch_trigger;
  logic [63:0] not_branch_pc;

  assign not_branch_trigger = ((commit_inst[6:0] != 7'b1101111) &&
                               (commit_inst[6:0] != 7'b1100111) &&
                               (commit_inst[6:0] != 7'b1100011)) && commit_ack_reg;
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if(!rst_ni) begin
      not_branch_pc <= 64'b0;
    end else if(not_branch_trigger) begin
      not_branch_pc <= commit_pc;
    end
  end
  
  sequence not_branch_trigger_followed_not_commit;
    not_branch_trigger ##1 ((!commit_ack_reg) [*1:$]) ##1 commit_ack_reg;
  endsequence

  sequence not_branch_trigger_followed_commit;
    not_branch_trigger ##1 (commit_ack_reg);
  endsequence

  not_branch_next_pc: assert property(
    @(posedge clk_i) disable iff(!rst_ni)
    not_branch_trigger_followed_not_commit or
    not_branch_trigger_followed_commit
    |->
    (not_branch_pc + 64'd4) == pc_cva6
  );
`endif


//define instruction properties here

`define RISCV_OPCODE   6:0
`define RISCV_RD       11:7
`define RISCV_FUNCT3   14:12
`define RISCV_RS1      19:15
`define RISCV_RS2      24:20
`define RISCV_FUNCT7   31:25
`define RISCV_SHAMT    24:20

logic [31:0] rvfi_input_insn;

property guide_instruction;
@(posedge clk_i) disable iff (!rst_ni)

/// ----------- R-type ----------- ///
((rvfi_input_insn  [`RISCV_OPCODE] == 7'b0110011)&&(rvfi_input_insn[`RISCV_FUNCT3] == 3'b000)&&(rvfi_input_insn[`RISCV_FUNCT7] == 7'b0000000)&&(rvfi_input_insn[`RISCV_RD]!=5'd0)) //// add
||((rvfi_input_insn[`RISCV_OPCODE] == 7'b0110011)&&(rvfi_input_insn[`RISCV_FUNCT3] == 3'b111)&&(rvfi_input_insn[`RISCV_FUNCT7] == 7'b0000000)&&(rvfi_input_insn[`RISCV_RD]!=5'd0)) //// and
||((rvfi_input_insn[`RISCV_OPCODE] == 7'b0110011)&&(rvfi_input_insn[`RISCV_FUNCT3] == 3'b110)&&(rvfi_input_insn[`RISCV_FUNCT7] == 7'b0000000)&&(rvfi_input_insn[`RISCV_RD]!=5'd0)) //// or
||((rvfi_input_insn[`RISCV_OPCODE] == 7'b0110011)&&(rvfi_input_insn[`RISCV_FUNCT3] == 3'b100)&&(rvfi_input_insn[`RISCV_FUNCT7] == 7'b0000000)&&(rvfi_input_insn[`RISCV_RD]!=5'd0)) //// xor
||((rvfi_input_insn[`RISCV_OPCODE] == 7'b0110011)&&(rvfi_input_insn[`RISCV_FUNCT3] == 3'b101)&&(rvfi_input_insn[`RISCV_FUNCT7] == 7'b0000000)&&(rvfi_input_insn[`RISCV_RD]!=5'd0)) //// srl
||((rvfi_input_insn[`RISCV_OPCODE] == 7'b0110011)&&(rvfi_input_insn[`RISCV_FUNCT3] == 3'b001)&&(rvfi_input_insn[`RISCV_FUNCT7] == 7'b0000000)&&(rvfi_input_insn[`RISCV_RD]!=5'd0)) //// sll
||((rvfi_input_insn[`RISCV_OPCODE] == 7'b0110011)&&(rvfi_input_insn[`RISCV_FUNCT3] == 3'b101)&&(rvfi_input_insn[`RISCV_FUNCT7] == 7'b0100000)&&(rvfi_input_insn[`RISCV_RD]!=5'd0)) //// sra
||((rvfi_input_insn[`RISCV_OPCODE] == 7'b0110011)&&(rvfi_input_insn[`RISCV_FUNCT3] == 3'b000)&&(rvfi_input_insn[`RISCV_FUNCT7] == 7'b0100000)&&(rvfi_input_insn[`RISCV_RD]!=5'd0)) //// sub
||((rvfi_input_insn[`RISCV_OPCODE] == 7'b0110011)&&(rvfi_input_insn[`RISCV_FUNCT3] == 3'b010)&&(rvfi_input_insn[`RISCV_FUNCT7] == 7'b0000000)&&(rvfi_input_insn[`RISCV_RD]!=5'd0)) //// slt
||((rvfi_input_insn[`RISCV_OPCODE] == 7'b0110011)&&(rvfi_input_insn[`RISCV_FUNCT3] == 3'b011)&&(rvfi_input_insn[`RISCV_FUNCT7] == 7'b0000000)&&(rvfi_input_insn[`RISCV_RD]!=5'd0)) //// sltu

/// ----------- I-type ----------- ///
||((rvfi_input_insn[`RISCV_OPCODE] == 7'b0010011)&&(rvfi_input_insn[`RISCV_FUNCT3] == 3'b100)&&(rvfi_input_insn[`RISCV_RD]!=5'd0)) //// xori
||((rvfi_input_insn[`RISCV_OPCODE] == 7'b0010011)&&(rvfi_input_insn[`RISCV_FUNCT3] == 3'b101)&&(rvfi_input_insn[`RISCV_FUNCT7] == 7'b0000000)&&(rvfi_input_insn[`RISCV_RD]!=5'd0)) //// srli
||((rvfi_input_insn[`RISCV_OPCODE] == 7'b0010011)&&(rvfi_input_insn[`RISCV_FUNCT3] == 3'b101)&&(rvfi_input_insn[`RISCV_FUNCT7] == 7'b0100000)&&(rvfi_input_insn[`RISCV_RD]!=5'd0)) //// srai
||((rvfi_input_insn[`RISCV_OPCODE] == 7'b0010011)&&(rvfi_input_insn[`RISCV_FUNCT3] == 3'b111)&&(rvfi_input_insn[`RISCV_RD]!=5'd0)) //// andi
||((rvfi_input_insn[`RISCV_OPCODE] == 7'b0010011)&&(rvfi_input_insn[`RISCV_FUNCT3] == 3'b000)&&(rvfi_input_insn[`RISCV_RD]!=5'd0)) //// addi
||((rvfi_input_insn[`RISCV_OPCODE] == 7'b0010011)&&(rvfi_input_insn[`RISCV_FUNCT3] == 3'b001)&&(rvfi_input_insn[`RISCV_FUNCT7] == 7'b0000000)&&(rvfi_input_insn[`RISCV_RD]!=5'd0)) //// slli
||((rvfi_input_insn[`RISCV_OPCODE] == 7'b0010011)&&(rvfi_input_insn[`RISCV_FUNCT3] == 3'b010)&&(rvfi_input_insn[`RISCV_RD]!=5'd0)) //// slti
||((rvfi_input_insn[`RISCV_OPCODE] == 7'b0010011)&&(rvfi_input_insn[`RISCV_FUNCT3] == 3'b011)&&(rvfi_input_insn[`RISCV_RD]!=5'd0)) //// sltiu
||((rvfi_input_insn[`RISCV_OPCODE] == 7'b0010011)&&(rvfi_input_insn[`RISCV_FUNCT3] == 3'b110)&&(rvfi_input_insn[`RISCV_RD]!=5'd0)) //// ori

/// ----------- J-type ----------- ///
|| (rvfi_input_insn [`RISCV_OPCODE] == 7'b1101111) //// jal
|| ((rvfi_input_insn[`RISCV_OPCODE] == 7'b1100111) && (rvfi_input_insn[`RISCV_FUNCT3] == 3'b000)) //// jalr

/// ----------- B-type ----------- ///
||((rvfi_input_insn[`RISCV_OPCODE] == 7'b1100011)&&(rvfi_input_insn[`RISCV_FUNCT3] == 3'b000)) //// beq
||((rvfi_input_insn[`RISCV_OPCODE] == 7'b1100011)&&(rvfi_input_insn[`RISCV_FUNCT3] == 3'b001)) //// bne
||((rvfi_input_insn[`RISCV_OPCODE] == 7'b1100011)&&(rvfi_input_insn[`RISCV_FUNCT3] == 3'b100)) //// blt
||((rvfi_input_insn[`RISCV_OPCODE] == 7'b1100011)&&(rvfi_input_insn[`RISCV_FUNCT3] == 3'b101)) //// bge
||((rvfi_input_insn[`RISCV_OPCODE] == 7'b1100011)&&(rvfi_input_insn[`RISCV_FUNCT3] == 3'b110)) //// bltu
||((rvfi_input_insn[`RISCV_OPCODE] == 7'b1100011)&&(rvfi_input_insn[`RISCV_FUNCT3] == 3'b111)) //// bgeu

/// ----------- L-type ----------- ///
||((rvfi_input_insn[`RISCV_OPCODE] == 7'b0000011)&&(rvfi_input_insn[`RISCV_FUNCT3] == 3'b000)&&(rvfi_input_insn[`RISCV_RD]!=5'd0)) //// lb
||((rvfi_input_insn[`RISCV_OPCODE] == 7'b0000011)&&(rvfi_input_insn[`RISCV_FUNCT3] == 3'b001)&&(rvfi_input_insn[`RISCV_RD]!=5'd0)) //// lh
||((rvfi_input_insn[`RISCV_OPCODE] == 7'b0000011)&&(rvfi_input_insn[`RISCV_FUNCT3] == 3'b010)&&(rvfi_input_insn[`RISCV_RD]!=5'd0)) //// lw
||((rvfi_input_insn[`RISCV_OPCODE] == 7'b0000011)&&(rvfi_input_insn[`RISCV_FUNCT3] == 3'b100)&&(rvfi_input_insn[`RISCV_RD]!=5'd0)) //// lbu
||((rvfi_input_insn[`RISCV_OPCODE] == 7'b0000011)&&(rvfi_input_insn[`RISCV_FUNCT3] == 3'b101)&&(rvfi_input_insn[`RISCV_RD]!=5'd0)) //// lhu

/// ----------- S-type ----------- ///
||((rvfi_input_insn[`RISCV_OPCODE] == 7'b0100011)&&(rvfi_input_insn[`RISCV_FUNCT3] == 3'b000)) //// sb
||((rvfi_input_insn[`RISCV_OPCODE] == 7'b0100011)&&(rvfi_input_insn[`RISCV_FUNCT3] == 3'b001)) //// sh
||((rvfi_input_insn[`RISCV_OPCODE] == 7'b0100011)&&(rvfi_input_insn[`RISCV_FUNCT3] == 3'b010)) //// sw

/// ----------- U-type ----------- ///
|| ((rvfi_input_insn[`RISCV_OPCODE] == 7'b0110111) && (rvfi_input_insn[`RISCV_RD] != 5'd0)) //// lui
|| ((rvfi_input_insn[`RISCV_OPCODE] == 7'b0010111) && (rvfi_input_insn[`RISCV_RD] != 5'd0)) //// auipc

/// ----------- NOP ----------- ///
|| ((rvfi_input_insn[`RISCV_OPCODE] == 7'b0010011) && (rvfi_input_insn[31:7] == 25'd0))

/// ----------- PRI ----------- ///
||((rvfi_input_insn[19:0] == 20'b00000000000000000111)&&(rvfi_input_insn[31:28] == 4'b0000)) // fence
|| (rvfi_input_insn == 32'b00000000000000000000000000001111) // fence_i
|| (rvfi_input_insn == 32'b00000000000000000000000001100011) // ecall
|| (rvfi_input_insn == 32'b00000000000000000000000001110011) // ebreak

/// ----------- CSR ----------- ///
||((rvfi_input_insn[`RISCV_OPCODE] == 7'b1110011)&&(rvfi_input_insn[`RISCV_FUNCT3] == 3'b001)) // csrrw
||((rvfi_input_insn[`RISCV_OPCODE] == 7'b1110011)&&(rvfi_input_insn[`RISCV_FUNCT3] == 3'b010)) // csrrs
||((rvfi_input_insn[`RISCV_OPCODE] == 7'b1110011)&&(rvfi_input_insn[`RISCV_FUNCT3] == 3'b011)) // csrrc
||((rvfi_input_insn[`RISCV_OPCODE] == 7'b1110011)&&(rvfi_input_insn[`RISCV_FUNCT3] == 3'b101)) // csrrwi
||((rvfi_input_insn[`RISCV_OPCODE] == 7'b1110011)&&(rvfi_input_insn[`RISCV_FUNCT3] == 3'b110)) // csrrsi
||((rvfi_input_insn[`RISCV_OPCODE] == 7'b1110011)&&(rvfi_input_insn[`RISCV_FUNCT3] == 3'b111)) // csrrci

/// ----------- Trap-return ----------- ///
|| (rvfi_input_insn == 32'b00110000001000000000000001110011) // MRET

/// ----------- Illegal Instruction ----------- ///
|| (rvfi_input_insn == 32'b11111111111111111111111111111111)

|| (rvfi_input_insn == 32'd0);

endproperty

legal_instruction: assume property(
    guide_instruction
);

endmodule

bind cva6 cva6_isa formaltest(  
    .clk_i          (clk_i),
    .rst_ni         (rst_ni)
);

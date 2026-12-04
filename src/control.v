`timescale 1ns/1ps
// 主译码器：只看 opcode，输出控制线 + 2 位 ALUOp 粗码。
// 不产生 alu_op（在 alu_decoder.v），不产生 imm（在 imm_gen.v）。
module control (
    input  wire [6:0] opcode,
    output reg        reg_write,
    output reg        mem_write,
    output reg        mem_to_reg,   // 写回取 load_data
    output reg        wb_pc4,       // 写回取 pc+4（jal/jalr）
    output reg        alu_src_imm,  // ALU B 选 imm
    output reg  [1:0] alu_src_a,    // 00=rs1 01=pc 10=0
    output reg  [1:0] alu_op_raw,   // 00=ADD 01=SUB 10=R型 11=I型
    output reg        branch,
    output reg        jal,
    output reg        jalr,
    output reg        valid,        // opcode 合法
    output reg        uses_rs1,     // 是否读 rs1（流水线冒险检测用）
    output reg        uses_rs2      // 是否读 rs2
);
  localparam [6:0] OP_REG    = 7'b0110011,
                   OP_IMM    = 7'b0010011,
                   OP_LOAD   = 7'b0000011,
                   OP_STORE  = 7'b0100011,
                   OP_BRANCH = 7'b1100011,
                   OP_JAL    = 7'b1101111,
                   OP_JALR   = 7'b1100111,
                   OP_LUI    = 7'b0110111,
                   OP_AUIPC  = 7'b0010111,
                   OP_MISC_MEM = 7'b0001111,
                   OP_SYSTEM = 7'b1110011;

  localparam [1:0] ALUOP_ADD = 2'b00,
                   ALUOP_SUB = 2'b01,
                   ALUOP_R   = 2'b10,
                   ALUOP_I   = 2'b11;

  always @* begin
    // 默认值（非法/无关指令）
    reg_write   = 1'b0;
    mem_write   = 1'b0;
    mem_to_reg  = 1'b0;
    wb_pc4      = 1'b0;
    alu_src_imm = 1'b0;
    alu_src_a   = 2'b00;
    alu_op_raw  = ALUOP_ADD;
    branch      = 1'b0;
    jal         = 1'b0;
    jalr        = 1'b0;
    valid       = 1'b1;
    uses_rs1    = 1'b0;
    uses_rs2    = 1'b0;

    case (opcode)
      OP_REG: begin
        reg_write  = 1'b1;
        alu_op_raw = ALUOP_R;
        uses_rs1   = 1'b1;
        uses_rs2   = 1'b1;
      end

      OP_IMM: begin
        reg_write   = 1'b1;
        alu_src_imm = 1'b1;
        alu_op_raw  = ALUOP_I;
        uses_rs1    = 1'b1;
      end

      OP_LOAD: begin
        reg_write   = 1'b1;
        mem_to_reg  = 1'b1;
        alu_src_imm = 1'b1;
        alu_op_raw  = ALUOP_ADD;
        uses_rs1    = 1'b1;
      end

      OP_STORE: begin
        mem_write   = 1'b1;
        alu_src_imm = 1'b1;
        alu_op_raw  = ALUOP_ADD;
        uses_rs1    = 1'b1;
        uses_rs2    = 1'b1;
      end

      OP_BRANCH: begin
        branch     = 1'b1;
        alu_op_raw = ALUOP_SUB;
        uses_rs1   = 1'b1;
        uses_rs2   = 1'b1;
      end

      OP_JAL: begin
        reg_write   = 1'b1;
        wb_pc4      = 1'b1;
        alu_src_a   = 2'b01;      // A = pc
        alu_src_imm = 1'b1;
        alu_op_raw  = ALUOP_ADD;
        jal         = 1'b1;
      end

      OP_JALR: begin
        reg_write   = 1'b1;
        wb_pc4      = 1'b1;
        alu_src_a   = 2'b00;      // A = rs1
        alu_src_imm = 1'b1;
        alu_op_raw  = ALUOP_ADD;
        jalr        = 1'b1;
        uses_rs1    = 1'b1;
      end

      OP_LUI: begin
        reg_write   = 1'b1;
        alu_src_a   = 2'b10;      // A = 0
        alu_src_imm = 1'b1;
        alu_op_raw  = ALUOP_ADD;
      end

      OP_AUIPC: begin
        reg_write   = 1'b1;
        alu_src_a   = 2'b01;      // A = pc
        alu_src_imm = 1'b1;
        alu_op_raw  = ALUOP_ADD;
      end

      OP_MISC_MEM: begin
        // FENCE / FENCE.I：本核无缓存与乱序，按空操作处理
      end

      OP_SYSTEM: begin
        // ecall / ebreak / csr* / mret / wfi：细分译码在 sys_dec，这里保持无副作用
      end

      default: begin
        valid = 1'b0;
      end
    endcase
  end
endmodule

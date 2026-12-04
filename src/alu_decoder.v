`timescale 1ns/1ps
// ALU 操作译码：alu_op 的唯一生成点。
//
// alu_op_raw（来自 control，只看 opcode）
//   00 : ADD    —— load/store/jal/jalr/lui/auipc/system
//   01 : SUB    —— branch（结果不使用，比较在核里单独做）
//   10 : R 型   —— 由 funct3 + funct7 决定（sub/sra 要看 funct7[5]）
//   11 : I 型   —— 由 funct3 决定；funct3=000 一定是 addi，
//                  此时 instr[31:25] 是立即数而不是 funct7，不能参与判断
module alu_decoder (
    input  wire [1:0] alu_op_raw,
    input  wire [2:0] funct3,
    input  wire [6:0] funct7,
    output reg  [3:0] alu_op
);
  localparam [3:0] ALU_ADD  = 4'b0000,
                   ALU_SUB  = 4'b0001,
                   ALU_AND  = 4'b0010,
                   ALU_OR   = 4'b0011,
                   ALU_XOR  = 4'b0100,
                   ALU_SLL  = 4'b0101,
                   ALU_SRL  = 4'b0110,
                   ALU_SLT  = 4'b0111,
                   ALU_SRA  = 4'b1000,
                   ALU_SLTU = 4'b1001;

  always @* begin
    case (alu_op_raw)
      2'b00: alu_op = ALU_ADD;
      2'b01: alu_op = ALU_SUB;

      2'b10: begin  // R 型：funct7 有效
        case (funct3)
          3'b000: alu_op = funct7[5] ? ALU_SUB : ALU_ADD;
          3'b001: alu_op = ALU_SLL;
          3'b010: alu_op = ALU_SLT;
          3'b011: alu_op = ALU_SLTU;
          3'b100: alu_op = ALU_XOR;
          3'b101: alu_op = funct7[5] ? ALU_SRA : ALU_SRL;
          3'b110: alu_op = ALU_OR;
          3'b111: alu_op = ALU_AND;
        endcase
      end

      2'b11: begin  // I 型：addi 的 funct3=000 时 instr[31:25] 是立即数
        case (funct3)
          3'b000: alu_op = ALU_ADD;
          3'b001: alu_op = ALU_SLL;
          3'b010: alu_op = ALU_SLT;
          3'b011: alu_op = ALU_SLTU;
          3'b100: alu_op = ALU_XOR;
          3'b101: alu_op = funct7[5] ? ALU_SRA : ALU_SRL;  // srai / srli
          3'b110: alu_op = ALU_OR;
          3'b111: alu_op = ALU_AND;
        endcase
      end

      default: alu_op = ALU_ADD;
    endcase
  end
endmodule

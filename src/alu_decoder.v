`timescale 1ns / 1ps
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
    output reg  [4:0] alu_op
);

  localparam [4:0] ALU_ADD  = 5'b00000, ALU_SUB  = 5'b00001,
                   ALU_AND  = 5'b00010, ALU_OR   = 5'b00011,
                   ALU_XOR  = 5'b00100, ALU_SLL  = 5'b00101,
                   ALU_SRL  = 5'b00110, ALU_SLT  = 5'b00111,
                   ALU_SRA  = 5'b01000, ALU_SLTU = 5'b01001,
                   ALU_MUL    = 5'b01010, ALU_MULH   = 5'b01011,
                   ALU_MULHSU = 5'b01100, ALU_MULHU  = 5'b01101,
                   ALU_DIV    = 5'b01110, ALU_DIVU   = 5'b01111,
                   ALU_REM    = 5'b10000, ALU_REMU   = 5'b10001;
  wire is_m = (funct7 == 7'b0000001);

  always @* begin
    case (alu_op_raw)
      2'b00: alu_op = ALU_ADD;
      2'b01: alu_op = ALU_SUB;

      2'b10: begin  // R 型：funct7 有效
        if (is_m) begin
          case (funct3)
            3'b000: alu_op = ALU_MUL;
            3'b001: alu_op = ALU_MULH;
            3'b010: alu_op = ALU_MULHSU;
            3'b011: alu_op = ALU_MULHU;
            3'b100: alu_op = ALU_DIV;
            3'b101: alu_op = ALU_DIVU;
            3'b110: alu_op = ALU_REM;
            3'b111: alu_op = ALU_REMU;
          endcase
        end else begin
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

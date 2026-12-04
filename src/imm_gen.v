`timescale 1ns / 1ps

module imm_gen (
    input  wire [31:0] instr,
    output reg  [31:0] imm
);
  wire [6:0] opcode = instr[6:0];

  always @* begin
    case (opcode)
      // I-type 算术：移位指令的立即数字段只有 5 位（高位是 funct7）
      7'b0010011: imm = (instr[14:12] == 3'b001 || instr[14:12] == 3'b101)
                        ? {27'b0, instr[24:20]}
                        : {{20{instr[31]}}, instr[31:20]};

      // I-type: LOAD / JALR / SYSTEM(ecall,ebreak)
      7'b0000011, 7'b1100111, 7'b1110011: imm = {{20{instr[31]}}, instr[31:20]};

      // S-type: STORE
      7'b0100011: imm = {{20{instr[31]}}, instr[31:25], instr[11:7]};

      // B-type: BRANCH（最低位固定 0，总共 13 位符号扩展）
      7'b1100011: imm = {{19{instr[31]}}, instr[31], instr[7], instr[30:25], instr[11:8], 1'b0};

      // U-type: LUI / AUIPC（低 12 位补 0）
      7'b0110111, 7'b0010111: imm = {instr[31:12], 12'b0};

      // J-type: JAL（最低位固定 0，21 位符号扩展）
      7'b1101111: imm = {{11{instr[31]}}, instr[31], instr[19:12], instr[20], instr[30:21], 1'b0};

      default: imm = 32'b0;
    endcase
  end
endmodule

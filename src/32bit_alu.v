`timescale 1ns / 1ps

module alu32 (
    input [31:0] a,
    b,
    input [4:0] op,
    output reg [31:0] result,
    output reg zero,
    output reg negative,
    output reg carry,
    output reg overflow
);
  localparam OP_ADD = 5'b00000;
  localparam OP_SUB = 5'b00001;
  localparam OP_AND = 5'b00010;
  localparam OP_OR = 5'b00011;
  localparam OP_XOR = 5'b00100;
  localparam OP_SLL = 5'b00101;
  localparam OP_SRL = 5'b00110;
  localparam OP_SLT = 5'b00111;
  localparam OP_SRA = 5'b01000;
  localparam OP_SLTU = 5'b01001;
  localparam OP_MUL = 5'b01010;
  localparam OP_MULH = 5'b01011;
  localparam OP_MULHSU = 5'b01100;
  localparam OP_MULHU = 5'b01101;
  localparam OP_DIV = 5'b01110;
  localparam OP_DIVU = 5'b01111;
  localparam OP_REM = 5'b10000;
  localparam OP_REMU = 5'b10001;

  wire [63:0] prod_ss = $signed({{32{a[31]}}, a}) * $signed({{32{b[31]}}, b});
  wire [63:0] prod_su = $signed({{32{a[31]}}, a}) * $signed({32'b0, b});
  wire [63:0] prod_uu = {32'b0, a} * {32'b0, b};

  wire div0 = (b == 32'd0);
  wire ovf = (a == 32'h8000_0000) && (b == 32'hFFFF_FFFF);

  // 有符号除法/取余必须先落在 signed wire 里：
  // 若直接写在 `cond ? 无符号常量 : ($signed(a)/$signed(b))` 中，
  // 三元运算符的上下文会把整个表达式变成无符号，除法就退化成无符号除法。
  wire signed [31:0] div_s = $signed(a) / $signed(b);
  wire signed [31:0] rem_s = $signed(a) % $signed(b);
  reg [32:0] arithmetic;

  always @* begin
    result = 32'b0;
    carry = 1'b0;
    overflow = 1'b0;
    arithmetic = 33'b0;

    case (op)
      OP_ADD: begin
        arithmetic = {1'b0, a} + {1'b0, b};
        result = arithmetic[31:0];
        carry = arithmetic[32];
        overflow = (~(a[31] ^ b[31])) & (a[31] ^ result[31]);
      end
      OP_SUB: begin
        arithmetic = {1'b0, a} - {1'b0, b};
        result = arithmetic[31:0];
        carry = ~arithmetic[32];
        overflow = (a[31] ^ b[31]) & (a[31] ^ result[31]);
      end
      OP_AND: result = a & b;
      OP_OR: result = a | b;
      OP_XOR: result = a ^ b;
      OP_SLL: result = a << b[4:0];
      OP_SRL: result = a >> b[4:0];
      OP_SLT: result = ($signed(a) < $signed(b)) ? 32'd1 : 32'd0;
      OP_SRA: result = $signed(a) >>> b[4:0];
      OP_SLTU: result = (a < b) ? 32'd1 : 32'd0;
      OP_MUL: result = prod_ss[31:0];
      OP_MULH: result = prod_ss[63:32];
      OP_MULHSU: result = prod_su[63:32];
      OP_MULHU: result = prod_uu[63:32];
      OP_DIV: result = div0 ? 32'hFFFF_FFFF :
                       ovf  ? 32'h8000_0000 : div_s;
      OP_DIVU: result = div0 ? 32'hFFFF_FFFF : (a / b);
      OP_REM: result = div0 ? a : ovf ? 32'd0 : rem_s;
      OP_REMU: result = div0 ? a : (a % b);
      default: result = 32'b0;
    endcase

    zero = (result == 32'b0);
    negative = result[31];
  end
endmodule

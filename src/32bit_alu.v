`timescale 1ns/1ps

module alu32(
    input [31:0] a, b,
    input [3:0] op,
    output reg [31:0] result,
    output reg zero,
    output reg negative,
    output reg carry,
    output reg overflow
);
    localparam OP_ADD  = 4'b0000;
    localparam OP_SUB  = 4'b0001;
    localparam OP_AND  = 4'b0010;
    localparam OP_OR   = 4'b0011;
    localparam OP_XOR  = 4'b0100;
    localparam OP_SLL  = 4'b0101;
    localparam OP_SRL  = 4'b0110;
    localparam OP_SLT  = 4'b0111;
    localparam OP_SRA  = 4'b1000;
    localparam OP_SLTU = 4'b1001;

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
            OP_OR:  result = a | b;
            OP_XOR: result = a ^ b;
            OP_SLL: result = a << b[4:0];
            OP_SRL: result = a >> b[4:0];
            OP_SLT: result = ($signed(a) < $signed(b)) ? 32'd1 : 32'd0;
            OP_SRA: result = $signed(a) >>> b[4:0];
            OP_SLTU: result = (a < b) ? 32'd1 : 32'd0;
            default: result = 32'b0;
        endcase

        zero = (result == 32'b0);
        negative = result[31];
    end
endmodule

`timescale 1ns/1ps
// 8 位数码管驱动：每个字节一个数码管，位 7..0 = A,B,C,D,E,F,G,DP，1 = 点亮。
// nvboard 的 SEG 引脚是低电平点亮，所以默认取反输出。
module seg7 #(
    parameter ACTIVE_LOW = 1'b1
) (
    input  wire [31:0] d_lo,   // 数码管 0~3
    input  wire [31:0] d_hi,   // 数码管 4~7
    output wire [ 7:0] o_seg0,
    output wire [ 7:0] o_seg1,
    output wire [ 7:0] o_seg2,
    output wire [ 7:0] o_seg3,
    output wire [ 7:0] o_seg4,
    output wire [ 7:0] o_seg5,
    output wire [ 7:0] o_seg6,
    output wire [ 7:0] o_seg7
);
  wire [7:0] d0 = d_lo[7:0];
  wire [7:0] d1 = d_lo[15:8];
  wire [7:0] d2 = d_lo[23:16];
  wire [7:0] d3 = d_lo[31:24];
  wire [7:0] d4 = d_hi[7:0];
  wire [7:0] d5 = d_hi[15:8];
  wire [7:0] d6 = d_hi[23:16];
  wire [7:0] d7 = d_hi[31:24];

  assign o_seg0 = ACTIVE_LOW ? ~d0 : d0;
  assign o_seg1 = ACTIVE_LOW ? ~d1 : d1;
  assign o_seg2 = ACTIVE_LOW ? ~d2 : d2;
  assign o_seg3 = ACTIVE_LOW ? ~d3 : d3;
  assign o_seg4 = ACTIVE_LOW ? ~d4 : d4;
  assign o_seg5 = ACTIVE_LOW ? ~d5 : d5;
  assign o_seg6 = ACTIVE_LOW ? ~d6 : d6;
  assign o_seg7 = ACTIVE_LOW ? ~d7 : d7;
endmodule

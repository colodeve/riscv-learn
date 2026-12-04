`timescale 1ns/1ps
// VGA 640x480，8 位 RGB332 帧缓冲。
//
// 注意：nvboard 的 VGA 组件是"每个仿真时钟采一个像素"的流式模型
// （见 nvboard/src/vga.cpp: update_state），它不解析消隐区，只按顺序
// 填进 640x480 的纹理。因此这里每个 clk 输出一个像素、不做消隐，
// hsync/vsync/blank_n 仅作占位（接真实显示器需要标准 800x525 时序）。
module vga #(
    parameter WIDTH = 640,          // 屏幕分辨率
    parameter HEIGHT = 480,
    parameter FB_W = 320,           // 帧缓冲分辨率（2x2 放大到屏幕）
    parameter FB_H = 240,
    parameter IDX_W = 17
) (
    input  wire             clk,
    input  wire             rst_n,
    input  wire             pattern_mode,      // 1 = 内置彩格（不需要 CPU 画）
    input  wire             fb_we,
    input  wire [IDX_W-1:0] fb_idx,
    input  wire [7:0]       fb_wdata,
    output wire [7:0]       fb_rdata,
    output wire             hsync,
    output wire             vsync,
    output wire             blank_n,
    output wire [7:0]       vga_r,
    output wire [7:0]       vga_g,
    output wire [7:0]       vga_b,
    output reg  [31:0]      frame_cnt
);
  localparam NPIX = FB_W * FB_H;
  localparam CNT_W = $clog2(WIDTH);
  localparam ROW_W = $clog2(HEIGHT);

  // 帧缓冲不预置初值：Verilator 用 --x-initial fast 视作 0，
  // iverilog 下未写过的像素是 X（只影响波形观感，不影响测试）
  reg [7:0] fb[0:NPIX-1];

  assign fb_rdata = fb[fb_idx];

  always @(posedge clk) begin
    if (fb_we) fb[fb_idx] <= fb_wdata;
  end

  // 光栅扫描计数器
  reg [CNT_W-1:0] x;
  reg [ROW_W-1:0] y;

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      x <= {CNT_W{1'b0}};
      y <= {ROW_W{1'b0}};
    end else if (x == WIDTH - 1) begin
      x <= {CNT_W{1'b0}};
      y <= (y == HEIGHT - 1) ? {ROW_W{1'b0}} : y + 1'b1;
    end else begin
      x <= x + 1'b1;
    end
  end

  wire frame_end = (x == WIDTH - 1) && (y == HEIGHT - 1);

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n)          frame_cnt <= 32'd0;
    else if (frame_end)  frame_cnt <= frame_cnt + 32'd1;
  end

  // 帧缓冲索引：(y>>1) * FB_W + (x>>1)，FB_W = 320 = 256 + 64
  wire [7:0] fy = y[ROW_W-1:1];
  wire [8:0] fx = x[CNT_W-1:1];
  wire [IDX_W-1:0] pix_idx = ({{(IDX_W-8){1'b0}}, fy} << 8)
                           + ({{(IDX_W-8){1'b0}}, fy} << 6)
                           + {{(IDX_W-9){1'b0}}, fx};

  // 内置图案：彩格 + 一个随帧移动的方块
  wire [7:0] pat_color = {x[CNT_W-1:CNT_W-3], y[ROW_W-1:ROW_W-3], 2'b00};
  wire       marker    = (x[9:4] == frame_cnt[9:4]) && (y[8:4] == frame_cnt[8:4]);
  wire [7:0] pattern   = marker ? 8'hFF : pat_color;

  wire [7:0] color = pattern_mode ? pattern : fb[pix_idx];

  // RGB332 -> RGB888
  assign vga_r = {color[7:5], 5'b0};
  assign vga_g = {color[4:2], 5'b0};
  assign vga_b = {color[1:0], 6'b0};

  assign hsync   = 1'b1;   // nvboard 不解析同步信号，保持无效电平
  assign vsync   = 1'b1;
  assign blank_n = 1'b1;
endmodule

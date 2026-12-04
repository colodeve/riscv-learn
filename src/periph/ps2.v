`timescale 1ns/1ps
// PS/2 键盘接收：11 位帧（起始位 + 8 数据位 + 奇校验 + 停止位），LSB 先行。
// 输出最后一次按键的扫描码；遇到 0xF0 前缀时把下一码标记为"释放"。
module ps2_rx (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       ps2_clk,
    input  wire       ps2_dat,
    output reg  [7:0] code,
    output reg        code_valid,
    output reg        code_break,   // 1 = 松开，0 = 按下
    input  wire       ack
);
  reg [2:0] clk_sync;
  reg [2:0] dat_sync;

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      clk_sync <= 3'b111;
      dat_sync <= 3'b111;
    end else begin
      clk_sync <= {clk_sync[1:0], ps2_clk};
      dat_sync <= {dat_sync[1:0], ps2_dat};
    end
  end

  // PS/2 时钟下降沿采样数据
  wire sample = clk_sync[2] & ~clk_sync[1];

  reg [9:0] shreg;
  reg [3:0] cnt;
  reg       pending_break;

  wire [7:0] rx_code = shreg[8:1];
  wire       rx_ok   = (shreg[0] == 1'b0) && (dat_sync[1] == 1'b1) && (^shreg[9:1]);

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      shreg <= 10'd0; cnt <= 4'd0;
      code <= 8'd0; code_valid <= 1'b0; code_break <= 1'b0;
      pending_break <= 1'b0;
    end else begin
      if (ack) code_valid <= 1'b0;

      if (sample) begin
        if (cnt == 4'd10) begin
          cnt <= 4'd0;
          if (rx_ok) begin
            if (rx_code == 8'hF0) begin
              pending_break <= 1'b1;          // 释放前缀
            end else if (rx_code == 8'hE0 || rx_code == 8'hE1) begin
              pending_break <= pending_break; // 扩展前缀，忽略
            end else begin
              code          <= rx_code;
              code_break    <= pending_break;
              code_valid    <= 1'b1;
              pending_break <= 1'b0;
            end
          end
        end else begin
          shreg[cnt] <= dat_sync[1];
          cnt      <= cnt + 4'd1;
        end
      end
    end
  end
endmodule

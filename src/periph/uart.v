`timescale 1ns/1ps
// 简易 UART：8N1，一个 bit 正好 CLK_PER_BIT 个时钟。
// nvboard 的 UART 终端每 16 次 update 采样一次 TX，因此默认 16。
module uart #(
    parameter CLK_PER_BIT = 16
) (
    input  wire       clk,
    input  wire       rst_n,
    // 发送
    input  wire       tx_start,
    input  wire [7:0] tx_data,
    output reg        tx,
    output wire       tx_busy,
    // 接收
    input  wire       rx,
    output reg  [7:0] rx_data,
    output reg        rx_valid,
    input  wire       rx_ack
);
  // ---------------- 发送 ----------------
  localparam TX_IDLE = 2'd0, TX_START = 2'd1, TX_DATA = 2'd2, TX_STOP = 2'd3;

  reg [1:0] tx_state;
  reg [3:0] tx_cnt;
  reg [2:0] tx_bit;
  reg [7:0] tx_shift;

  assign tx_busy = (tx_state != TX_IDLE);

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      tx_state <= TX_IDLE; tx <= 1'b1; tx_cnt <= 4'd0; tx_bit <= 3'd0; tx_shift <= 8'd0;
    end else begin
      case (tx_state)
        TX_IDLE: begin
          tx     <= 1'b1;
          tx_cnt <= 4'd0;
          if (tx_start) begin
            tx_shift <= tx_data;
            tx_state <= TX_START;
          end
        end
        TX_START: begin
          tx <= 1'b0;
          if (tx_cnt == CLK_PER_BIT - 1) begin
            tx_cnt   <= 4'd0;
            tx_bit   <= 3'd0;
            tx       <= tx_shift[0];
            tx_state <= TX_DATA;
          end else begin
            tx_cnt <= tx_cnt + 4'd1;
          end
        end
        TX_DATA: begin
          if (tx_cnt == CLK_PER_BIT - 1) begin
            tx_cnt <= 4'd0;
            if (tx_bit == 3'd7) begin
              tx       <= 1'b1;
              tx_state <= TX_STOP;
            end else begin
              tx_bit <= tx_bit + 3'd1;
              tx     <= tx_shift[tx_bit + 3'd1];
            end
          end else begin
            tx_cnt <= tx_cnt + 4'd1;
          end
        end
        TX_STOP: begin
          tx <= 1'b1;
          if (tx_cnt == CLK_PER_BIT - 1) begin
            tx_cnt   <= 4'd0;
            tx_state <= TX_IDLE;
          end else begin
            tx_cnt <= tx_cnt + 4'd1;
          end
        end
        default: tx_state <= TX_IDLE;
      endcase
    end
  end

  // ---------------- 接收 ----------------
  localparam RX_IDLE = 2'd0, RX_DATA = 2'd1, RX_STOP = 2'd2;

  reg [1:0] rx_sync;
  reg [1:0] rx_state;
  reg [3:0] rx_cnt;
  reg [2:0] rx_bit;
  reg [7:0] rx_shift;

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) rx_sync <= 2'b11;
    else        rx_sync <= {rx_sync[0], rx};
  end

  wire rx_fall = rx_sync[1] & ~rx_sync[0];

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      rx_state <= RX_IDLE; rx_cnt <= 4'd0; rx_bit <= 3'd0;
      rx_shift <= 8'd0; rx_data <= 8'd0; rx_valid <= 1'b0;
    end else begin
      if (rx_ack) rx_valid <= 1'b0;
      case (rx_state)
        RX_IDLE: begin
          if (rx_fall) begin
            rx_state <= RX_DATA;
            rx_cnt   <= 4'd0;
            rx_bit   <= 3'd0;
          end
        end
        RX_DATA: begin
          if (rx_cnt == CLK_PER_BIT - 1) begin
            rx_cnt <= 4'd0;
            if (rx_bit == 3'd7) rx_state <= RX_STOP;
            else                rx_bit <= rx_bit + 3'd1;
          end else begin
            if (rx_cnt == CLK_PER_BIT / 2 - 1) rx_shift[rx_bit] <= rx_sync[0];
            rx_cnt <= rx_cnt + 4'd1;
          end
        end
        RX_STOP: begin
          if (rx_cnt == CLK_PER_BIT - 1) begin
            rx_cnt   <= 4'd0;
            rx_state <= RX_IDLE;
            rx_data  <= rx_shift;
            rx_valid <= 1'b1;
          end else begin
            rx_cnt <= rx_cnt + 4'd1;
          end
        end
        default: rx_state <= RX_IDLE;
      endcase
    end
  end
endmodule

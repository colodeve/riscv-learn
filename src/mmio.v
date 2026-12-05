`timescale 1ns/1ps
// MMIO 外设寄存器区（基地址 0x2000_0000，4KB 窗口）
//
//   0x00 R    {16'b0, SW[15:0]}
//   0x04 R    {27'b0, BTN[4:0]}
//   0x08 W    低 8 位 -> UART 发送字节
//   0x08 R    {30'b0, tx_busy, rx_valid}
//   0x0c R    {24'b0, rx_data}        读后清 rx_valid
//   0x10 W    低 16 位 -> LED
//   0x14 W    数码管 0~3（每字节一个）
//   0x18 W    数码管 4~7
//   0x1c R    {22'b0, ps2_break, ps2_valid, ps2_code[7:0]}  读后清 valid
//   0x20 W    bit0 -> VGA 图案模式
//   0x24 R    帧计数器（可用于动画/计时）
//
// 另支持 NEMU/AM 惯例的 0xa000_0000 别名窗口（低 8 位与上表一一对应），
// 并把 serial 的 0xa00003f8 / 0xa00003fc 分别映射到 0x08 / 0x0c：
//   0xa00003f8 W'串口发送字节'  R'{busy, rx_valid}
//   0xa00003fc R'串口接收字节'  （读后清 rx_valid）
// 这样 ysyx 的 putch（写 0xa00003f8）不改代码就能用。
module mmio (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        mmio_we,
    input  wire        mmio_re,
    input  wire [31:0] addr,
    input  wire [31:0] wdata,
    output reg  [31:0] rdata,
    // 输入设备
    input  wire [15:0] sw,
    input  wire [ 4:0] btn,
    input  wire        ps2_valid,
    input  wire        ps2_break,
    input  wire [ 7:0] ps2_code,
    input  wire        uart_tx_busy,
    input  wire        uart_rx_valid,
    input  wire [ 7:0] uart_rx_data,
    input  wire [31:0] frame_cnt,
    // 输出设备
    output reg  [15:0] led,
    output reg  [31:0] seg_lo,
    output reg  [31:0] seg_hi,
    output reg         vga_pattern,
    // 外设握手
    output reg         uart_tx_start,
    output reg  [ 7:0] uart_tx_data,
    output reg         uart_rx_ack,
    output reg         ps2_ack
);
  localparam [7:0] A_SW      = 8'h00,
                   A_BTN     = 8'h04,
                   A_UART    = 8'h08,
                   A_UART_RX = 8'h0c,
                   A_LED     = 8'h10,
                   A_SEG_LO  = 8'h14,
                   A_SEG_HI  = 8'h18,
                   A_PS2     = 8'h1c,
                   A_VGA     = 8'h20,
                   A_FRAME   = 8'h24;

  reg [7:0] reg_idx;    // 归一化后的寄存器编号

  // ---------------- UART 发送 FIFO ----------------
  // AM / RT-Thread 的 putch() 写完就走，不等 tx_busy，
  // 所以必须在这里缓冲，否则连续输出会丢字符。
  localparam TXQ_DEPTH = 16;
  reg [7:0] txq[0:TXQ_DEPTH-1];
  reg [4:0] txq_wr, txq_rd;                       // 5 位：最高位用于判满
  wire txq_empty = (txq_wr == txq_rd);
  wire txq_full  = (txq_wr[4] != txq_rd[4]) && (txq_wr[3:0] == txq_rd[3:0]);
  always @* begin
    if (addr[31:16] == 16'ha000) begin
      // NEMU/AM 别名窗口
      case (addr[15:0])
        16'h03f8: reg_idx = A_UART;       // serial: 发送 / 状态
        16'h03fc: reg_idx = A_UART_RX;    // serial: 接收
        default:  reg_idx = addr[7:0];    // 其余与本地窗口一一对应
      endcase
    end else begin
      reg_idx = addr[7:0];
    end
  end

  // ---------------- 读 ----------------
  always @* begin
    case (reg_idx)
      A_SW:      rdata = {16'b0, sw};
      A_BTN:     rdata = {27'b0, btn};
      A_UART:    rdata = {30'b0, uart_tx_busy, uart_rx_valid};
      A_UART_RX: rdata = {24'b0, uart_rx_data};
      A_PS2:     rdata = {22'b0, ps2_break, ps2_valid, ps2_code};
      A_FRAME:   rdata = frame_cnt;
      default:   rdata = 32'b0;
    endcase
  end

  // ---------------- 写 ----------------
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      led          <= 16'd0;
      seg_lo       <= 32'd0;
      seg_hi       <= 32'd0;
      vga_pattern  <= 1'b0;
      uart_tx_data  <= 8'd0;
      txq_wr        <= 5'd0;
    end else begin
      if (mmio_we) begin
        case (reg_idx)
          A_UART: begin
            if (!txq_full) begin
              txq[txq_wr[3:0]] <= wdata[7:0];
              txq_wr           <= txq_wr + 5'd1;
            end
          end
          A_LED:    led         <= wdata[15:0];
          A_SEG_LO: seg_lo      <= wdata;
          A_SEG_HI: seg_hi      <= wdata;
          A_VGA:    vga_pattern <= wdata[0];
          default: ;
        endcase
      end
    end
  end

  // ---------------- UART 发送：从 FIFO 取字节交给 uart 模块 ----------------
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      uart_tx_start <= 1'b0;
      txq_rd        <= 5'd0;
    end else begin
      uart_tx_start <= 1'b0;
      if (!txq_empty && !uart_tx_busy && !uart_tx_start) begin
        uart_tx_data  <= txq[txq_rd[3:0]];
        txq_rd        <= txq_rd + 5'd1;
        uart_tx_start <= 1'b1;
      end
    end
  end

  // ---------------- 读握手（清状态位） ----------------
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      uart_rx_ack <= 1'b0;
      ps2_ack     <= 1'b0;
    end else begin
      uart_rx_ack <= mmio_re && (reg_idx == A_UART_RX);
      ps2_ack     <= mmio_re && (reg_idx == A_PS2);
    end
  end
endmodule

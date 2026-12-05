`timescale 1ns/1ps
// 完整 SoC：RV32I 单周期核 + imem + dmem + MMIO + nvboard 全部外设
//
// 地址空间（MEM_BASE 可配置，默认 0x0000_0000）
//   MEM_BASE            指令存储器 imem（MEM_WORDS 个字 = MEM_WORDS*4 字节）
//   MEM_BASE            数据存储器 dmem（与 imem 独立，哈佛结构）
//   0x2000_0000         MMIO 寄存器（见 mmio.v，4KB 窗口）
//   0xa000_0000         MMIO 别名窗口（NEMU/AM 惯例：0xa00003f8 = 串口）
//   0x3000_0000         VGA 帧缓冲（640x480，每个字低 8 位 = RGB332）
//
// 接 NEMU/AM 时把 MEM_BASE 设成 32'h8000_0000，程序即可按 ysyx 默认链接脚本运行。
module soc_top #(
    parameter [31:0] MEM_BASE  = 32'h0000_0000,
    parameter        MEM_WORDS = 4096,         // 16KB 默认（约 4K 条指令）
    parameter        INIT_FILE = "apps/demo.hex",
    parameter        CORE_PIPE = 0,       // 0 = 多周期 rv32i_core, 1 = 五级流水 rv32i_pipe
    parameter        UART_CLK_PER_BIT = 16   // nvboard 采样率；仿真可设 1 提速
) (
    input  wire        clk,
    input  wire        rst_n,
    // 输入外设
    input  wire [15:0] sw,
    input  wire [ 4:0] btn,
    input  wire        uart_rx,
    input  wire        ps2_clk,
    input  wire        ps2_dat,
    // 输出外设
    output wire [15:0] led,
    output wire [ 7:0] seg0,
    output wire [ 7:0] seg1,
    output wire [ 7:0] seg2,
    output wire [ 7:0] seg3,
    output wire [ 7:0] seg4,
    output wire [ 7:0] seg5,
    output wire [ 7:0] seg6,
    output wire [ 7:0] seg7,
    output wire        uart_tx,
    output wire        vga_hsync,
    output wire        vga_vsync,
    output wire        vga_blank_n,
    output wire [ 7:0] vga_r,
    output wire [ 7:0] vga_g,
    output wire [ 7:0] vga_b,
    // 调试观察口（回归/波形用，可接常 0）
    input  wire [ 4:0] dbg_reg_addr,
    output wire [31:0] dbg_reg_data,
    input  wire [31:0] dbg_dmem_addr,
    output wire [31:0] dbg_dmem_data,
    // 调试：核的 PC / 停机标志（不接也行）
    output wire [31:0] core_pc,
    output wire        core_halt,
    output wire [31:0] core_instret
);
  // ---------------- CPU ----------------
  wire [31:0] imem_addr, imem_rdata;
  wire [31:0] dmem_addr, dmem_wdata, dmem_rdata;
  wire        dmem_we, dmem_re;
  wire [ 2:0] dmem_f3;

  // 目前所有存储/外设都是单拍响应；将来接 UART/CAN 等慢速设备时，
  // 在这里根据“当前访问的是谁”拉低 dmem_ready 即可。
  wire dmem_ready = 1'b1;

  // CLINT 输出（在下面实例化，这里先声明，供核的中断输入使用）
  wire [31:0] clint_rdata;
  wire        clint_mtip;
  wire [63:0] clint_mtime;
  wire [31:0] core_mip = {24'd0, clint_mtip, 7'd0};   // bit7 = MTIP

  generate
    if (CORE_PIPE) begin : g_pipe
      rv32i_pipe #(.RESET_PC(MEM_BASE)) u_core (
          .clk(clk), .rst_n(rst_n),
          .imem_addr(imem_addr), .imem_rdata(imem_rdata),
          .dmem_addr(dmem_addr), .dmem_wdata(dmem_wdata),
          .dmem_we(dmem_we), .dmem_re(dmem_re), .dmem_f3(dmem_f3),
          .dmem_rdata(dmem_rdata), .dmem_ready(dmem_ready),
          .mip_i(core_mip),
          .pc_out(core_pc),
          .halt_out(core_halt),
          .instret_o(core_instret),
          .dbg_reg_addr(dbg_reg_addr), .dbg_reg_data(dbg_reg_data)
      );
    end else begin : g_mc
      rv32i_core #(.RESET_PC(MEM_BASE)) u_core (
          .clk(clk), .rst_n(rst_n),
          .imem_addr(imem_addr), .imem_rdata(imem_rdata),
          .dmem_addr(dmem_addr), .dmem_wdata(dmem_wdata),
          .dmem_we(dmem_we), .dmem_re(dmem_re), .dmem_f3(dmem_f3),
          .dmem_rdata(dmem_rdata), .dmem_ready(dmem_ready),
          .mip_i(core_mip),
          .pc_out(core_pc),
          .halt_out(core_halt),
          .instret_o(core_instret),
          .dbg_reg_addr(dbg_reg_addr), .dbg_reg_data(dbg_reg_data)
      );
    end
  endgenerate

  // ---------------- 地址译码 ----------------
  // 存储区相对 MEM_BASE 偏移；MMIO 支持本地 0x2000 窗口和 NEMU 0xa000 别名窗口
  localparam [31:0] MEM_BYTES = MEM_WORDS * 4;
  wire [31:0] imem_off = imem_addr - MEM_BASE;
  wire [31:0] dmem_off = dmem_addr - MEM_BASE;
  wire imem_hit = (imem_off < MEM_BYTES);
  wire dmem_hit = (dmem_off < MEM_BYTES);
  wire is_clint = (dmem_addr[31:16] == 16'ha000) &&
                  (dmem_addr[15:0] == 16'h0048 || dmem_addr[15:0] == 16'h004c ||
                   dmem_addr[15:0] == 16'h4000 || dmem_addr[15:0] == 16'h4004);
  wire is_io    = ((dmem_addr[31:16] == 16'h2000) || (dmem_addr[31:16] == 16'ha000)) &&
                  !is_clint;
  wire is_vram  = ((dmem_addr & 32'hF000_0000) == 32'h3000_0000);

  // ---------------- 指令存储器 ----------------
  wire [31:0] rom_rdata;
  imem #(
      .WORDS(MEM_WORDS),
      .INIT_FILE(INIT_FILE)
  ) u_imem (
      .pc(imem_off),
      .instr(rom_rdata)
  );
  // 越界时返回 nop，避免读到存储器回绕出来的垃圾指令
  assign imem_rdata = imem_hit ? rom_rdata : 32'h0000_0013;

  // ---------------- 数据存储器 ----------------
  wire [31:0] ram_rdata;
  dmem #(
      .WORDS(MEM_WORDS),
      .INIT_FILE(INIT_FILE)
  ) u_dmem (
      .clk(clk),
      .mem_write(dmem_we & dmem_hit & ~is_io & ~is_vram & ~is_clint),
      .funct3(dmem_f3),
      .addr(dmem_off),
      .store_data(dmem_wdata),
      .load_data(ram_rdata),
      .dbg_addr(dbg_dmem_addr - MEM_BASE),
      .dbg_data(dbg_dmem_data)
  );

  // ---------------- CLINT（mtime / mtimecmp -> MTIP） ----------------
  clint u_clint (
      .clk(clk),
      .rst_n(rst_n),
      .addr(dmem_addr),
      .we(dmem_we && is_clint),
      .wdata(dmem_wdata),
      .rdata(clint_rdata),
      .hit(),
      .mtip(clint_mtip),
      .mtime_o(clint_mtime)
  );

  // ---------------- MMIO ----------------
  wire [31:0] io_rdata;
  wire [15:0] led_o;
  wire [31:0] seg_lo, seg_hi;
  wire        vga_pattern;
  wire        uart_tx_start, uart_rx_ack, ps2_ack;
  wire [ 7:0] uart_tx_data, uart_rx_data;
  wire        uart_tx_busy, uart_rx_valid;
  wire        ps2_valid, ps2_break;
  wire [ 7:0] ps2_code;
  wire [31:0] frame_cnt;

  mmio u_mmio (
      .clk(clk),
      .rst_n(rst_n),
      .mmio_we(dmem_we & is_io),
      .mmio_re(dmem_re & is_io),
      .addr(dmem_addr),
      .wdata(dmem_wdata),
      .rdata(io_rdata),
      .sw(sw),
      .btn(btn),
      .ps2_valid(ps2_valid),
      .ps2_break(ps2_break),
      .ps2_code(ps2_code),
      .uart_tx_busy(uart_tx_busy),
      .uart_rx_valid(uart_rx_valid),
      .uart_rx_data(uart_rx_data),
      .frame_cnt(frame_cnt),
      .led(led_o),
      .seg_lo(seg_lo),
      .seg_hi(seg_hi),
      .vga_pattern(vga_pattern),
      .uart_tx_start(uart_tx_start),
      .uart_tx_data(uart_tx_data),
      .uart_rx_ack(uart_rx_ack),
      .ps2_ack(ps2_ack)
  );

  assign led = led_o;

  // ---------------- 外设 ----------------
  uart #(
      .CLK_PER_BIT(UART_CLK_PER_BIT)
  ) u_uart (
      .clk(clk),
      .rst_n(rst_n),
      .tx_start(uart_tx_start),
      .tx_data(uart_tx_data),
      .tx(uart_tx),
      .tx_busy(uart_tx_busy),
      .rx(uart_rx),
      .rx_data(uart_rx_data),
      .rx_valid(uart_rx_valid),
      .rx_ack(uart_rx_ack)
  );

  ps2_rx u_ps2 (
      .clk(clk),
      .rst_n(rst_n),
      .ps2_clk(ps2_clk),
      .ps2_dat(ps2_dat),
      .code(ps2_code),
      .code_valid(ps2_valid),
      .code_break(ps2_break),
      .ack(ps2_ack)
  );

  seg7 u_seg7 (
      .d_lo(seg_lo),
      .d_hi(seg_hi),
      .o_seg0(seg0),
      .o_seg1(seg1),
      .o_seg2(seg2),
      .o_seg3(seg3),
      .o_seg4(seg4),
      .o_seg5(seg5),
      .o_seg6(seg6),
      .o_seg7(seg7)
  );

  wire [7:0] vram_rdata;

  vga u_vga (
      .clk(clk),
      .rst_n(rst_n),
      .pattern_mode(vga_pattern),
      .fb_we(dmem_we & is_vram),
      .fb_idx(dmem_addr[18:2]),
      .fb_wdata(dmem_wdata[7:0]),
      .fb_rdata(vram_rdata),
      .hsync(vga_hsync),
      .vsync(vga_vsync),
      .blank_n(vga_blank_n),
      .vga_r(vga_r),
      .vga_g(vga_g),
      .vga_b(vga_b),
      .frame_cnt(frame_cnt)
  );

  // ---------------- 读数据选择 ----------------
  assign dmem_rdata = is_clint ? clint_rdata
                    : is_io    ? io_rdata
                    : is_vram  ? {24'b0, vram_rdata}
                    : dmem_hit ? ram_rdata
                               : 32'b0;
endmodule

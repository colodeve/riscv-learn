`timescale 1ns/1ps
// 供 Verilator 使用的顶层包装：只把"驱动/观察"需要的信号引到端口上，
// 外设输入固定为无效电平（回归不需要按键/串口输入）。
// C++ 侧（sim/veri/main.cpp）负责产生时钟、检测 halt、dump 寄存器/内存。
module tb_top #(
    parameter [31:0] MEM_BASE  = 32'd0,
    parameter        MEM_WORDS = 1024,
    parameter        CORE_PIPE = 0
) (
    input  wire        clk,
    input  wire        rst_n,
    input  wire [ 4:0] dbg_reg_addr,
    output wire [31:0] dbg_reg_data,
    input  wire [31:0] dbg_dmem_addr,
    output wire [31:0] dbg_dmem_data,
    output wire [31:0] core_pc,
    output wire        core_halt,
    output wire [31:0] core_instret
);
  soc_top #(
      .MEM_BASE (MEM_BASE),
      .MEM_WORDS(MEM_WORDS),
      .INIT_FILE("apps/demo.hex"),
      .CORE_PIPE(CORE_PIPE)
  ) dut (
      .clk(clk),
      .rst_n(rst_n),
      .sw(16'd0),
      .btn(5'd0),
      .uart_rx(1'b1),
      .ps2_clk(1'b1),
      .ps2_dat(1'b1),
      .led(),
      .seg0(), .seg1(), .seg2(), .seg3(),
      .seg4(), .seg5(), .seg6(), .seg7(),
      .uart_tx(),
      .vga_hsync(), .vga_vsync(), .vga_blank_n(),
      .vga_r(), .vga_g(), .vga_b(),
      .dbg_reg_addr(dbg_reg_addr),
      .dbg_reg_data(dbg_reg_data),
      .dbg_dmem_addr(dbg_dmem_addr),
      .dbg_dmem_data(dbg_dmem_data),
      .core_pc(core_pc),
      .core_halt(core_halt),
      .core_instret(core_instret)
  );
endmodule

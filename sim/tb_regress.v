`timescale 1ns/1ps
// 通用回归 TB：跑任意 hex，等 ecall halt，然后打印寄存器 x1..x31 和 dmem[0..15]
// 输出格式固定，供 tools/regress.py 解析：
//   HALT pc=<hex> cycles=<dec>
//   REG x<idx> <hex>
//   MEM <byte_off> <hex>
//   TIMEOUT pc=<hex> cycles=<dec>
module tb_regress;
  parameter MAX_CYC  = 2000000;
  parameter USE_PIPE = 0;

  reg clk = 0;
  always #5 clk = ~clk;

  reg         rst_n     = 0;
  reg  [15:0] sw        = 16'd0;
  reg  [ 4:0] btn       = 5'd0;
  reg         uart_rx   = 1'b1;
  reg         ps2_clk   = 1'b1;
  reg         ps2_dat   = 1'b1;
  reg  [ 4:0] dbg_reg_addr  = 5'd0;
  reg  [31:0] dbg_dmem_addr = 32'd0;

  wire [15:0] led;
  wire [ 7:0] seg0, seg1, seg2, seg3, seg4, seg5, seg6, seg7;
  wire        uart_tx, vga_hsync, vga_vsync, vga_blank_n;
  wire [ 7:0] vga_r, vga_g, vga_b;
  wire [31:0] dbg_reg_data, dbg_dmem_data;

  integer cyc;
  integer i;

  soc_top #(
      .MEM_WORDS(1024),
      .CORE_PIPE(USE_PIPE)
  ) dut (
      .clk(clk),
      .rst_n(rst_n),
      .sw(sw),
      .btn(btn),
      .uart_rx(uart_rx),
      .ps2_clk(ps2_clk),
      .ps2_dat(ps2_dat),
      .led(led),
      .seg0(seg0), .seg1(seg1), .seg2(seg2), .seg3(seg3),
      .seg4(seg4), .seg5(seg5), .seg6(seg6), .seg7(seg7),
      .uart_tx(uart_tx),
      .vga_hsync(vga_hsync), .vga_vsync(vga_vsync), .vga_blank_n(vga_blank_n),
      .vga_r(vga_r), .vga_g(vga_g), .vga_b(vga_b),
      .dbg_reg_addr(dbg_reg_addr),
      .dbg_reg_data(dbg_reg_data),
      .dbg_dmem_addr(dbg_dmem_addr),
      .dbg_dmem_data(dbg_dmem_data)
  );

  initial begin
    #30 rst_n = 1;

    cyc = 0;
    while (dut.core_halt !== 1'b1 && cyc < MAX_CYC) begin
      @(posedge clk);
      cyc = cyc + 1;
    end

    if (dut.core_halt !== 1'b1) begin
      $display("TIMEOUT pc=%h cycles=%0d", dut.core_pc, cyc);
      $finish;
    end

    $display("HALT pc=%h cycles=%0d", dut.core_pc, cyc);
    $display("INSTR %0d", dut.core_instret);

    for (i = 1; i < 32; i = i + 1) begin
      dbg_reg_addr = i[4:0];
      #1;
      $display("REG x%0d %08x", i, dbg_reg_data);
    end

    for (i = 0; i < 16; i = i + 1) begin
      dbg_dmem_addr = i * 4;
      #1;
      $display("MEM %08x %08x", i * 4, dbg_dmem_data);
    end

    $finish;
  end
endmodule

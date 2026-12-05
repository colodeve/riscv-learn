`timescale 1ns/1ps
// ELF 端到端测试：满足以下条件才算通过
//   1) 程序从 0x8000_0000 取指（ELF 的 LMA）
//   2) 串口（0xa00003f8）输出 "ELF OK\n"
//   3) .bss / .data 里的计算结果正确（g_counter == sum(i*i, i<16) == 1240）
//   4) ebreak 停机
//
// 用法: vvp sim/elf_test.vvp +hex=apps/elf_demo/hello.hex
module tb_elf;
  reg clk = 0;
  always #5 clk = ~clk;

  reg         rst_n = 0;
  reg  [15:0] sw    = 16'd0;
  reg  [ 4:0] btn   = 5'd0;
  reg         uart_rx = 1'b1, ps2_clk = 1'b1, ps2_dat = 1'b1;
  reg  [ 4:0] dbg_reg_addr  = 5'd0;
  reg  [31:0] dbg_dmem_addr = 32'd0;

  wire [15:0] led;
  wire [ 7:0] seg0, seg1, seg2, seg3, seg4, seg5, seg6, seg7;
  wire        uart_tx, vga_hsync, vga_vsync, vga_blank_n;
  wire [ 7:0] vga_r, vga_g, vga_b;
  wire [31:0] dbg_reg_data, dbg_dmem_data;

  soc_top #(
      .MEM_BASE (32'h8000_0000),
      .MEM_WORDS(8192),                 // 32KB
      .INIT_FILE("apps/elf_demo/hello.hex"),
      .CORE_PIPE(1)
  ) dut (
      .clk(clk), .rst_n(rst_n), .sw(sw), .btn(btn),
      .uart_rx(uart_rx), .ps2_clk(ps2_clk), .ps2_dat(ps2_dat),
      .led(led),
      .seg0(seg0), .seg1(seg1), .seg2(seg2), .seg3(seg3),
      .seg4(seg4), .seg5(seg5), .seg6(seg6), .seg7(seg7),
      .uart_tx(uart_tx),
      .vga_hsync(vga_hsync), .vga_vsync(vga_vsync), .vga_blank_n(vga_blank_n),
      .vga_r(vga_r), .vga_g(vga_g), .vga_b(vga_b),
      .dbg_reg_addr(dbg_reg_addr), .dbg_reg_data(dbg_reg_data),
      .dbg_dmem_addr(dbg_dmem_addr), .dbg_dmem_data(dbg_dmem_data)
  );

  // ---------------- 串口接收（8N1，16 个时钟 1 位）----------------
  localparam integer CLK_PER_BIT = 16;
  localparam integer BIT_NS      = CLK_PER_BIT * 10;   // 时钟周期 10ns

  reg [7:0] rxbuf[0:63];
  integer   nchars = 0;

  always begin
    @(negedge uart_tx);                  // 起始位
    #(BIT_NS * 3 / 2);                   // 跳到 bit0 中点
    begin : recv
      integer b;
      reg [7:0] byte_rx;
      for (b = 0; b < 8; b = b + 1) begin
        byte_rx[b] = uart_tx;
        #(BIT_NS);
      end
      if (nchars < 64) begin
        rxbuf[nchars] = byte_rx;
        nchars = nchars + 1;
      end
    end
  end

  integer cyc = 0;
  integer i;
  integer fail = 0;
  reg [7:0] expect_str[0:6];

  initial begin
    expect_str[0] = "E"; expect_str[1] = "L"; expect_str[2] = "F";
    expect_str[3] = " "; expect_str[4] = "O"; expect_str[5] = "K";
    expect_str[6] = 8'h0a;   // '\n'

    #30 rst_n = 1;
    while (dut.core_halt !== 1'b1 && cyc < 200000) begin
      @(posedge clk);
      cyc = cyc + 1;
    end

    if (dut.core_halt !== 1'b1) begin
      $display("FAIL: 未停机 (pc=%h)", dut.core_pc);
      $fatal(1);
    end
    #2000;   // 等最后一个字节发完

    if (dut.core_pc < 32'h8000_0000) begin
      $display("FAIL: pc=%h 不在 0x8000_0000 段", dut.core_pc);
      fail = fail + 1;
    end

    // 串口字符串
    if (nchars != 7) begin
      $display("FAIL: 串口收到 %0d 字节（期望 7）", nchars);
      fail = fail + 1;
    end else begin
      for (i = 0; i < 7; i = i + 1) begin
        if (rxbuf[i] !== expect_str[i]) begin
          $display("FAIL: 第 %0d 字节 = %h（期望 %h）", i, rxbuf[i], expect_str[i]);
          fail = fail + 1;
        end
      end
    end

    // 计算结果：g_counter 在 0x8000_00a8
    dbg_dmem_addr = 32'h8000_00a8;
    #1;
    if (dbg_dmem_data !== 32'd1240) begin
      $display("FAIL: g_counter=%0d（期望 1240）", dbg_dmem_data);
      fail = fail + 1;
    end

    if (fail == 0)
      $display("PASS: ELF 端到端通过（0x8000_0000 取指 / 串口 \"ELF OK\" / .bss 计算 / ebreak 停机，%0d 拍）", cyc);
    else
      $display("FAIL: %0d 项不通过", fail);
    $finish;
  end
endmodule

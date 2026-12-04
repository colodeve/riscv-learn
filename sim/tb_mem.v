`timescale 1ns/1ps
// 访存宽度 + lui/auipc 测试
//
//   0x00 addi x1,x0,0x7F      x1 = 0x0000007F
//   0x04 addi x2,x0,0x80      x2 = 0x00000080
//   0x08 sw   x0,0(x0)        dmem[0] = 0
//   0x0c sb   x1,0(x0)        dmem[0] = 0x0000007F   (字节 0)
//   0x10 sb   x2,1(x0)        dmem[0] = 0x0000807F   (字节 1)
//   0x14 lb   x5,1(x0)        x5 = 0xFFFFFF80 符号扩展
//   0x18 lbu  x6,1(x0)        x6 = 0x00000080 零扩展
//   0x1c lh   x3,0(x0)        x3 = 0xFFFF807F 符号扩展
//   0x20 lhu  x4,0(x0)        x4 = 0x0000807F 零扩展
//   0x24 lw   x7,0(x0)        x7 = 0x0000807F
//   0x28 addi x8,x0,0x123     x8 = 0x00000123
//   0x2c sh   x8,2(x0)        dmem[0] = 0x0123807F   (高半字)
//   0x30 lw   x9,0(x0)        x9 = 0x0123807F
//   0x34 lhu  x10,2(x0)       x10 = 0x00000123
//   0x38 lb   x13,3(x0)       x13 = 0x00000001
//   0x3c lui  x11,0x12345     x11 = 0x12345000
//   0x40 addi x11,x11,0x678   x11 = 0x12345678
//   0x44 auipc x12,0          x12 = 0x44 (本指令地址)
//   0x48 jal  x0,0            结束自循环
module tb_mem;
  reg clk = 0;
  always #5 clk = ~clk;

  reg         rst_n = 0;
  reg  [31:0] dbg_dmem_addr = 32'd0;
  reg  [ 4:0] dbg_reg_addr  = 5'd0;
  wire [31:0] dbg_dmem_data, dbg_reg_data;
  wire [31:0] core_pc;
  wire        core_halt;
  wire [31:0] core_instret;

  integer fails;

  rv32i_single_cycle dut (
      .clk(clk),
      .rst_n(rst_n),
      .dbg_dmem_addr(dbg_dmem_addr),
      .dbg_dmem_data(dbg_dmem_data),
      .dbg_reg_addr(dbg_reg_addr),
      .dbg_reg_data(dbg_reg_data),
      .core_pc(core_pc),
      .core_halt(core_halt),
      .core_instret(core_instret)
  );

  initial begin
    #2000;
    $fatal(1, "TIMEOUT: pc=%h", dut.core_pc);
  end

  task check_reg;
    input [4:0]  addr;
    input [31:0] exp;
    begin
      dbg_reg_addr = addr;
      #1;
      if (dbg_reg_data !== exp) begin
        $display("FAIL: x%0d = %h, expected %h", addr, dbg_reg_data, exp);
        fails = fails + 1;
      end else begin
        $display("ok  : x%0d = %h", addr, dbg_reg_data);
      end
    end
  endtask

  initial begin
    fails = 0;
    $dumpfile("sim/mem.vcd");
    $dumpvars(0, tb_mem);

    #12 rst_n = 1;

    wait (dut.core_pc == 32'h0000_0048);
    repeat (2) @(posedge clk);
    #1;

    check_reg(5'd1,  32'h0000007f);   // sb 存进去的正数字节
    check_reg(5'd2,  32'h00000080);
    check_reg(5'd5,  32'hffffff80);   // lb  1(x0) 符号扩展
    check_reg(5'd6,  32'h00000080);   // lbu 1(x0) 零扩展
    check_reg(5'd3,  32'hffff807f);   // lh  0(x0) 符号扩展
    check_reg(5'd4,  32'h0000807f);   // lhu 0(x0) 零扩展
    check_reg(5'd7,  32'h0000807f);   // lw  0(x0)
    check_reg(5'd8,  32'h00000123);
    check_reg(5'd9,  32'h0123807f);   // sh 到高半字后再 lw
    check_reg(5'd10, 32'h00000123);   // lhu 2(x0)
    check_reg(5'd13, 32'h00000001);   // lb  3(x0)
    check_reg(5'd11, 32'h12345678);   // lui + addi
    check_reg(5'd12, 32'h00000044);   // auipc 得到自身地址

    dbg_dmem_addr = 32'd0;
    #1;
    if (dbg_dmem_data !== 32'h0123807f) begin
      $display("FAIL: dmem[0] = %h, expected 0123807f", dbg_dmem_data);
      fails = fails + 1;
    end else begin
      $display("ok  : dmem[0] = %h", dbg_dmem_data);
    end

    if (fails == 0) $display("PASS: 字节/半字访存 + lui/auipc 全部正确");
    else            $fatal(1, "%0d 项检查失败", fails);
    $finish;
  end
endmodule

`timescale 1ns/1ps
// 单周期核测试程序：计算 1 + 2 + ... + 10 = 55
//
//   0x00 addi x1,x0,0      sum = 0
//   0x04 addi x2,x0,10     i = 10
//   0x08 add  x1,x1,x2     loop: sum += i
//   0x0c addi x2,x2,-1     i--
//   0x10 bne  x2,x0,-8     if (i != 0) goto loop
//   0x14 jal  x5,12        跳到 0x20 的子程序, x5 = 0x18 (测试 pc+4 写回)
//   0x18 lw   x3,0(x0)     x3 = dmem[0]
//   0x1c jal  x0,0         结束: 自循环
//   0x20 sw   x1,0(x0)     子程序: dmem[0] = sum
//   0x24 jalr x0,0(x5)     返回到 x5 (测试 jalr)
module tb_single;
  reg clk = 0;
  always #5 clk = ~clk;

  reg         rst_n = 0;
  reg  [31:0] dbg_dmem_addr = 32'd0;
  reg  [ 4:0] dbg_reg_addr  = 5'd0;
  wire [31:0] dbg_dmem_data, dbg_reg_data;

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

  // 超时保护：程序应在 100 拍内结束
  initial begin
    #2000;
    $fatal(1, "TIMEOUT: 程序没有到达结束地址 0x1c (pc=%h)", dut.core_pc);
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
    $dumpfile("sim/single.vcd");
    $dumpvars(0, tb_single);

    #12 rst_n = 1;

    wait (dut.core_pc == 32'h0000_001c);   // 等程序走到结尾自循环
    repeat (2) @(posedge clk);
    #1;

    check_reg(5'd1, 32'd55);          // sum
    check_reg(5'd2, 32'd0);           // i 递减到 0
    check_reg(5'd3, 32'd55);          // lw 读回的结果
    check_reg(5'd5, 32'h18);          // jal 写回的 pc+4

    dbg_dmem_addr = 32'd0;
    #1;
    if (dbg_dmem_data !== 32'd55) begin
      $display("FAIL: dmem[0] = %h, expected 37", dbg_dmem_data);
      fails = fails + 1;
    end else begin
      $display("ok  : dmem[0] = %h", dbg_dmem_data);
    end

    if (fails == 0) $display("PASS: 1..10 累加 = 55, branch/jal/jalr/load/store 全部正确");
    else            $fatal(1, "%0d 项检查失败", fails);
    $finish;
  end
endmodule

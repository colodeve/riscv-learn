`timescale 1ns/1ps
// SoC 集成测试：不依赖 nvboard，纯 Verilog 检查
//   - SW -> LED / SEG0..3
//   - UART 输出 "Hello, RV32I!\n"
//   - VGA 像素流（图案模式 + 帧缓冲渐变）
module tb_soc;
  parameter USE_PIPE = 0;   // 1 = 用五级流水线核
  reg clk = 0;
  always #5 clk = ~clk;

  reg         rst_n = 0;
  reg  [15:0] sw = 16'hA5A5;
  reg  [ 4:0] btn = 5'b00011;
  reg         uart_rx = 1'b1;
  reg         ps2_clk = 1'b1;
  reg         ps2_dat = 1'b1;
  reg  [ 4:0] dbg_reg_addr = 5'd0;

  wire [15:0] led;
  wire [ 7:0] seg0, seg1, seg2, seg3, seg4, seg5, seg6, seg7;
  wire        uart_tx;
  wire        vga_hsync, vga_vsync, vga_blank_n;
  wire [ 7:0] vga_r, vga_g, vga_b;
  wire [31:0] dbg_reg_data;
  reg  [31:0] dbg_dmem_addr = 32'd0;
  wire [31:0] dbg_dmem_data;
  wire [31:0] core_pc;
  wire        core_halt;
  wire [31:0] core_instret;

  soc_top #(
      .MEM_WORDS(1024),
      .INIT_FILE("apps/soc_smoke.hex"),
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
      .dbg_dmem_data(dbg_dmem_data),
      .core_pc(core_pc),
      .core_halt(core_halt),
      .core_instret(core_instret)
  );

  // ---------------- UART 接收模型 ----------------
  localparam CPB = 16;
  reg [7:0] msg [0:31];
  integer   msg_len = 0;
  reg prev_tx = 1'b1;
  integer st = 0, cnt = 0, bidx = 0;
  reg [7:0] sh = 0;

  always @(posedge clk) begin
    prev_tx <= uart_tx;
    case (st)
      0: if (prev_tx && !uart_tx) begin st <= 1; cnt <= 0; end          // 等起始位
      1: if (cnt == CPB-1) begin cnt <= 0; bidx <= 0; st <= 2; end      // 跳过起始位
         else cnt <= cnt + 1;
      2: begin                                                          // 8 个数据位
           if (cnt == CPB-1) begin
             cnt <= 0;
             if (bidx == 7) st <= 3; else bidx <= bidx + 1;
           end else begin
             if (cnt == 6) sh[bidx] <= uart_tx;                          // 位中点采样
             cnt <= cnt + 1;
           end
         end
      3: if (cnt == CPB-1) begin                                        // 停止位
           cnt <= 0; st <= 0;
           if (msg_len < 32) begin msg[msg_len] = sh; msg_len = msg_len + 1; end
         end else cnt <= cnt + 1;
    endcase
  end

  // ---------------- VGA 像素统计 ----------------
  integer pix_cnt = 0;
  integer last_r = -1;
  integer r_changes = 0;

  always @(posedge clk) begin
    pix_cnt = pix_cnt + 1;
    if (vga_r !== last_r) begin
      r_changes = r_changes + 1;
      last_r = vga_r;
    end
  end

  // ---------------- 主流程 ----------------
  integer cyc = 0;
  integer k;

  initial begin
    $dumpfile("sim/soc.vcd");
    $dumpvars(1, tb_soc);              // 只 dump TB 顶层，避免把帧缓冲写进 VCD

    #30 rst_n = 1;

    // 等 UART 收满 15 个字符（超时 4M 拍）
    while (msg_len < 14 && cyc < 4000000) begin
      @(posedge clk);
      cyc = cyc + 1;
    end

    if (msg_len < 14) begin
      $display("FAIL: UART 只收到 %0d 个字符", msg_len);
      $fatal(1, "UART timeout");
    end
    $display("UART 收到 %0d 字节:", msg_len);
    $write("  \"");
    for (k = 0; k < msg_len; k = k + 1) $write("%c", msg[k]);
    $write("\"\n");

    if (msg[0] !== "H" || msg[1] !== "e" || msg[2] !== "l" || msg[3] !== "l" ||
        msg[4] !== "o" || msg[5] !== "," || msg[6] !== " " ||
        msg[7] !== "R" || msg[8] !== "V" || msg[9] !== "3" ||
        msg[10] !== "2" || msg[11] !== "I" || msg[12] !== "!" || msg[13] !== 8'h0a)
      $fatal(1, "UART 字符串不匹配");

    // 等主循环把 LED 写成 SW（填充帧缓冲需要约 250 万拍）
    cyc = 0;
    while (led !== sw && cyc < 8000000) begin
      @(posedge clk);
      cyc = cyc + 1;
    end
    if (led !== sw) begin
      $display("FAIL: 等不到 LED=SW (pc=%h)", dut.core_pc);
      $fatal(1, "主循环未运行");
    end
    $display("ok  : 进入主循环 (用了 %0d 拍)", cyc);
    // 等 SEG0..3 被写（hex4 是 4 位数循环解码，约数百拍）
    cyc = 0;
    while (seg0 === 8'hff && cyc < 4000) begin
      @(posedge clk);
      cyc = cyc + 1;
    end

    if (led !== sw) begin
      $display("FAIL: LED=%h, SW=%h", led, sw);
      $fatal(1, "LED 未跟随 SW");
    end
    $display("ok  : LED = SW = %h", led);

    // SW = 0xA5A5 -> SEG0..3 = '5','A','5','A' 的段码取反
    if (seg0 !== 8'h49 || seg1 !== 8'h11 || seg2 !== 8'h49 || seg3 !== 8'h11) begin
      $display("FAIL: seg0..3 = %h %h %h %h", seg0, seg1, seg2, seg3);
      $fatal(1, "数码管解码错误");
    end
    $display("ok  : SEG0..3 = %h %h %h %h ('5','A','5','A')", seg0, seg1, seg2, seg3);

    if (r_changes < 10) begin
      $display("FAIL: VGA 像素流变化太少 (%0d)", r_changes);
      $fatal(1, "VGA 输出异常");
    end
    $display("ok  : VGA 像素流正常 (%0d 次颜色变化)", r_changes);

    $display("PASS: SoC 集成测试通过（LED/SW/SEG/UART/VGA）");
    $finish;
  end
endmodule

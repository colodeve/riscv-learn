`timescale 1ns / 1ps

module dmem #(
    parameter WORDS = 1024,
    parameter INIT_FILE = ""     // 与 imem 加载同一份镜像：.rodata/.data 才能被 lbu/lw 读到
) (
    input  wire        clk,
    input  wire        mem_write,   // 来自控制单元,作用是区分 load/store
    input  wire [ 2:0] funct3,      // 区分 lb/lh/lw/sb/sh/sw
    input  wire [31:0] addr,
    input  wire [31:0] store_data,  // 来自 rs2
    output wire [31:0] load_data,   // 送写回
    input  wire [31:0] dbg_addr,    // 调试观察地址（输入）
    output wire [31:0] dbg_data     // 调试观察数据（输出）
);
  reg [31:0] mem[0:WORDS-1];
  reg [8*256-1:0] hex_path;
  integer i;

  // 程序镜像同时装进 dmem（哈佛结构下 imem 只负责取指）：
  // 这样 lbu/lw 读 .rodata / .data 才有正确的初值；
  // 其余单元清 0，等价于 .bss/未初始化数据为 0。
  initial begin
    for (i = 0; i < WORDS; i = i + 1) mem[i] = 32'd0;
`ifndef YOSYS
    if (!$value$plusargs("hex=%s", hex_path)) hex_path = INIT_FILE;
    if (hex_path[7:0] != 8'h00) $readmemh(hex_path, mem);
`endif
  end

  // 索引位宽由容量自动推导：WORDS=1024 时 IDX_W=10，用 addr[11:2]
  localparam IDX_W = $clog2(WORDS);

  wire [IDX_W-1:0] idx = addr[IDX_W+1:2];

  // 调试数据读取同样使用自动推导
  assign dbg_data = mem[dbg_addr[IDX_W+1:2]];

  // ---- 写 ----
  always @(posedge clk) begin
    if (mem_write) begin
      case (funct3)
        3'b000: begin  // sb (Store Byte)
          case (addr[1:0])
            2'd0: mem[idx][7:0] <= store_data[7:0];
            2'd1: mem[idx][15:8] <= store_data[7:0];
            2'd2: mem[idx][23:16] <= store_data[7:0];
            2'd3: mem[idx][31:24] <= store_data[7:0];
          endcase
        end
        3'b001: begin  // sh (Store Halfword)
          if (addr[1] == 1'b0) mem[idx][15:0] <= store_data[15:0];
          else mem[idx][31:16] <= store_data[15:0];
        end
        default: mem[idx] <= store_data;  // sw (Store Word)
      endcase
    end
  end

  // ---- 读（组合） ----
  // 先按字取出 word，再按 funct3 / addr[1:0] 裁剪。
  // 这样敏感表只有 word / funct3 / addr，而不是整个 mem 数组：
  // iverilog 对 `always @*` 里索引数组会保守地对全部 WORDS 个元素敏感，
  // 每次写内存都要重算整个读路径，是仿真的主要开销之一。
  wire [31:0] word = mem[idx];

  assign load_data =
      (funct3 == 3'b000) ?   // lb
          (addr[1:0] == 2'd0 ? {{24{word[7]}},  word[7:0]}  :
           addr[1:0] == 2'd1 ? {{24{word[15]}}, word[15:8]} :
           addr[1:0] == 2'd2 ? {{24{word[23]}}, word[23:16]} :
                               {{24{word[31]}}, word[31:24]}) :
      (funct3 == 3'b100) ?   // lbu
          (addr[1:0] == 2'd0 ? {24'b0, word[7:0]}  :
           addr[1:0] == 2'd1 ? {24'b0, word[15:8]} :
           addr[1:0] == 2'd2 ? {24'b0, word[23:16]} :
                               {24'b0, word[31:24]}) :
      (funct3 == 3'b001) ?   // lh
          (addr[1] ? {{16{word[31]}}, word[31:16]} : {{16{word[15]}}, word[15:0]}) :
      (funct3 == 3'b101) ?   // lhu
          (addr[1] ? {16'b0, word[31:16]} : {16'b0, word[15:0]}) :
      word;                  // lw

endmodule

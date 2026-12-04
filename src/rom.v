`timescale 1ns/1ps

module imem #(
    parameter WORDS     = 1024,
    parameter INIT_FILE = "program.hex"
) (
    input  wire [31:0] pc,
    output wire [31:0] instr
);
  reg [31:0] mem[0:WORDS-1];
  reg [8*256-1:0] hex_path;  // 文件路径字符串缓冲，与 ROM 容量无关
  integer i;

  initial begin
    // 未填充的单元默认为 nop (addi x0, x0, 0)，波形上不会出现 X
    for (i = 0; i < WORDS; i = i + 1) mem[i] = 32'h0000_0013;
`ifdef VERILATOR
    // 注：Verilator 不跑 plusargs，直接按参数路径加载；运行目录须能解析该相对路径
    $readmemh(INIT_FILE, mem);
`elsif YOSYS
    $readmemh(INIT_FILE, mem);
`else
    // iverilog：可用 +hex=<path> 覆盖 INIT_FILE
    if (!$value$plusargs("hex=%s", hex_path)) hex_path = INIT_FILE;
    $readmemh(hex_path, mem);
`endif
  end

  // 按字寻址：索引位宽由容量自动推导，WORDS=1024 时用 pc[11:2]
  localparam IDX_W = $clog2(WORDS);
  assign instr = mem[pc[IDX_W+1:2]];
endmodule

`timescale 1ns/1ps
// 旧的"核 + 存储器"封装，保持端口不变，供 iverilog 单测使用。
module rv32i_single_cycle #(
    parameter MEM_WORDS = 1024,
    parameter INIT_FILE = "program.hex",
    parameter CORE_PIPE = 0
) (
    input  wire        clk,
    input  wire        rst_n,
    input  wire [31:0] dbg_dmem_addr,
    output wire [31:0] dbg_dmem_data,
    input  wire [ 4:0] dbg_reg_addr,
    output wire [31:0] dbg_reg_data,
    output wire [31:0] core_pc,     // 调试：当前 PC
    output wire        core_halt,   // 调试：是否已停机
    output wire [31:0] core_instret // 调试：已退休指令数
);
  wire [31:0] imem_addr, imem_rdata;
  wire [31:0] dmem_addr, dmem_wdata, dmem_rdata;
  wire        dmem_we, dmem_re;
  wire [ 2:0] dmem_f3;

  generate
    if (CORE_PIPE) begin : g_pipe
      rv32i_pipe u_core (
          .clk(clk), .rst_n(rst_n),
          .imem_addr(imem_addr), .imem_rdata(imem_rdata),
          .dmem_addr(dmem_addr), .dmem_wdata(dmem_wdata),
          .dmem_we(dmem_we), .dmem_re(dmem_re), .dmem_f3(dmem_f3),
          .dmem_rdata(dmem_rdata), .dmem_ready(1'b1),
          .pc_out(core_pc),
          .halt_out(core_halt),
          .instret_o(core_instret),
          .dbg_reg_addr(dbg_reg_addr), .dbg_reg_data(dbg_reg_data)
      );
    end else begin : g_mc
      rv32i_core u_core (
          .clk(clk), .rst_n(rst_n),
          .imem_addr(imem_addr), .imem_rdata(imem_rdata),
          .dmem_addr(dmem_addr), .dmem_wdata(dmem_wdata),
          .dmem_we(dmem_we), .dmem_re(dmem_re), .dmem_f3(dmem_f3),
          .dmem_rdata(dmem_rdata), .dmem_ready(1'b1),
          .pc_out(core_pc),
          .halt_out(core_halt),
          .instret_o(core_instret),
          .dbg_reg_addr(dbg_reg_addr), .dbg_reg_data(dbg_reg_data)
      );
    end
  endgenerate

  imem #(
      .WORDS(MEM_WORDS),
      .INIT_FILE(INIT_FILE)
  ) u_imem (
      .pc(imem_addr),
      .instr(imem_rdata)
  );

  dmem #(
      .WORDS(MEM_WORDS)
  ) u_dmem (
      .clk(clk),
      .mem_write(dmem_we),
      .funct3(dmem_f3),
      .addr(dmem_addr),
      .store_data(dmem_wdata),
      .load_data(dmem_rdata),
      .dbg_addr(dbg_dmem_addr),
      .dbg_data(dbg_dmem_data)
  );
endmodule

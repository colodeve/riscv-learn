`timescale 1ns / 1ps

module dmem #(
    parameter WORDS = 1024
) (
    input  wire        clk,
    input  wire        mem_write,   // 来自控制单元,作用是区分 load/store
    input  wire [ 2:0] funct3,      // 区分 lb/lh/lw/sb/sh/sw
    input  wire [31:0] addr,
    input  wire [31:0] store_data,  // 来自 rs2
    output reg  [31:0] load_data,   // 送写回
    input  wire [31:0] dbg_addr,    // 调试观察地址（输入）
    output wire [31:0] dbg_data     // 调试观察数据（输出）
);
  reg [31:0] mem[0:WORDS-1];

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
  always @* begin
    case (funct3)
      3'b000: begin  // lb (Load Byte, 符号扩展)
        case (addr[1:0])
          2'd0: load_data = {{24{mem[idx][7]}}, mem[idx][7:0]};
          2'd1: load_data = {{24{mem[idx][15]}}, mem[idx][15:8]};
          2'd2: load_data = {{24{mem[idx][23]}}, mem[idx][23:16]};
          2'd3: load_data = {{24{mem[idx][31]}}, mem[idx][31:24]};
        endcase
      end
      3'b100: begin  // lbu (Load Byte Unsigned, 零扩展) —— 已修复Bug
        case (addr[1:0])
          2'd0: load_data = {24'b0, mem[idx][7:0]};
          2'd1: load_data = {24'b0, mem[idx][15:8]};
          2'd2: load_data = {24'b0, mem[idx][23:16]};
          2'd3: load_data = {24'b0, mem[idx][31:24]};
        endcase
      end
      3'b001: begin  // lh (Load Halfword, 符号扩展)
        load_data = addr[1] ? {{16{mem[idx][31]}}, mem[idx][31:16]}
                            : {{16{mem[idx][15]}}, mem[idx][15:0]};
      end
      3'b101: begin  // lhu (Load Halfword Unsigned, 零扩展)
        load_data = addr[1] ? {16'b0, mem[idx][31:16]} : {16'b0, mem[idx][15:0]};
      end
      default: load_data = mem[idx];  // lw (Load Word)
    endcase
  end
endmodule

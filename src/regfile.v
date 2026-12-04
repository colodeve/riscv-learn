`timescale 1ns / 1ps

// RV32I register file: 32 words x 32 bits.
//
// - x0 is hard-wired to zero: reads return 0 and writes to x0 are ignored.
// - Two asynchronous (combinational) read ports, one synchronous write port.
// - A read in the same cycle as a write returns the OLD value. A single-cycle
//   core relies on this: an instruction reads its sources before its result
//   is written back at the clock edge. A pipelined core that writes WB and
//   reads ID in the same cycle needs write-through or forwarding.
// - No reset: RISC-V does not define reset values for x1..x31. Unwritten
//   registers are X in simulation, which is the realistic behavior.
module regfile (
    input  wire        clk,
    input  wire        we,
    input  wire [ 4:0] rs1,
    input  wire [ 4:0] rs2,
    input  wire [ 4:0] rd,
    input  wire [31:0] wdata,
    output wire [31:0] rs1_data,
    output wire [31:0] rs2_data,
    input  wire [ 4:0] dbg_addr,    // 调试观察寄存器号（输入）
    output wire [31:0] dbg_data     // 调试观察数据（输出）
);

  reg [31:0] regs[0:31];

  assign rs1_data = (rs1 == 5'd0) ? 32'd0 : regs[rs1];
  assign rs2_data = (rs2 == 5'd0) ? 32'd0 : regs[rs2];
  assign dbg_data = (dbg_addr == 5'd0) ? 32'd0 : regs[dbg_addr];

  always @(posedge clk) begin
    if (we && (rd != 5'd0)) begin
      regs[rd] <= wdata;
    end
  end

endmodule

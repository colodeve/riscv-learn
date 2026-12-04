`timescale 1ns/1ps
// RV32I 多周期数据通路（IF / ID / EX / MEM / WB）。
//
// 与单周期版本对外接口保持一致（只多了 dmem_ready），语义完全相同：
//   - 每条指令固定 5 拍（S_MEM 可等待 dmem_ready 而延长）
//   - ecall / ebreak 进入 S_HALT，冻结 PC
//
// 每拍做什么
//   IF  : imem_addr = pc，锁存 ir / ir_pc
//   ID  : 读寄存器 -> A/B；imm / control / alu_decoder 由 ir 组合产生
//   EX  : ALU 结果 -> alu_out；分支/jal/jalr 目标 -> pc_next
//   MEM : dmem 读写（等 dmem_ready）
//   WB  : 写回寄存器、更新 PC
module rv32i_core (
    input  wire        clk,
    input  wire        rst_n,
    // 取指
    output wire [31:0] imem_addr,
    input  wire [31:0] imem_rdata,
    // 访存
    output wire [31:0] dmem_addr,
    output wire [31:0] dmem_wdata,
    output wire        dmem_we,
    output wire        dmem_re,
    output wire [ 2:0] dmem_f3,
    input  wire [31:0] dmem_rdata,
    input  wire        dmem_ready,   // 慢速外设可拉低，让 MEM 状态等待
    // 调试
    output wire [31:0] pc_out,
    output wire        halt_out,
    output wire [31:0] instret_o,   // 已退休指令数（性能计数）
    input  wire [ 4:0] dbg_reg_addr,
    output wire [31:0] dbg_reg_data
);
  localparam [2:0] S_IF   = 3'd0,
                   S_ID   = 3'd1,
                   S_EX   = 3'd2,
                   S_MEM  = 3'd3,
                   S_WB   = 3'd4,
                   S_HALT = 3'd5;

  reg [2:0]  state;
  reg [31:0] pc, ir, ir_pc;
  reg [31:0] a_reg, b_reg;      // ID 锁存的源操作数
  reg [31:0] alu_out, mdr;      // EX / MEM 锁存的结果
  reg [31:0] pc_next;
  reg        halt;
  reg [31:0] instret;

  // ---------------- 译码（对当前 IR）----------------
  wire [6:0] opcode = ir[6:0];
  wire [4:0] rs1    = ir[19:15];
  wire [4:0] rs2    = ir[24:20];
  wire [4:0] rd     = ir[11:7];
  wire [2:0] funct3 = ir[14:12];

  wire [31:0] imm;
  imm_gen u_imm (
      .instr(ir),
      .imm  (imm)
  );

  wire       reg_write, mem_write, mem_to_reg, wb_pc4, alu_src_imm;
  wire       branch, jal, jalr, legal;
  wire [1:0] alu_src_a, alu_op_raw;
  wire [3:0] alu_op;

  control u_ctl (
      .opcode(opcode),
      .reg_write(reg_write),
      .mem_write(mem_write),
      .mem_to_reg(mem_to_reg),
      .wb_pc4(wb_pc4),
      .alu_src_imm(alu_src_imm),
      .alu_src_a(alu_src_a),
      .alu_op_raw(alu_op_raw),
      .branch(branch),
      .jal(jal),
      .jalr(jalr),
      .valid(legal)
  );

  alu_decoder u_alu_dec (
      .alu_op_raw(alu_op_raw),
      .funct3(funct3),
      .funct7(ir[31:25]),
      .alu_op(alu_op)
  );

  // ---------------- 寄存器堆 ----------------
  wire [31:0] rs1_data, rs2_data, wdata;

  regfile u_rf (
      .clk(clk),
      .we((state == S_WB) && reg_write && legal),
      .rs1(rs1),
      .rs2(rs2),
      .rd(rd),
      .wdata(wdata),
      .rs1_data(rs1_data),
      .rs2_data(rs2_data),
      .dbg_addr(dbg_reg_addr),
      .dbg_data(dbg_reg_data)
  );

  // ---------------- ALU ----------------
  wire [31:0] alu_a, alu_b, alu_result;

  assign alu_a = (alu_src_a == 2'd1) ? ir_pc :
                 (alu_src_a == 2'd2) ? 32'd0  : a_reg;
  assign alu_b = alu_src_imm ? imm : b_reg;

  alu32 u_alu (
      .a(alu_a),
      .b(alu_b),
      .op(alu_op),
      .result(alu_result),
      .zero(),
      .negative(),
      .carry(),
      .overflow()
  );

  // ---------------- 分支 / 跳转目标 ----------------
  wire branch_cond = (funct3 == 3'b000) ? (a_reg == b_reg) :
                     (funct3 == 3'b001) ? (a_reg != b_reg) :
                     (funct3 == 3'b100) ? ($signed(a_reg) <  $signed(b_reg)) :
                     (funct3 == 3'b101) ? ($signed(a_reg) >= $signed(b_reg)) :
                     (funct3 == 3'b110) ? (a_reg <  b_reg) :
                     (funct3 == 3'b111) ? (a_reg >= b_reg) : 1'b0;

  wire [31:0] pc_plus4 = ir_pc + 32'd4;
  wire [31:0] pc_target = jalr ? (a_reg + imm) & ~32'd1
                               : (jal | (branch & branch_cond)) ? (ir_pc + imm)
                                                                : pc_plus4;

  // ---------------- 写回数据 ----------------
  assign wdata = wb_pc4     ? (ir_pc + 32'd4) :
                 mem_to_reg ? mdr             : alu_out;

  // ---------------- 存储器接口 ----------------
  assign imem_addr  = pc;
  assign dmem_addr  = alu_out;
  assign dmem_wdata = b_reg;
  assign dmem_f3    = funct3;
  assign dmem_we    = (state == S_MEM) && mem_write && legal;
  assign dmem_re    = (state == S_MEM) && (opcode == 7'b0000011) && legal;

  // ---------------- 状态机 ----------------
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state   <= S_IF;
      pc      <= 32'd0;
      ir      <= 32'd0;
      ir_pc   <= 32'd0;
      a_reg   <= 32'd0;
      b_reg   <= 32'd0;
      alu_out <= 32'd0;
      mdr     <= 32'd0;
      pc_next <= 32'd0;
      halt    <= 1'b0;
      instret <= 32'd0;
    end else begin
      case (state)
        S_IF: begin
          ir    <= imem_rdata;
          ir_pc <= pc;
          state <= S_ID;
        end

        S_ID: begin
          a_reg <= rs1_data;
          b_reg <= rs2_data;
          state <= S_EX;
        end

        S_EX: begin
          alu_out <= alu_result;
          pc_next <= pc_target;
          state   <= S_MEM;
        end

        S_MEM: begin
          if (dmem_ready) begin
            mdr   <= dmem_rdata;
            state <= S_WB;
          end
        end

        S_WB: begin
          pc      <= pc_next;
          instret <= instret + 32'd1;
          // ecall/ebreak 在“提交拍”置停机，保证之前的写回都已完成
          if (opcode == 7'b1110011 && ir == 32'h0000_0073) halt <= 1'b1;
          state   <= (halt || (opcode == 7'b1110011 && ir == 32'h0000_0073))
                     ? S_HALT : S_IF;
        end

        default: state <= S_HALT;   // 停机：PC 与状态都冻结
      endcase
    end
  end

  assign pc_out   = pc;
  assign halt_out  = halt;
  assign instret_o = instret;
endmodule

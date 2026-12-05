`timescale 1ns/1ps
// 译码阶段单元测试：control（控制线 + ALUOp 粗码）
//                 + alu_decoder（alu_op 唯一生成点）
//                 + imm_gen（立即数格式）
//                 + alu32（顺带验证执行结果）
module tb_decode;
  reg  [31:0] instr;
  reg  [31:0] rs1_data, rs2_data;
  reg  [31:0] pc_val = 32'h8000_0000;   // AUIPC/JAL 用的假 PC

  wire        reg_write, mem_write, mem_to_reg, wb_pc4, alu_src_imm;
  wire        branch, jal, jalr, valid;
  wire [1:0]  alu_src_a, alu_op_raw;
  wire [4:0]  alu_op;
  wire [31:0] imm, result;
  wire [31:0] alu_a, alu_b;
  integer     passed;

  control u_ctl (
      .opcode(instr[6:0]),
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
      .valid(valid)
  );

  alu_decoder u_alu_dec (
      .alu_op_raw(alu_op_raw),
      .funct3(instr[14:12]),
      .funct7(instr[31:25]),
      .alu_op(alu_op)
  );

  imm_gen u_imm (
      .instr(instr),
      .imm(imm)
  );

  assign alu_a = (alu_src_a == 2'd1) ? pc_val :
                 (alu_src_a == 2'd2) ? 32'd0 : rs1_data;
  assign alu_b = alu_src_imm ? imm : rs2_data;

  alu32 u_alu (
      .a(alu_a),
      .b(alu_b),
      .op(alu_op),
      .result(result),
      .zero(),
      .negative(),
      .carry(),
      .overflow()
  );

  task check;
    input [31:0] ins;
    input [31:0] a;
    input [31:0] b;
    input [4:0]  e_alu_op;
    input [31:0] e_imm;
    input [31:0] e_result;
    input [9:0]  e_ctrl;      // {reg_write,mem_write,mem_to_reg,wb_pc4,alu_src_imm,alu_src_a,branch,jal,jalr}
    input        e_valid;
    begin
      instr    = ins;
      rs1_data = a;
      rs2_data = b;
      #1;
      if ((alu_op !== e_alu_op) || (imm !== e_imm) || (result !== e_result) ||
          ({reg_write, mem_write, mem_to_reg, wb_pc4, alu_src_imm, alu_src_a,
            branch, jal, jalr} !== e_ctrl) || (valid !== e_valid)) begin
        $display("FAIL instr=%h a=%h b=%h", ins, a, b);
        $display("     alu_op=%b (exp %b)  imm=%h (exp %h)  result=%h (exp %h)",
                 alu_op, e_alu_op, imm, e_imm, result, e_result);
        $display("     ctrl=%b (exp %b)  valid=%b (exp %b)",
                 {reg_write, mem_write, mem_to_reg, wb_pc4, alu_src_imm, alu_src_a,
                  branch, jal, jalr}, e_ctrl, valid, e_valid);
        $fatal(1, "decode mismatch");
      end
      passed = passed + 1;
    end
  endtask

  localparam [9:0] C_RTYPE  = 10'b10_0000_0000,  // reg_write
                   C_ITYPE  = 10'b10_0010_0000,  // reg_write + alu_src_imm
                   C_LOAD   = 10'b10_1010_0000,  // + mem_to_reg
                   C_STORE  = 10'b01_0010_0000,  // mem_write + alu_src_imm
                   C_BRANCH = 10'b00_0000_0100,
                   C_JAL    = 10'b10_0110_1010,  // + wb_pc4 + A=pc + jal
                   C_JALR   = 10'b10_0110_0001,  // + wb_pc4 + A=rs1 + jalr
                   C_LUI    = 10'b10_0011_0000,  // A = 0
                   C_AUIPC  = 10'b10_0010_1000,  // A = pc
                   C_NONE   = 10'b00_0000_0000;

  initial begin
    passed = 0;

    // ---------------- I 型算术 ----------------
    check({12'hfff, 5'd1, 3'b000, 5'd5, 7'b0010011}, 32'd1, 32'd0,
          5'b00000, 32'hffffffff, 32'd0, C_ITYPE, 1'b1);                    // addi x5,x1,-1
    check({12'h001, 5'd1, 3'b010, 5'd5, 7'b0010011}, 32'hffffffff, 32'd0,
          5'b00111, 32'd1, 32'd1, C_ITYPE, 1'b1);                           // slti x5,x1,1
    check({12'h001, 5'd1, 3'b011, 5'd5, 7'b0010011}, 32'hffffffff, 32'd0,
          5'b01001, 32'd1, 32'd0, C_ITYPE, 1'b1);                           // sltiu x5,x1,1
    check({12'h0ff, 5'd1, 3'b100, 5'd5, 7'b0010011}, 32'h12345678, 32'd0,
          5'b00100, 32'hff, 32'h12345687, C_ITYPE, 1'b1);                   // xori x5,x1,0xff
    check({12'h123, 5'd1, 3'b110, 5'd5, 7'b0010011}, 32'ha0000000, 32'd0,
          5'b00011, 32'h123, 32'ha0000123, C_ITYPE, 1'b1);                  // ori
    check({12'h00f, 5'd1, 3'b111, 5'd5, 7'b0010011}, 32'h000000f3, 32'd0,
          5'b00010, 32'hf, 32'h3, C_ITYPE, 1'b1);                           // andi
    check({7'b0000000, 5'd31, 5'd1, 3'b001, 5'd5, 7'b0010011}, 32'd1, 32'd0,
          5'b00101, 32'd31, 32'h80000000, C_ITYPE, 1'b1);                   // slli x5,x1,31
    check({7'b0000000, 5'd31, 5'd1, 3'b101, 5'd5, 7'b0010011}, 32'h80000000, 32'd0,
          5'b00110, 32'd31, 32'd1, C_ITYPE, 1'b1);                          // srli
    check({7'b0100000, 5'd31, 5'd1, 3'b101, 5'd5, 7'b0010011}, 32'h80000000, 32'd0,
          5'b01000, 32'd31, 32'hffffffff, C_ITYPE, 1'b1);                   // srai

    // addi 的立即数 bit5=1 时不能被误判成 sub
    check({12'h020, 5'd1, 3'b000, 5'd5, 7'b0010011}, 32'd5, 32'd0,
          5'b00000, 32'd32, 32'd37, C_ITYPE, 1'b1);                         // addi x5,x1,32

    // ---------------- R 型 ----------------
    check({7'b0000000, 5'd2, 5'd1, 3'b000, 5'd5, 7'b0110011}, 32'd1, 32'd2,
          5'b00000, 32'd0, 32'd3, C_RTYPE, 1'b1);                           // add
    check({7'b0100000, 5'd2, 5'd1, 3'b000, 5'd5, 7'b0110011}, 32'd1, 32'd2,
          5'b00001, 32'd0, 32'hffffffff, C_RTYPE, 1'b1);                    // sub
    check({7'b0000000, 5'd2, 5'd1, 3'b001, 5'd5, 7'b0110011}, 32'd1, 32'd2,
          5'b00101, 32'd0, 32'd4, C_RTYPE, 1'b1);                           // sll
    check({7'b0000000, 5'd2, 5'd1, 3'b010, 5'd5, 7'b0110011}, 32'd1, 32'd2,
          5'b00111, 32'd0, 32'd1, C_RTYPE, 1'b1);                           // slt
    check({7'b0000000, 5'd2, 5'd1, 3'b011, 5'd5, 7'b0110011}, 32'd1, 32'd2,
          5'b01001, 32'd0, 32'd1, C_RTYPE, 1'b1);                           // sltu
    check({7'b0000000, 5'd2, 5'd1, 3'b100, 5'd5, 7'b0110011}, 32'd1, 32'd2,
          5'b00100, 32'd0, 32'd3, C_RTYPE, 1'b1);                           // xor
    check({7'b0000000, 5'd2, 5'd1, 3'b101, 5'd5, 7'b0110011}, 32'd1, 32'd2,
          5'b00110, 32'd0, 32'd0, C_RTYPE, 1'b1);                           // srl
    check({7'b0100000, 5'd2, 5'd1, 3'b101, 5'd5, 7'b0110011}, 32'd1, 32'd2,
          5'b01000, 32'd0, 32'd0, C_RTYPE, 1'b1);                           // sra
    check({7'b0000000, 5'd2, 5'd1, 3'b110, 5'd5, 7'b0110011}, 32'd1, 32'd2,
          5'b00011, 32'd0, 32'd3, C_RTYPE, 1'b1);                           // or
    check({7'b0000000, 5'd2, 5'd1, 3'b111, 5'd5, 7'b0110011}, 32'd1, 32'd2,
          5'b00010, 32'd0, 32'd0, C_RTYPE, 1'b1);                           // and

    // ---------------- load / store ----------------
    check({12'd4, 5'd1, 3'b010, 5'd5, 7'b0000011}, 32'h100, 32'd0,
          5'b00000, 32'd4, 32'h104, C_LOAD, 1'b1);                          // lw x5,4(x1)
    check({7'b0000000, 5'd2, 5'd1, 3'b010, 5'd8, 7'b0100011}, 32'h100, 32'h55,
          5'b00000, 32'd8, 32'h108, C_STORE, 1'b1);                         // sw x2,8(x1)

    // ---------------- branch ----------------
    check({7'b0000000, 5'd2, 5'd1, 3'b000, 5'd0, 7'b1100011}, 32'd1, 32'd2,
          5'b00001, 32'd0, 32'hffffffff, C_BRANCH, 1'b1);                   // beq
    check({7'b0000000, 5'd2, 5'd1, 3'b110, 5'd0, 7'b1100011}, 32'd1, 32'd2,
          5'b00001, 32'd0, 32'hffffffff, C_BRANCH, 1'b1);                   // bltu

    // ---------------- jal / jalr / lui / auipc ----------------
    check(32'h004002ef, 32'd0, 32'd0,
          5'b00000, 32'd4, 32'h80000004, C_JAL, 1'b1);                      // jal x5,4
    check({12'd0, 5'd1, 3'b000, 5'd5, 7'b1100111}, 32'h1234, 32'd0,
          5'b00000, 32'd0, 32'h1234, C_JALR, 1'b1);                         // jalr x5,0(x1)
    check({20'h12345, 5'd5, 7'b0110111}, 32'd0, 32'd0,
          5'b00000, 32'h12345000, 32'h12345000, C_LUI, 1'b1);               // lui
    check({20'h00001, 5'd5, 7'b0010111}, 32'd0, 32'd0,
          5'b00000, 32'h1000, 32'h80001000, C_AUIPC, 1'b1);                 // auipc

    // ---------------- M 扩展乘除 ----------------
    // mul x5, x1, x2
    check({7'b0000001, 5'd2, 5'd1, 3'b000, 5'd5, 7'b0110011}, 32'd7, 32'd4294967293,
          5'b01010, 32'd0, 32'hffff_ffeb, C_RTYPE, 1'b1);
    // mulhu x5, x1, x2
    check({7'b0000001, 5'd2, 5'd1, 3'b011, 5'd5, 7'b0110011}, 32'd7, 32'd4294967293,
          5'b01101, 32'd0, 32'h0000_0006, C_RTYPE, 1'b1);
    // div x5, x1, x2  (-7 / 2)
    check({7'b0000001, 5'd2, 5'd1, 3'b100, 5'd5, 7'b0110011}, 32'hfffffff9, 32'd2,
          5'b01110, 32'd0, 32'hffff_fffd, C_RTYPE, 1'b1);
    // rem x5, x1, x2  (-7 % 2)
    check({7'b0000001, 5'd2, 5'd1, 3'b110, 5'd5, 7'b0110011}, 32'hfffffff9, 32'd2,
          5'b10000, 32'd0, 32'hffff_ffff, C_RTYPE, 1'b1);
    // remu x5, x1, x2
    check({7'b0000001, 5'd2, 5'd1, 3'b111, 5'd5, 7'b0110011}, 32'hfffffff9, 32'd2,
          5'b10001, 32'd0, 32'h0000_0001, C_RTYPE, 1'b1);

    // ---------------- system / 非法 ----------------
    check(32'h00000073, 32'd1, 32'd2, 5'b00000, 32'd0, 32'd3, C_NONE, 1'b1); // ecall
    check(32'h0000007b, 32'd1, 32'd2, 5'b00000, 32'd0, 32'd3, C_NONE, 1'b0); // 非法 opcode

    $display("PASS: %0d decode cases (control + alu_decoder + imm_gen)", passed);
    $finish;
  end
endmodule

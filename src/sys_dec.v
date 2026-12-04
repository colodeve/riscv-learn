`timescale 1ns/1ps
// SYSTEM (opcode 1110011) 细分译码：Zicsr / ecall / ebreak / mret / wfi
//
// 只做组合译码，不关心 mtvec 是否已安装（那由核结合 trap_enabled 决定语义）。
module sys_dec (
    input  wire [31:0] instr,
    output wire        is_sys,      // opcode == SYSTEM
    output wire        csr_en,      // 六种 Zicsr 形式
    output wire        csr_imm,     // 101/110/111 的立即数形式
    output wire [11:0] csr_addr,    // instr[31:20]
    output wire [1:0]  csr_op,      // 01=CSRRW, 10=CSRRS, 11=CSRRC
    output wire [4:0]  csr_uimm,    // 立即数形式用的 5 位 uimm
    output wire        ecall,
    output wire        ebreak,
    output wire        mret,
    output wire        wfi,
    output wire        illegal      // SYSTEM 里不认识的编码
);
  wire [6:0] opcode = instr[6:0];
  wire [2:0] funct3 = instr[14:12];

  assign is_sys    = (opcode == 7'b1110011);
  assign csr_addr  = instr[31:20];
  assign csr_uimm  = instr[19:15];
  assign csr_imm   = funct3[2];
  assign csr_op    = funct3[1:0];
  assign csr_en    = is_sys && (funct3 == 3'b001 || funct3 == 3'b010 ||
                                funct3 == 3'b011 || funct3 == 3'b101 ||
                                funct3 == 3'b110 || funct3 == 3'b111);

  assign ecall   = (instr == 32'h0000_0073);
  assign ebreak  = (instr == 32'h0010_0073);
  assign mret    = (instr == 32'h3020_0073);
  assign wfi     = (instr == 32'h1050_0073);

  assign illegal = is_sys && !(csr_en || ecall || ebreak || mret || wfi);
endmodule

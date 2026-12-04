`timescale 1ns/1ps
// RV32I 五级流水线：IF / ID / EX / MEM / WB + 机器模式 CSR
//
// 端口与 rv32i_core（多周期）完全一致，可用同一套 TB 直接对比 CPI。
//
// 冒险处理
//   · 转发    : EX/MEM（非 load）与 MEM/WB -> EX 的 A / B 端口，优先级 EX/MEM 高
//   · load-use: 阻塞 1 拍（冻结 PC 与 IF/ID，向 ID/EX 插气泡）
//   · 控制冒险: 分支/jal/jalr 在 EX 解析，跳转时冲刷 IF/ID 与 ID/EX（2 拍惩罚）
//   · 写后读同拍: WB -> ID 旁路（regfile 同拍读返回旧值）
//   · 慢速外设: dmem_ready 为低时整体冻结（当前 dmem 恒为 1）
//
// CSR / 陷阱
//   · CSR 读在 EX 组合完成，写在 EX 时钟沿提交；相邻 csrr 天然读到新值
//   · 异常在 EX 判定，命中后冲刷 IF/ID 与 ID/EX，并把 EX 指令本身作废（不退休）
//   · mtvec == 0 视为未安装处理程序：ecall 走旧路径在 MEM/WB 停机
module rv32i_pipe (
    input  wire        clk,
    input  wire        rst_n,
    output wire [31:0] imem_addr,
    input  wire [31:0] imem_rdata,
    output wire [31:0] dmem_addr,
    output wire [31:0] dmem_wdata,
    output wire        dmem_we,
    output wire        dmem_re,
    output wire [ 2:0] dmem_f3,
    input  wire [31:0] dmem_rdata,
    input  wire        dmem_ready,
    output wire [31:0] pc_out,
    output wire        halt_out,
    output wire [31:0] instret_o,   // 已退休指令数（性能计数）
    input  wire [ 4:0] dbg_reg_addr,
    output wire [31:0] dbg_reg_data
);
  // ================= 流水寄存器 =================
  reg        ifid_valid;
  reg [31:0] ifid_ir, ifid_pc;

  reg        idex_valid;
  reg [31:0] idex_pc, idex_a, idex_b, idex_imm, idex_ir;
  reg [ 4:0] idex_rs1, idex_rs2, idex_rd;
  reg [ 2:0] idex_f3;
  reg [15:0] idex_ctrl;
  reg [ 3:0] idex_sys;        // {mret, ebreak, ecall, csr}
  reg [11:0] idex_csr_addr;
  reg [ 4:0] idex_uimm;
  reg        idex_sys_illegal;

  reg        exmem_valid;
  reg [31:0] exmem_alu, exmem_sdata, exmem_pc4;
  reg [ 4:0] exmem_rd;
  reg [ 2:0] exmem_f3;
  reg        exmem_reg_write, exmem_mem_write, exmem_mem_to_reg, exmem_wb_pc4, exmem_ecall;

  reg        memwb_valid;
  reg [31:0] memwb_data;
  reg [ 4:0] memwb_rd;
  reg        memwb_reg_write, memwb_ecall;

  reg [31:0] pc;
  reg        halt;
  reg [31:0] instret;

  // ctrl 打包顺序（高位在前）
  //   {is_ecall, legal, jalr, jal, branch, alu_op[3:0], alu_src_a[1:0],
  //    alu_src_imm, wb_pc4, mem_to_reg, mem_write, reg_write}
  localparam C_RW   = 0,
             C_MW   = 1,
             C_M2R  = 2,
             C_PC4  = 3,
             C_IMMB = 4,
             C_ASA  = 5,   // [6:5]  alu_src_a
             C_OP   = 7,   // [10:7] alu_op
             C_BR   = 11,
             C_JAL  = 12,
             C_JALR = 13,
             C_LEGAL= 14,
             C_ECALL= 15;

  wire        idex_reg_write   = idex_ctrl[C_RW];
  wire        idex_mem_write   = idex_ctrl[C_MW];
  wire        idex_mem_to_reg  = idex_ctrl[C_M2R];
  wire        idex_wb_pc4      = idex_ctrl[C_PC4];
  wire        idex_alu_src_imm = idex_ctrl[C_IMMB];
  wire [1:0]  idex_alu_src_a   = idex_ctrl[C_ASA + 1 : C_ASA];   // [6:5]
  wire [3:0]  idex_alu_op      = idex_ctrl[C_OP + 3 : C_OP];
  wire        idex_branch      = idex_ctrl[C_BR];
  wire        idex_jal         = idex_ctrl[C_JAL];
  wire        idex_jalr        = idex_ctrl[C_JALR];
  wire        idex_legal       = idex_ctrl[C_LEGAL];

  // ================= ID 级译码（对 ifid_ir）=================
  wire [6:0] id_opcode = ifid_ir[6:0];
  wire [2:0] id_funct3 = ifid_ir[14:12];
  wire [4:0] id_rs1    = ifid_ir[19:15];
  wire [4:0] id_rs2    = ifid_ir[24:20];
  wire [4:0] id_rd     = ifid_ir[11:7];

  wire [31:0] id_imm;
  imm_gen u_imm (
      .instr(ifid_ir),
      .imm  (id_imm)
  );

  wire       id_reg_write, id_mem_write, id_mem_to_reg, id_wb_pc4, id_alu_src_imm;
  wire       id_branch, id_jal, id_jalr, id_legal, id_uses_rs1, id_uses_rs2;
  wire [1:0] id_alu_src_a, id_alu_op_raw;
  wire [3:0] id_alu_op;

  control u_ctl (
      .opcode(id_opcode),
      .reg_write(id_reg_write),
      .mem_write(id_mem_write),
      .mem_to_reg(id_mem_to_reg),
      .wb_pc4(id_wb_pc4),
      .alu_src_imm(id_alu_src_imm),
      .alu_src_a(id_alu_src_a),
      .alu_op_raw(id_alu_op_raw),
      .branch(id_branch),
      .jal(id_jal),
      .jalr(id_jalr),
      .valid(id_legal),
      .uses_rs1(id_uses_rs1),
      .uses_rs2(id_uses_rs2)
  );

  alu_decoder u_alu_dec (
      .alu_op_raw(id_alu_op_raw),
      .funct3(id_funct3),
      .funct7(ifid_ir[31:25]),
      .alu_op(id_alu_op)
  );

  // ---------------- SYSTEM / Zicsr 译码 ----------------
  wire        id_sys_csr, id_sys_imm, id_ecall, id_ebreak, id_mret, id_wfi, id_sys_illegal;
  wire [11:0] id_csr_addr;
  wire [1:0]  id_csr_op;
  wire [4:0]  id_csr_uimm;

  sys_dec u_sys (
      .instr(ifid_ir),
      .is_sys(),
      .csr_en(id_sys_csr),
      .csr_imm(id_sys_imm),
      .csr_addr(id_csr_addr),
      .csr_op(id_csr_op),
      .csr_uimm(id_csr_uimm),
      .ecall(id_ecall),
      .ebreak(id_ebreak),
      .mret(id_mret),
      .wfi(id_wfi),
      .illegal(id_sys_illegal)
  );

  wire [15:0] id_ctrl = {id_ecall, id_legal, id_jalr, id_jal, id_branch,
                         id_alu_op, id_alu_src_a, id_alu_src_imm,
                         id_wb_pc4, id_mem_to_reg, id_mem_write, id_reg_write};

  // ================= 寄存器堆（WB 写、ID 读 + WB->ID 旁路）=================
  wire [31:0] rf_rs1, rf_rs2;
  wire        rf_we = memwb_valid && memwb_reg_write;

  regfile u_rf (
      .clk(clk),
      .we(rf_we),
      .rs1(id_rs1),
      .rs2(id_rs2),
      .rd(memwb_rd),
      .wdata(memwb_data),
      .rs1_data(rf_rs1),
      .rs2_data(rf_rs2),
      .dbg_addr(dbg_reg_addr),
      .dbg_data(dbg_reg_data)
  );

  wire [31:0] id_rs1_val = (rf_we && (memwb_rd != 5'd0) && (memwb_rd == id_rs1)) ? memwb_data : rf_rs1;
  wire [31:0] id_rs2_val = (rf_we && (memwb_rd != 5'd0) && (memwb_rd == id_rs2)) ? memwb_data : rf_rs2;

  // ================= EX 级：转发 + ALU + 分支 =================
  wire fwd_a_mem = exmem_valid && exmem_reg_write && !exmem_mem_to_reg &&
                   (exmem_rd != 5'd0) && (exmem_rd == idex_rs1);
  wire fwd_a_wb  = memwb_valid && memwb_reg_write && (memwb_rd != 5'd0) &&
                   (memwb_rd == idex_rs1);
  wire fwd_b_mem = exmem_valid && exmem_reg_write && !exmem_mem_to_reg &&
                   (exmem_rd != 5'd0) && (exmem_rd == idex_rs2);
  wire fwd_b_wb  = memwb_valid && memwb_reg_write && (memwb_rd != 5'd0) &&
                   (memwb_rd == idex_rs2);

  wire [31:0] ex_a_val = fwd_a_mem ? exmem_alu : fwd_a_wb ? memwb_data : idex_a;
  wire [31:0] ex_b_val = fwd_b_mem ? exmem_alu : fwd_b_wb ? memwb_data : idex_b;

  wire [31:0] alu_a = (idex_alu_src_a == 2'd1) ? idex_pc :
                      (idex_alu_src_a == 2'd2) ? 32'd0 : ex_a_val;
  wire [31:0] alu_b = idex_alu_src_imm ? idex_imm : ex_b_val;

  wire [31:0] alu_result;

  alu32 u_alu (
      .a(alu_a),
      .b(alu_b),
      .op(idex_alu_op),
      .result(alu_result),
      .zero(),
      .negative(),
      .carry(),
      .overflow()
  );

  wire ex_cond = (idex_f3 == 3'b000) ? (ex_a_val == ex_b_val) :
                 (idex_f3 == 3'b001) ? (ex_a_val != ex_b_val) :
                 (idex_f3 == 3'b100) ? ($signed(ex_a_val) <  $signed(ex_b_val)) :
                 (idex_f3 == 3'b101) ? ($signed(ex_a_val) >= $signed(ex_b_val)) :
                 (idex_f3 == 3'b110) ? (ex_a_val <  ex_b_val) :
                 (idex_f3 == 3'b111) ? (ex_a_val >= ex_b_val) : 1'b0;

  wire [31:0] ex_pc4    = idex_pc + 32'd4;
  wire        ex_take   = idex_valid &&
                          (idex_jal || idex_jalr || (idex_branch && ex_cond));
  wire [31:0] ex_target = idex_jalr ? (ex_a_val + idex_imm) & ~32'd1
                        : (idex_jal || idex_branch) ? (idex_pc + idex_imm)
                                                   : ex_pc4;

  // ================= CSR / 异常 / 中断 =================
  wire ex_sys_csr = idex_sys[0];
  wire ex_ecall   = idex_sys[1];
  wire ex_ebreak  = idex_sys[2];
  wire ex_mret    = idex_sys[3];

  wire [31:0] csr_rdata, csr_mtvec, csr_mepc, csr_mstatus;
  wire        csr_exists, csr_writable, csr_irq;
  wire [3:0]  csr_irq_cause;

  wire [31:0] ex_csr_src = idex_f3[2] ? {27'd0, idex_uimm} : ex_a_val;
  wire ex_csr_write_intent = ex_sys_csr && (idex_f3[1:0] == 2'b01 || ex_csr_src != 32'd0);
  wire ex_csr_bad = ex_sys_csr && (!csr_exists || (ex_csr_write_intent && !csr_writable));
  wire [31:0] ex_csr_wdata = (idex_f3[1:0] == 2'b01) ? ex_csr_src :
                             (idex_f3[1:0] == 2'b10) ? (csr_rdata | ex_csr_src) :
                                                       (csr_rdata & ~ex_csr_src);

  wire ex_misaligned = (idex_mem_write || idex_mem_to_reg) &&
                       ((idex_f3[1:0] == 2'b01 && alu_result[0]) ||
                        (idex_f3[1:0] == 2'b10 && alu_result[1:0] != 2'b00));
  wire ex_illegal   = !idex_legal || idex_sys_illegal || ex_csr_bad;
  wire ex_exception = ex_illegal || ex_misaligned || ex_ecall || ex_ebreak;
  wire trap_enabled = (csr_mtvec != 32'd0);
  wire ex_trap      = idex_valid && trap_enabled && (ex_exception || csr_irq);
  wire [3:0] ex_cause = ex_illegal   ? 4'd2 :
                        ex_misaligned ? (idex_mem_write ? 4'd6 : 4'd4) :
                        ex_ebreak     ? 4'd3 :
                        ex_ecall      ? 4'd11 : csr_irq_cause;
  wire [31:0] ex_tval = ex_illegal ? idex_ir : ex_misaligned ? alu_result : 32'd0;

  wire [31:0] ex_result  = ex_sys_csr ? csr_rdata : alu_result;
  wire        ex_mret_go = idex_valid && ex_mret && !ex_trap;

  csr u_csr (
      .clk(clk), .rst_n(rst_n),
      .addr(idex_csr_addr),
      .we(idex_valid && ex_sys_csr && ex_csr_write_intent && !ex_csr_bad && !ex_trap),
      .wdata(ex_csr_wdata),
      .rdata(csr_rdata), .exists(csr_exists), .writable(csr_writable),
      .trap(ex_trap),
      .trap_is_int(csr_irq && !ex_exception),
      .trap_cause(ex_cause),
      .trap_pc(idex_pc),
      .trap_tval(ex_tval),
      .mret(ex_mret_go),
      .mip_i(32'd0),
      .instret_inc(memwb_valid && !halt),
      .mtvec_o(csr_mtvec), .mepc_o(csr_mepc), .mstatus_o(csr_mstatus),
      .irq_o(csr_irq), .irq_cause_o(csr_irq_cause)
  );

  // ================= 冒险检测 =================
  wire id_csr_uses_rs1 = id_sys_csr && !id_sys_imm;
  wire load_use = idex_valid && idex_mem_to_reg && (idex_rd != 5'd0) &&
                  ((idex_rd == id_rs1 && (id_uses_rs1 || id_csr_uses_rs1)) ||
                   (idex_rd == id_rs2 && id_uses_rs2));

  wire stall_mem = !dmem_ready;
  wire stall     = load_use || stall_mem;
  wire ex_redirect        = ex_take || ex_trap || ex_mret_go;
  wire [31:0] ex_redirect_target = ex_trap      ? csr_mtvec :
                                   ex_mret_go   ? csr_mepc  : ex_target;
  wire flush     = ex_redirect && !stall;

  wire [31:0] pc_next = stall ? pc : ex_redirect ? ex_redirect_target : (pc + 32'd4);

  // ================= 存储器接口 =================
  assign imem_addr  = pc;
  assign dmem_addr  = exmem_alu;
  assign dmem_wdata = exmem_sdata;
  assign dmem_f3    = exmem_f3;
  assign dmem_we    = exmem_valid && exmem_mem_write;
  assign dmem_re    = exmem_valid && exmem_mem_to_reg;

  wire [31:0] mem_value = exmem_wb_pc4     ? exmem_pc4 :
                          exmem_mem_to_reg ? dmem_rdata :
                                             exmem_alu;

  // ================= 时序 =================
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      pc <= 32'd0; halt <= 1'b0; instret <= 32'd0;
      ifid_valid <= 1'b0;  ifid_ir <= 32'd0; ifid_pc <= 32'd0;
      idex_valid <= 1'b0;  idex_pc <= 32'd0; idex_a <= 32'd0; idex_b <= 32'd0;
      idex_imm <= 32'd0;   idex_rs1 <= 5'd0; idex_rs2 <= 5'd0; idex_rd <= 5'd0;
      idex_f3 <= 3'd0;     idex_ctrl <= 16'd0;
      idex_ir <= 32'd0;    idex_sys <= 4'd0; idex_csr_addr <= 12'd0;
      idex_uimm <= 5'd0;   idex_sys_illegal <= 1'b0;
      exmem_valid <= 1'b0; exmem_alu <= 32'd0; exmem_sdata <= 32'd0; exmem_pc4 <= 32'd0;
      exmem_rd <= 5'd0;    exmem_f3 <= 3'd0; exmem_reg_write <= 1'b0;
      exmem_mem_write <= 1'b0; exmem_mem_to_reg <= 1'b0; exmem_wb_pc4 <= 1'b0;
      exmem_ecall <= 1'b0;
      memwb_valid <= 1'b0; memwb_data <= 32'd0; memwb_rd <= 5'd0;
      memwb_reg_write <= 1'b0; memwb_ecall <= 1'b0;
    end else if (halt) begin
      // 停机：全部冻结
      pc <= pc;
    end else begin
      // ---------- MEM/WB ----------
      memwb_valid     <= exmem_valid;
      memwb_data      <= mem_value;
      memwb_rd        <= exmem_rd;
      memwb_reg_write <= exmem_reg_write;
      memwb_ecall     <= exmem_ecall;

      // ---------- EX/MEM ----------
      exmem_valid     <= idex_valid && !ex_trap;
      exmem_alu       <= ex_result;
      exmem_sdata     <= ex_b_val;
      exmem_pc4       <= ex_pc4;
      exmem_rd        <= idex_rd;
      exmem_f3        <= idex_f3;
      exmem_reg_write <= (idex_reg_write || ex_sys_csr) && idex_legal &&
                         !ex_csr_bad && !ex_trap;
      exmem_mem_write <= idex_mem_write && idex_legal && !ex_trap;
      exmem_mem_to_reg<= idex_mem_to_reg;
      exmem_wb_pc4    <= idex_wb_pc4;
      exmem_ecall     <= idex_ctrl[C_ECALL];

      // ---------- ID/EX（冲刷/阻塞时插气泡）----------
      if (flush || load_use) begin
        idex_valid <= 1'b0;
      end else begin
        idex_valid <= ifid_valid;
        idex_pc    <= ifid_pc;
        idex_a     <= id_rs1_val;
        idex_b     <= id_rs2_val;
        idex_imm   <= id_imm;
        idex_rs1   <= id_rs1;
        idex_rs2   <= id_rs2;
        idex_rd    <= id_rd;
        idex_f3    <= id_funct3;
        idex_ctrl  <= id_ctrl;
        idex_ir    <= ifid_ir;
        idex_sys   <= {id_mret, id_ebreak, id_ecall, id_sys_csr};
        idex_csr_addr <= id_csr_addr;
        idex_uimm  <= id_csr_uimm;
        idex_sys_illegal <= id_sys_illegal;
      end

      // ---------- IF/ID ----------
      if (flush) begin
        ifid_valid <= 1'b0;
      end else if (!stall) begin
        ifid_valid <= 1'b1;
        ifid_ir    <= imem_rdata;
        ifid_pc    <= pc;
      end

      // ---------- PC ----------
      if (!stall) pc <= pc_next;

      if (memwb_valid) instret <= instret + 32'd1;

      // ---------- 停机判断 ----------
      if (memwb_valid && memwb_ecall) halt <= 1'b1;
    end
  end

  assign pc_out   = pc;
  assign halt_out  = halt;
  assign instret_o = instret;
endmodule

`timescale 1ns / 1ps
// 机器模式 CSR 文件（Zicsr 最小实现）+ 陷阱/中断现场记录
//
// 实现的 CSR
//   mstatus  0x300  MIE(3) / MPIE(7) / MPP(12:11)，MPP 恒为 3（只支持 M 模式）
//   misa     0x301  只读 0x4000_1100（MXL=32 + I + M）
//   mie      0x304  MSIE(3) / MTIE(7) / MEIE(11)
//   mtvec    0x305  仅直接模式，低 2 位恒 0
//   mscratch 0x340
//   mepc     0x341  低 2 位恒 0（IALIGN=32）
//   mcause   0x342  最高位 = 1 表示中断
//   mtval    0x343
//   mip      0x344  只读，来自 mip_i
//   mcycle / mcycleh        0xB00 / 0xB80
//   minstret / minstreth    0xB02 / 0xB82
//   mvendorid/marchid/mimpid/mhartid  0xF11..0xF14  只读 0
//
// 陷阱优先级：trap > mret > 普通 CSR 写。rdata 是“写入前”的旧值，符合 CSRRS/CSRRC 的语义。
// mtvec == 0 约定为“未安装处理程序”，由核决定 ecall/ebreak 退化成停机/空操作（兼容旧测试）。
module csr (
    input wire clk,
    input wire rst_n,

    // Zicsr 访问：组合读，时钟沿提交写
    input  wire [11:0] addr,
    input  wire        we,
    input  wire [31:0] wdata,
    output wire [31:0] rdata,
    output wire        exists,   // 地址已实现
    output wire        writable, // 该地址允许写

    // 陷阱 / 中断
    input wire trap,
    input wire trap_is_int,
    input wire [3:0] trap_cause,
    input wire [31:0] trap_pc,
    input wire [31:0] trap_tval,
    input wire mret,
    input wire [31:0] mip_i,  // 硬件中断挂起位（当前恒 0，接 CLINT/PLIC 时引出）

    // 计数
    input wire instret_inc,

    // 对核暴露
    output wire [31:0] mtvec_o,
    output wire [31:0] mepc_o,
    output wire [31:0] mstatus_o,
    output wire        irq_o,       // mip & mie & MIE
    output wire [ 3:0] irq_cause_o
);
  localparam [11:0] CSR_MSTATUS  = 12'h300,
                    CSR_MISA     = 12'h301,
                    CSR_MIE      = 12'h304,
                    CSR_MTVEC    = 12'h305,
                    CSR_MSCRATCH = 12'h340,
                    CSR_MEPC     = 12'h341,
                    CSR_MCAUSE   = 12'h342,
                    CSR_MTVAL    = 12'h343,
                    CSR_MIP      = 12'h344,
                    CSR_MCYCLE   = 12'hB00,
                    CSR_MINSTRET = 12'hB02,
                    CSR_MCYCLEH  = 12'hB80,
                    CSR_MINSTRETH= 12'hB82,
                    CSR_MVENDORID= 12'hF11,
                    CSR_MARCHID  = 12'hF12,
                    CSR_MIMPID   = 12'hF13,
                    CSR_MHARTID  = 12'hF14;

  reg [31:0] mstatus;
  reg [31:0] mie, mtvec, mscratch, mepc, mcause, mtval;
  reg [63:0] mcycle, minstret;

  // ---------------- 地址是否实现 / 是否可写 ----------------
  reg exists_r, writable_r;
  always @* begin
    exists_r   = 1'b1;
    writable_r = 1'b1;
    case (addr)
      CSR_MSTATUS, CSR_MIE, CSR_MTVEC, CSR_MSCRATCH,
      CSR_MEPC, CSR_MCAUSE, CSR_MTVAL,
      CSR_MCYCLE, CSR_MINSTRET, CSR_MCYCLEH, CSR_MINSTRETH:
      ;
      CSR_MISA, CSR_MIP, CSR_MVENDORID, CSR_MARCHID, CSR_MIMPID, CSR_MHARTID: writable_r = 1'b0;
      default: begin
        exists_r   = 1'b0;
        writable_r = 1'b0;
      end
    endcase
  end
  assign exists   = exists_r;
  assign writable = writable_r;

  // ---------------- 组合读 ----------------
  reg [31:0] rdata_r;
  always @* begin
    case (addr)
      CSR_MSTATUS:   rdata_r = mstatus;
      CSR_MISA:      rdata_r = 32'h4000_1100;
      CSR_MIE:       rdata_r = mie;
      CSR_MTVEC:     rdata_r = mtvec;
      CSR_MSCRATCH:  rdata_r = mscratch;
      CSR_MEPC:      rdata_r = mepc;
      CSR_MCAUSE:    rdata_r = mcause;
      CSR_MTVAL:     rdata_r = mtval;
      CSR_MIP:       rdata_r = mip_i;
      CSR_MCYCLE:    rdata_r = mcycle[31:0];
      CSR_MCYCLEH:   rdata_r = mcycle[63:32];
      CSR_MINSTRET:  rdata_r = minstret[31:0];
      CSR_MINSTRETH: rdata_r = minstret[63:32];
      default:       rdata_r = 32'b0;  // 0xF11..0xF14 也只读 0
    endcase
  end
  assign rdata = rdata_r;

  // ---------------- 中断汇总 ----------------
  // 注意：这里必须是"mstatus.MIE 为 1 时才放行"，不能写成
  //   mie & mip_i & {31'd0, mstatus[3]}
  // 那是按位与，等于 & 常量 1，只会保留 bit0（MTIE 在 bit7，永远被清掉）。
  wire [31:0] irq_src = mstatus[3] ? (mie & mip_i) : 32'd0;
  assign irq_o       = |irq_src;
  // 优先级：MEI(11) > MSI(3) > MTI(7)
  assign irq_cause_o = irq_src[11] ? 4'd11 : irq_src[3] ? 4'd3 : 4'd7;

  // ---------------- 时序 ----------------
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      mstatus  <= 32'h0000_1800;  // MPP = 3
      mie      <= 32'd0;
      mtvec    <= 32'd0;
      mscratch <= 32'd0;
      mepc     <= 32'd0;
      mcause   <= 32'd0;
      mtval    <= 32'd0;
      mcycle   <= 64'd0;
      minstret <= 64'd0;
    end else begin
      mcycle <= mcycle + 64'd1;
      if (instret_inc) minstret <= minstret + 64'd1;

      if (trap) begin
        mepc           <= {trap_pc[31:2], 2'b00};
        mcause         <= trap_is_int ? {1'b1, 27'd0, trap_cause} : {28'd0, trap_cause};
        mtval          <= trap_tval;
        mstatus[7]     <= mstatus[3];  // MPIE <- MIE
        mstatus[3]     <= 1'b0;  // MIE  <- 0
        mstatus[12:11] <= 2'b11;  // MPP  <- M
      end else if (mret) begin
        mstatus[3]     <= mstatus[7];  // MIE <- MPIE
        mstatus[7]     <= 1'b1;  // MPIE <- 1
        mstatus[12:11] <= 2'b11;  // 只支持 M 模式
      end else if (we && writable_r) begin
        case (addr)
          CSR_MSTATUS:   mstatus <= (mstatus & ~32'h0000_1888) | (wdata & 32'h0000_1888);
          CSR_MIE:       mie <= wdata & 32'h0000_0888;
          CSR_MTVEC:     mtvec <= {wdata[31:2], 2'b00};
          CSR_MSCRATCH:  mscratch <= wdata;
          CSR_MEPC:      mepc <= {wdata[31:2], 2'b00};
          CSR_MCAUSE:    mcause <= wdata;
          CSR_MTVAL:     mtval <= wdata;
          CSR_MCYCLE:    mcycle[31:0] <= wdata;
          CSR_MCYCLEH:   mcycle[63:32] <= wdata;
          CSR_MINSTRET:  minstret[31:0] <= wdata;
          CSR_MINSTRETH: minstret[63:32] <= wdata;
          default:       ;
        endcase
      end
    end
  end

  assign mtvec_o   = mtvec;
  assign mepc_o    = mepc;
  assign mstatus_o = mstatus;
endmodule

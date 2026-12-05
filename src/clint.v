`timescale 1ns/1ps
// CLINT 的最小子集：64 位 mtime + mtimecmp，产生机器定时器中断（MTIP）
//
// 地址（均落在 0xa000_xxxx 窗口内，与 NEMU/AM 的 RTC 对齐）
//   0xa000_0048  R   mtime[31:0]        （AM_TIMER_UPTIME 低 32 位）
//   0xa000_004c  R   mtime[63:32]
//   0xa000_4000  RW  mtimecmp[31:0]
//   0xa000_4004  RW  mtimecmp[63:32]
//
// 语义
//   · mtime 每个 clk 加 1（因此单位是"周期"，不是微秒；接 Difftest 时
//     读 mtime 需要 difftest_skip_ref）
//   · mtip = (mtime >= mtimecmp)，接入 mip.MTIP(bit7)，再由 mie/mstatus 决定是否陷入
//   · 复位时 mtimecmp 全 1，避免一上电就狂响中断
module clint (
    input  wire        clk,
    input  wire        rst_n,

    input  wire [31:0] addr,
    input  wire        we,        // 已含地址译码：仅当 hit 时有效
    input  wire [31:0] wdata,
    output reg  [31:0] rdata,
    output wire        hit,       // 该地址属于 CLINT 窗口

    output wire        mtip,      // 定时器中断挂起
    output wire [63:0] mtime_o
);
  localparam [15:0] A_MTIME_LO    = 16'h0048,
                    A_MTIME_HI    = 16'h004c,
                    A_MTIMECMP_LO = 16'h4000,
                    A_MTIMECMP_HI = 16'h4004;

  wire in_win = (addr[31:16] == 16'ha000);
  assign hit = in_win && (addr[15:0] == A_MTIME_LO || addr[15:0] == A_MTIME_HI ||
                          addr[15:0] == A_MTIMECMP_LO || addr[15:0] == A_MTIMECMP_HI);

  reg [63:0] mtime;
  reg [63:0] mtimecmp;

  assign mtime_o = mtime;
  assign mtip    = (mtime >= mtimecmp);

  // ---------------- 读 ----------------
  always @* begin
    case (addr[15:0])
      A_MTIME_LO:    rdata = mtime[31:0];
      A_MTIME_HI:    rdata = mtime[63:32];
      A_MTIMECMP_LO: rdata = mtimecmp[31:0];
      A_MTIMECMP_HI: rdata = mtimecmp[63:32];
      default:       rdata = 32'b0;
    endcase
  end

  // ---------------- 时序 ----------------
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      mtime    <= 64'd0;
      mtimecmp <= 64'hFFFF_FFFF_FFFF_FFFF;
    end else begin
      mtime <= mtime + 64'd1;

      if (we) begin
        case (addr[15:0])
          A_MTIMECMP_LO: mtimecmp[31:0]  <= wdata;
          A_MTIMECMP_HI: mtimecmp[63:32] <= wdata;
          default: ;   // mtime 只读
        endcase
      end
    end
  end
endmodule

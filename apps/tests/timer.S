# CLINT 定时器中断：mtime / mtimecmp -> MTIP -> mcause = 0x80000007
#   1) mtvec 指向 handler，mie.MTIE=1，mstatus.MIE=1
#   2) mtimecmp = mtime + 200，之后 handler 里不断往后推，形成周期中断
#   3) 主循环跑一会儿，确认中断真的发生过，并检查 mcause / mtime
#   4) 关中断、清 mtvec（恢复"ecall 即停机"），再 ecall 结束
    la     t0, handler
    csrw   mtvec, t0
    li     t1, 0x80             # mie.MTIE (bit7)
    csrw   mie, t1
    csrrsi x0, mstatus, 8       # mstatus.MIE = 1

    lui    t2, 0xa0000          # 0xa000_0000：mtime
    lui    s2, 0xa0004          # 0xa000_4000：mtimecmp
    li     t6, -1               # 0xFFFFFFFF
    sw     t6, 0x04(s2)         # 先禁用：mtimecmp 高位全 1
    lw     t3, 0x48(t2)         # 读 mtime 低 32 位
    addi   t3, t3, 200
    sw     t3, 0x00(s2)         # mtimecmp 低 = mtime + 200
    sw     x0, 0x04(s2)         # mtimecmp 高 = 0，正式启用

    li     x5, 0                # 中断计数（handler 里加）
    li     x6, 0                # 主循环计数
    li     s3, 3000             # 循环上限（注意别用 t2/s2：handler 依赖它们）
wait:
    addi   x6, x6, 1
    blt    x6, s3, wait

    csrw   mie, x0              # 关中断
    csrw   mtvec, x0            # 恢复"ecall = 停机"
    sltu   x9, x0, x5           # x9 = (中断次数 > 0)
    lw     x10, 0x48(t2)        # mtime 低
    lw     x11, 0x4c(t2)        # mtime 高
    sltu   x12, x0, x10         # x12 = (mtime 低 > 0)
    ecall

handler:
    csrr   x8, mcause           # 期望 0x80000007（中断 + 原因 7）
    addi   x5, x5, 1
    lw     t3, 0x48(t2)         # 读当前 mtime
    addi   t3, t3, 200
    sw     t3, 0x00(s2)         # 把下一次中断推到 mtime + 200
    sw     x0, 0x04(s2)
    mret

# EXPECT: x8  == 0x80000007
# EXPECT: x9  == 1
# EXPECT: x11 == 0
# EXPECT: x12 == 1

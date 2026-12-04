# 陷阱：ecall / 非法指令 / 只读 CSR 写 / ebreak
# handler 把 mepc/mcause/mtval/mstatus 记到 dmem[16..19]，mepc+4 后 mret 返回
    la     x1, handler
    csrw   mtvec, x1
    csrrsi x0, mstatus, 8        # MIE = 1
    li     x2, 0                 # 陷阱计数
ecall_site:
    ecall
    lw     x3, 64(x0)            # mepc
    lw     x4, 68(x0)            # mcause
    lw     x5, 72(x0)            # mtval
    lw     x6, 76(x0)            # handler 内看到的 mstatus
    csrr   x7, mstatus           # mret 之后的 mstatus
illegal_site:
    .word  0x00000000            # 非法指令
    lw     x8, 68(x0)
    lw     x9, 72(x0)
ro_site:
    csrw   misa, x0              # 只读 CSR 写入 -> 非法指令
    lw     x10, 68(x0)
    lw     x11, 72(x0)
unimpl_site:
    csrr   x14, 0x3ff            # 未实现的 CSR 地址 -> 非法指令
    lw     x15, 68(x0)
    lw     x16, 72(x0)
ebreak_site:
    ebreak
    lw     x12, 68(x0)
    addi   x13, x2, 0
    csrw   mtvec, x0             # mtvec = 0：恢复“未安装处理程序”，ecall 停机
    ecall

handler:
    csrr   x20, mcause
    csrr   x21, mepc
    csrr   x22, mtval
    csrr   x23, mstatus
    sw     x21, 64(x0)
    sw     x20, 68(x0)
    sw     x22, 72(x0)
    sw     x23, 76(x0)
    addi   x2, x2, 1
    addi   x21, x21, 4
    csrw   mepc, x21
    mret

# EXPECT: x3  == @ecall_site
# EXPECT: x4  == 11
# EXPECT: x5  == 0
# EXPECT: x6  == 0x1880
# EXPECT: x7  == 0x1888
# EXPECT: x8  == 2
# EXPECT: x9  == 0
# EXPECT: x10 == 2
# EXPECT: x11 == 0x30101073
# EXPECT: x15 == 2
# EXPECT: x16 == 0x3ff02773
# EXPECT: x12 == 3
# EXPECT: x13 == 5

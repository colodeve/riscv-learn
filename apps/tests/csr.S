# Zicsr 基础语义：六种 CSR 指令 + 只读寄存器 + 计数器
    csrr   x1, misa
    csrr   x2, mhartid
    csrr   x3, mscratch
    li     x4, 0x12345678
    csrw   mscratch, x4
    csrr   x5, mscratch
    csrrw  x6, mscratch, x0      # 读出旧值并写 0
    csrr   x7, mscratch
    li     x8, 0x0f
    csrrs  x9, mscratch, x8      # 0 | 0x0f
    csrrc  x10, mscratch, x8     # 0x0f & ~0x0f
    csrrwi x11, mscratch, 5      # 写 5
    csrrsi x12, mscratch, 2      # 5 | 2
    csrrci x13, mscratch, 1      # 7 & ~1
    csrr   x14, mscratch
    csrrs  x15, mscratch, x0     # rs1=x0 不写，只读
    csrr   x16, mscratch
    csrr   x17, mcycle
    csrr   x18, mcycle
    sltu   x19, x17, x18
    csrr   x20, minstret
    nop
    nop
    nop
    csrr   x21, minstret
    sltu   x22, x20, x21
    ecall

# EXPECT: x1  == 0x40000100
# EXPECT: x2  == 0
# EXPECT: x3  == 0
# EXPECT: x5  == 0x12345678
# EXPECT: x6  == 0x12345678
# EXPECT: x7  == 0
# EXPECT: x9  == 0
# EXPECT: x10 == 0x0f
# EXPECT: x11 == 0
# EXPECT: x12 == 5
# EXPECT: x13 == 7
# EXPECT: x14 == 6
# EXPECT: x15 == 6
# EXPECT: x16 == 6
# EXPECT: x19 == 1
# EXPECT: x22 == 1

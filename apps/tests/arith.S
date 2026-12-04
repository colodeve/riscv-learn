# 算术 / 逻辑 / 移位 / 比较
    addi x1, x0, 10
    addi x2, x0, -3
    add  x3, x1, x2
    sub  x4, x1, x2
    slli x5, x1, 2
    srli x6, x2, 1
    srai x7, x2, 1
    slt  x8, x2, x1
    sltu x9, x2, x1
    xori x10, x1, 0xff
    ori  x11, x0, 0x123
    andi x12, x1, 6
    ecall

# EXPECT: x1  == 10
# EXPECT: x2  == 0xfffffffd
# EXPECT: x3  == 7
# EXPECT: x4  == 13
# EXPECT: x5  == 40
# EXPECT: x6  == 0x7ffffffe
# EXPECT: x7  == 0xfffffffe
# EXPECT: x8  == 1
# EXPECT: x9  == 0
# EXPECT: x10 == 0xf5
# EXPECT: x11 == 0x123
# EXPECT: x12 == 2

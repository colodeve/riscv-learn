# 字节 / 半字 / 字 访存 + 符号扩展
    addi x1, x0, 0x7f
    addi x2, x0, 0x80
    sw   x0, 0(x0)
    sb   x1, 0(x0)
    sb   x2, 1(x0)
    lh   x3, 0(x0)
    lhu  x4, 0(x0)
    lb   x5, 1(x0)
    lbu  x6, 1(x0)
    addi x7, x0, 0x123
    sh   x7, 2(x0)
    lw   x8, 0(x0)
    ecall

# EXPECT: x3 == 0xffff807f
# EXPECT: x4 == 0x0000807f
# EXPECT: x5 == 0xffffff80
# EXPECT: x6 == 0x00000080
# EXPECT: x8 == 0x0123807f
# EXPECT: mem[0] == 0x0123807f

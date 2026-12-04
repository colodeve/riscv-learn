# 函数调用 / 返回 + lui / auipc
    lui   x1, 0x12345
    addi  x1, x1, 0x678
    auipc x2, 0
    jal   x3, func
after:
    auipc x4, 0
    ecall
func:
    addi  x5, x0, 1
    jalr  x0, 0(x3)

# EXPECT: x1 == 0x12345678
# EXPECT: x2 == @after - 8
# EXPECT: x3 == @after
# EXPECT: x4 == @after
# EXPECT: x5 == 1

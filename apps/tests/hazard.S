# 写后读 / load-use 相邻依赖（流水线阶段要用它验证转发和停顿）
    addi x1, x0, 7
    sw   x1, 0(x0)
    lw   x2, 0(x0)
    add  x3, x2, x1
    addi x1, x1, 1
    add  x4, x1, x0
    ecall

# EXPECT: x1 == 8
# EXPECT: x2 == 7
# EXPECT: x3 == 14
# EXPECT: x4 == 8
# EXPECT: mem[0] == 7

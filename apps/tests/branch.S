# 循环分支：1 + 2 + ... + 10
    addi x1, x0, 0
    addi x2, x0, 10
loop:
    add  x1, x1, x2
    addi x2, x2, -1
    bne  x2, x0, loop
    sw   x1, 16(x0)
    ecall

# EXPECT: x1 == 55
# EXPECT: x2 == 0
# EXPECT: mem[16] == 55

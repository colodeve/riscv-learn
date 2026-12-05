# M 扩展：8 条乘除 + 除零 / 溢出 / 符号 / 截断
    li     x1, 7
    li     x2, -3
    mul    x3, x1, x2          # -21
    mulh   x4, x1, x2          # 高 32 位（负数）
    mulhsu x5, x2, x1          # 有符号 × 无符号
    mulhu  x6, x2, x1          # 无符号 × 无符号

    li     x7, -7
    li     x8, 2
    div    x9,  x7, x8         # 向零截断：-3
    rem    x10, x7, x8         # 余数：-1
    divu   x11, x7, x8         # 0xFFFFFFF9 / 2
    remu   x12, x7, x8         # 1

    div    x13, x7, x0         # 除零 → 全 1
    rem    x14, x7, x0         # 除零 → 被除数
    li     x15, 0x80000000
    li     x16, -1
    div    x17, x15, x16       # 溢出 → INT_MIN
    rem    x18, x15, x16       # 溢出 → 0
    csrr   x19, misa
    ecall

# EXPECT: x3  == 0xffffffeb
# EXPECT: x4  == 0xffffffff
# EXPECT: x5  == 0xffffffff
# EXPECT: x6  == 0x00000006
# EXPECT: x9  == 0xfffffffd
# EXPECT: x10 == 0xffffffff
# EXPECT: x11 == 0x7ffffffc
# EXPECT: x12 == 1
# EXPECT: x13 == 0xffffffff
# EXPECT: x14 == 0xfffffff9
# EXPECT: x17 == 0x80000000
# EXPECT: x18 == 0
# EXPECT: x19 == 0x40001100
# nvboard 外设演示（RV32I）
#   1) VGA 先显示内置图案，同时用 CPU 填充帧缓冲（水平渐变），填充完切到帧缓冲
#   2) UART 打印 "Hello, RV32I!\n"，之后回显串口输入
#   3) LED = 拨码开关 SW
#   4) SEG0..3 = SW 的 4 位十六进制；SEG4..7 = 按钮 BTN
#   5) 收到 PS/2 键码时把键码显示在 SEG4..7

_start:
    lui  t0, 0x20000          # t0 = 0x2000_0000  MMIO
    lui  t1, 0x30000          # t1 = 0x3000_0000  帧缓冲
    li   s0, 0x100            # s0 = dmem 中的 7 段码表（16 项）
    li   t2, 0xfc
    sw   t2, 0(s0)
    li   t2, 0x60
    sw   t2, 4(s0)
    li   t2, 0xda
    sw   t2, 8(s0)
    li   t2, 0xf2
    sw   t2, 12(s0)
    li   t2, 0x66
    sw   t2, 16(s0)
    li   t2, 0xb6
    sw   t2, 20(s0)
    li   t2, 0xbe
    sw   t2, 24(s0)
    li   t2, 0xe0
    sw   t2, 28(s0)
    li   t2, 0xfe
    sw   t2, 32(s0)
    li   t2, 0xf6
    sw   t2, 36(s0)
    li   t2, 0xee
    sw   t2, 40(s0)
    li   t2, 0x3e
    sw   t2, 44(s0)
    li   t2, 0x9c
    sw   t2, 48(s0)
    li   t2, 0x7a
    sw   t2, 52(s0)
    li   t2, 0x9e
    sw   t2, 56(s0)
    li   t2, 0x8e
    sw   t2, 60(s0)
    addi s1, t0, 8            # s1 = UART 寄存器

    li   t2, 1
    sw   t2, 0x20(t0)         # VGA 图案模式（先让屏幕有内容）

    li   a0, 'H'
    jal  ra, putc
    li   a0, 'e'
    jal  ra, putc
    li   a0, 'l'
    jal  ra, putc
    li   a0, 'l'
    jal  ra, putc
    li   a0, 'o'
    jal  ra, putc
    li   a0, ','
    jal  ra, putc
    li   a0, ' '
    jal  ra, putc
    li   a0, 'R'
    jal  ra, putc
    li   a0, 'V'
    jal  ra, putc
    li   a0, '3'
    jal  ra, putc
    li   a0, '2'
    jal  ra, putc
    li   a0, 'I'
    jal  ra, putc
    li   a0, '!'
    jal  ra, putc
    li   a0, '\n'
    jal  ra, putc

    # ---- 用 CPU 填充 640x480 帧缓冲：水平渐变 ----
    li   t2, 0                # i
    li   t3, 16               # smoke test：只写 16 个像素
fill:
    srli t4, t2, 8
    andi t4, t4, 0xff         # 颜色 = (i >> 10) & 0xFF
    sw   t4, 0(t1)
    addi t1, t1, 4
    addi t2, t2, 1
    blt  t2, t3, fill

    sw   x0, 0x20(t0)         # 关闭图案模式，显示帧缓冲

main_loop:
    lw   t5, 0(t0)            # SW
    sw   t5, 0x10(t0)         # LED = SW
    mv   a0, t5
    jal  ra, hex4
    sw   a0, 0x14(t0)         # SEG0..3 = SW

    lw   a0, 4(t0)            # BTN
    jal  ra, hex4
    sw   a0, 0x18(t0)         # SEG4..7 = BTN

    lw   t5, 0x1c(t0)         # PS/2：{break, valid, code}
    srli t6, t5, 8
    andi t6, t6, 1
    beqz t6, no_key
    mv   a0, t5
    jal  ra, hex4
    sw   a0, 0x18(t0)         # SEG4..7 = 键码
no_key:
    lw   t5, 0x08(t0)         # UART 状态：bit0 = rx_valid
    andi t5, t5, 1
    beqz t5, no_rx
    lw   a0, 0x0c(t0)         # 取接收字节（读后清 valid）
    jal  ra, putc             # 回显
no_rx:
    j    main_loop

# ------------------------------------------------------------------
# a0 = 字符；s1 = UART 寄存器地址
putc:
    lw   t5, 0(s1)
    srli t5, t5, 1
    andi t5, t5, 1            # bit1 = tx_busy
    bnez t5, putc
    sw   a0, 0(s1)
    ret

# a0 = 32 位值；s0 = 码表 -> a0 = 4 个十六进制数字的段码
hex4:
    li   t2, 0
    li   t3, 0
hex4_loop:
    slli t4, t3, 2
    srl  t5, a0, t4
    andi t5, t5, 15
    slli t4, t5, 2
    add  t4, s0, t4
    lw   t5, 0(t4)
    slli t4, t3, 3
    sll  t5, t5, t4
    or   t2, t2, t5
    addi t3, t3, 1
    li   t4, 4
    blt  t3, t4, hex4_loop
    mv   a0, t2
    ret

# 7 段码表（位 7..0 = A,B,C,D,E,F,G,DP，1 = 点亮）

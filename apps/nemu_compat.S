# NEMU / AM 兼容性冒烟：以 MEM_BASE = 0x8000_0000 运行
#   1) 程序从 0x8000_0000 取指
#   2) 0xa000 别名窗口写 LED（0xa0000010 -> 本地 0x10）
#   3) 0xa00003f8 串口别名发送 'O' 'K'
#   4) 数据段在 0x8000_0000 处可读写
#   5) ebreak 停机
    lui  t0, 0x80000            # t0 = 0x8000_0000
    li   t5, 0x12345678
    sw   t5, 0x400(t0)          # dmem[0x80000400] = 0x12345678
    lw   t6, 0x400(t0)          # 读回

    lui  t1, 0xa0000            # t1 = 0xa000_0000（NEMU 外设窗口）
    li   t2, 0xa5a5
    sw   t2, 0x10(t1)           # LED = 0xa5a5
    li   t3, 'O'
    sw   t3, 0x3f8(t1)          # 串口发送 'O'
    li   t4, 'K'
    sw   t4, 0x3f8(t1)          # 串口发送 'K'
    ebreak

# EXPECT: x5 == 0x12345678
# EXPECT: x6 == 0x12345678

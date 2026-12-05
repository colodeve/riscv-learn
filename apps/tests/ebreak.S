# ebreak 停机：mtvec==0（未安装处理程序）时，ebreak 直接结束执行
# 对比 trap.S：那里装了 mtvec，ebreak 会被当作断点陷入（mcause=3）
    addi x1, x0, 0x123
    addi x2, x0, 7
    sw   x1, 0(x0)
    ebreak
    addi x2, x0, 0xbad          # 不应被执行
    ecall

# EXPECT: x1 == 0x123
# EXPECT: x2 == 7
# EXPECT: mem[0] == 0x123

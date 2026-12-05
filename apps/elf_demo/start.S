    .section .text.start
    .globl _start
_start:
    lui  sp, 0x80007        # 栈顶 0x8000_7000（RAM 32KB：0x8000_0000~0x8000_7fff）
    addi sp, sp, 0x7f0
    call main
1:  j 1b

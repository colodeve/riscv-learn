// 裸机 C 程序：串口输出 "ELF OK"，算点东西写进 .bss，然后 ebreak 停机
//   串口：0xa00003f8（写 = 发送字节，读 = {30'b0, tx_busy, rx_valid}）
#define SERIAL    0xa00003f8u

static void putch(char c) {
    // bit1 = tx_busy：必须等上一字节发完，否则会被覆盖丢掉
    while (*(volatile unsigned int *)SERIAL & 0x2u) {
    }
    *(volatile unsigned char *)SERIAL = (unsigned char)c;
}

static void puts_(const char *s) {
    while (*s) putch(*s++);
}

int g_counter;               // .bss

int main(void) {
    int sum = 0;
    int sq[16];
    for (int i = 0; i < 16; i++) sq[i] = i * i;
    for (int i = 0; i < 16; i++) sum += sq[i];
    g_counter = sum;         // 0+1+4+...+225 = 1240
    puts_("ELF OK\n");
    __asm__ volatile("ebreak");
    return 0;
}

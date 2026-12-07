# RV32 裸机 C 编译教程（本项目专用）

> 目标：说清楚"一段 C 代码如何变成能在自研 CPU 上跑的镜像"。
> 本文所有命令都在本机实测过（Arch Linux，`riscv64-elf-gcc 16.2.0` + `riscv64-elf-newlib 4.6.0`）。

## 1. 工具链现状

```bash
$ pacman -Qs riscv64-elf
local/riscv64-elf-binutils 2.47-1
local/riscv64-elf-gcc      16.2.0-1
local/riscv64-elf-newlib   4.6.0.20260123-1
```

| 组件 | 作用 |
|---|---|
| `riscv64-elf-gcc` | 交叉编译器（生成 RISC-V 机器码） |
| `riscv64-elf-binutils` | `ld` / `objcopy` / `objdump` / `nm` / `readelf` |
| `riscv64-elf-newlib` | C 标准库（`libc.a`）+ 头文件（`stdint.h` 等） |

验证：

```bash
riscv64-elf-gcc -march=rv32im -mabi=ilp32 -print-file-name=libc.a
# → /usr/riscv64-elf/lib/rv32im/ilp32/libc.a
```

## 2. 三个关键编译选项

| 选项 | 含义 | 不加会怎样 |
|---|---|---|
| `-march=rv32im` | 只允许 RV32I + M（乘除） | 默认 rv64gc，生成 64 位代码，CPU 不认识 |
| `-mabi=ilp32` | 32 位整数 ABI（指针 4 字节） | 用 lp64，调用约定全错 |
| `-ffreestanding` | 声明"没有宿主 OS" | 编译器可能生成 `malloc`/`printf` 调用 |

裸机还要：

| 选项 | 含义 |
|---|---|
| `-nostdlib` | 不自动链 `libc` 的启动文件（`crt0.o`） |
| `-nostartfiles` | 不链 `crti.o`/`crtn.o` |
| `-T link.ld` | 指定链接脚本（决定代码放在哪个地址） |
| `-O2` | 优化（裸机建议开，体积和速度差别很大） |

## 3. 从 C 到镜像：五步

以本项目 `apps/elf_demo` 为例（源码在仓库里，可直接跑）。

### 3.1 写源码

```c
/* hello.c —— 最小的裸机程序 */
#define SERIAL 0xa00003f8u

static void putch(char c) {
    while (*(volatile unsigned int *)SERIAL & 0x2u) { }   /* 等 tx_busy */
    *(volatile unsigned char *)SERIAL = (unsigned char)c;
}

int main(void) {
    const char *s = "Hello!\n";
    while (*s) putch(*s++);
    __asm__ volatile("ebreak");     /* AM 约定的停机指令 */
    return 0;
}
```

启动代码（第一条指令，必须有）：

```asm
/* start.S */
    .section .text.start
    .globl _start
_start:
    lui  sp, 0x80007          # 栈顶（按内存大小调整）
    call main
1:  j 1b                      # main 不该返回
```

链接脚本（决定"程序从哪开始"）：

```ld
/* link.ld */
ENTRY(_start)
SECTIONS {
  . = 0x80000000;             /* 和 soc_top 的 MEM_BASE 一致 */
  .text   : { *(.text.start) *(.text*) }
  .rodata : { *(.rodata*) }
  .data   : { *(.data*) }
  .bss    : { *(.bss*) *(COMMON) }
}
```

### 3.2 编译 + 链接

```bash
riscv64-elf-gcc -march=rv32im -mabi=ilp32 \
    -nostdlib -ffreestanding -O2 \
    -T link.ld -o hello.elf start.S hello.c
```

> 如果要调 `memcpy`/`strlen` 这类 newlib 函数，把 `-nostdlib` 换成
> `-nostartfiles`（保留 libc），还要自备 `_sbrk`、`_write` 等系统调用桩。

检查产物：

```bash
riscv64-elf-readelf -h hello.elf    # Entry point: 0x80000000
riscv64-elf-objdump -d hello.elf    # 反汇编，确认指令都在 rv32im 范围内
riscv64-elf-nm hello.elf            # 看符号地址
```

### 3.3 ELF → hex（给 `$readmemh` 用）

```bash
python3 tools/elf2hex.py hello.elf -o build/hello.hex --base 0x80000000
head -3 build/hello.hex
# 00000413
# 00009117
# ...
```

为什么需要这步：编译器只产出 ELF，而 Verilog 的 `$readmemh` 只认
"一行一个 32 位十六进制字"的文本。详见 [README 的工具链说明] 与
`tools/elf2hex.py` 的 docstring。

### 3.4 运行

```bash
iverilog -g2012 -o sim/am_test.vvp -s tb_am \
    $(ls src/*.v src/periph/*.v) sim/tb_am.v
vvp sim/am_test.vvp +hex=build/hello.hex
```

### 3.5 一条命令（推荐）

```bash
make elf-demo     # 仓库自带的 C demo：编译 → elf2hex → 仿真
make am-hello     # 用 ysyx 的 AM 库编译 hello 并运行
```

## 4. 用 ysyx AbstractMachine 库编译（推荐路线）

AM（AbstractMachine）已经把"启动代码 + 链接脚本 + putch/halt/定时器"
都封装好了，只要写 `main()`。

```bash
export AM_HOME=/home/ttt/PROJECT/ysyx-workbench/ics/abstract-machine
cd $AM_HOME/../am-kernels/kernels/hello
make ARCH=riscv32-nemu CROSS_COMPILE=riscv64-elf-
# → build/hello-riscv32-nemu.elf
```

AM 替你做了这些事：

| AM 做的事 | 对应文件 |
|---|---|
| 启动代码：设 sp、调 `_trm_init`、传 mainargs | `am/src/riscv/nemu/start.S` |
| 链接脚本：`_pmem_start=0x80000000`、留 32KB 栈 | `scripts/linker.ld` |
| `putch` → 写 `0xa00003f8` | `am/src/platform/nemu/trm.c` |
| `halt(code)` → `mv a0, code; ebreak` | 同上 |
| 定时器 `io_read(AM_TIMER_UPTIME)` → 读 `0xa0000048` | `am/src/platform/nemu/ioe/timer.c` |
| 陷入机制 CTE | `am/src/riscv/nemu/cte.c` + `trap.S` |

编译选项（AM 自动加）：

```
-march=rv32im_zicsr -mabi=ilp32 -mcmodel=medany -nostdlib -ffreestanding -static
```

> `-mcmodel=medany` 很重要：程序在 0x80000000 这种高地址，
> 默认的 `medlow` 寻址范围不够。

本项目已封装：

```bash
make am-hello                    # 默认 kernels/hello
make am-hello AM_APP=kernels/thread-os   # 换程序
```

## 5. 常见错误对照表

| 报错 | 原因 | 解决 |
|---|---|---|
| `Illegal instruction` / 仿真跑到垃圾指令 | 用了 M 扩展之外的指令 | `-march=rv32im` 明确限定 |
| `undefined reference to __atomic_exchange_4` | 用了原子操作但没 A 扩展、也没链 libatomic | 加 A 扩展，或提供单核桩（见下） |
| `undefined reference to memcpy` | `-nostdlib` 后 libc 不可用 | 改 `-nostartfiles`，或自己实现 |
| 程序跑飞、pc 乱跳 | 链接地址和 `MEM_BASE` 不一致 | `-T link.ld` 里 `. = 0x80000000` |
| 串口乱码/丢字符 | 写 UART 不等 `tx_busy` | RTL 侧加 TX FIFO（已做），或软件轮询 |
| `has a LOAD segment with RWX permissions` | 链接器安全告警 | 忽略即可，不影响裸机 |

### 原子操作桩（没有 A 扩展时）

```c
/* 单核下"读-改-写"不会被抢断，普通 load/store 就够 */
int __atomic_exchange_4(volatile void *p, int v, int memmodel) {
    int old = *(volatile int *)p;
    *(volatile int *)p = v;
    return old;
}
```

加进 AM 的 `am/src/platform/nemu/mpe.c` 即可让 `thread-os` 链接通过。

## 6. 验证清单（每写完一个 C 程序都建议走一遍）

```bash
# 1) 架构对不对
riscv64-elf-objdump -d hello.elf | grep -E "\b(mul|div|amo|flw)" | head
#    有 mul/div 正常（rv32im）；有 amo 说明混进了 A 指令

# 2) 入口地址对不对
riscv64-elf-readelf -h hello.elf | grep Entry

# 3) 段地址对不对
riscv64-elf-readelf -l hello.elf

# 4) hex 第一条指令和 elf 反汇编第一条一致
head -1 build/hello.hex
riscv64-elf-objdump -d hello.elf | sed -n '/^80000000/,+2p'
```

## 7. 与 RT-Thread 的关系

RT-Thread 的裸机 BSP 编译方式与上面完全一样（`-march=rv32im -mabi=ilp32`），
只是它自带 `rtconfig.h`、启动文件和 SCons 构建脚本。到 M3 时我们再处理。

# 在自研 RV32 核上跑 RT-Thread —— 总体方案

> 目标读者：本项目（`verilog_learn`）的维护者。本文是这个方向的**唯一计划文档**，
> 每完成一个里程碑就更新对应小节。

## 1. 最终目的（Definition of Done）

一条命令即可完成"编译 OS → 载入 → 执行 → 交互"，并且能看电路细节：

```bash
make rtt            # 编译 RT-Thread + 载入 + 运行，终端进入 msh
make rtt-trace      # 同上，额外输出 build/rtt.fst（GTKWave 打开看波形）
make rtt-diff       # 可选：同时与 NEMU 逐指令比对（仅 M 模式程序）
```

验收标准（五条全过才算完成）：

1. 终端出现 RT-Thread 的启动日志（logo + 版本 + `msh />` 提示符）
2. 多个线程在运行：`list_thread` 的计数/时间片在增长
3. 串口双向：能输入 `help`、`ps`、`free` 并看到响应
4. 波形可观察：`rtt.fst` 里能看到 trap 入口（`mcause/mepc/mstatus.MIE`）
   与上下文切换（`sp` 跳变、`mret` 后 pc 指向另一线程）
5. 不退化：既有 10 个回归用例 + `elf-demo` 仍然全绿

## 2. 为什么选 RT-Thread 而不是 xv6

决定性差异是**硬件契约**，不是 OS 逻辑。

| 维度 | xv6-rv32 | RT-Thread on AM | 本核现状 |
|---|---|---|---|
| 特权级 | S + U 双特权，`sret`、`medeleg/mideleg` | **只需 M 模式** | 有 M 模式 |
| 分页 | Sv32 必须 | 不需要 | 无 MMU |
| 中断控制器 | PLIC @ `0x0c000000` | 不需要 | 无 |
| 磁盘 | virtio-blk @ `0x10001000` + `fs.img` | 不需要 | 无 |
| 串口 | 16550 @ `0x10000000`，6 个寄存器 | **`0xa00003f8`**，1 个字节口 | 已实现（别名） |
| 定时器 | CLINT @ `0x02000000` | **`0xa0000048/4c`** | 已实现（恰好对齐） |
| 停机 | 无（一直跑） | **`ebreak`** | 已实现 |
| 工作量估计 | 4~6 周 | **2~3 周** | — |

结论：本 SoC 已经满足 AM（AbstractMachine）契约，xv6 的契约则一条都不满足。
因此**放弃 xv6，走 RT-Thread / AM 路线**。

## 3. 总体架构

```
┌──────────────────── Verilator 宿主（C++，本项目内）────────────────────┐
│                                                                      │
│   pmem[8MB]        ← 统一内存模型（RT-Thread 堆+栈约需数百 KB）        │
│   CLINT 0xa0000048 ← mtime / mtimecmp（RTL 已有，随 SoC 实例化）      │
│   UART  0xa00003f8 ← 收（rx→AM 轮询）+ 发（tx→终端）                  │
│                                                                      │
│   ┌──────────────────────────┐                                       │
│   │  自研 CPU（RTL）          │  RV32IM + M 模式 CSR + 陷阱/中断      │
│   │  rv32i_pipe / soc_top     │                                       │
│   └──────────────────────────┘                                       │
│                                                                      │
│   sdb: si N / info r / x N ADDR / p EXPR / c / q                     │
│   --trace → build/rtt.fst    --diff → NEMU（可选）                    │
└──────────────────────────────────────────────────────────────────────┘
```

关键取舍：

- **OS 在 CPU 上跑**（CPU 是唯一执行者），宿主只负责内存/设备/交互/观测。
- **NEMU 是可选真值对照**，不是宿主。它只能比 M 模式程序的 GPR/pc
  （`CPU_state` 里没有 CSR），所以只用于"指令语义"层面的回归。
- **"看电路细节"只能靠 Verilator 波形**：NEMU 是 C 程序，看不到 RTL。

## 4. 缺口清单

### 4.1 RTL（本项目）

| 项 | 现状 | 要做什么 | 里程碑 |
|---|---|---|---|
| 内存容量 | 16KB | 外置到 C++ 8MB，RTL 只留接口 | M1 |
| `mip.MTIP` 中断 | 已接 `core_mip` | 验证能真正进 `mtvec` | M2 |
| `mscratch` / `mepc` / `mret` | 已有 | — | — |
| 串口接收 | `uart.v` 有 rx | 把 `rx_valid/rx_data` 接到 MMIO（已接） | M4 |
| A 扩展（`atomic_xchg`） | 无 | 见 4.2，先用桩 | M1 |

### 4.2 AM（ysyx-workbench/ics/abstract-machine）

| 项 | 现状 | 要做什么 |
|---|---|---|
| `am/src/riscv/nemu/cte.c` | **空壳**：`__am_irq_handle` 只认 default、`kcontext` 返回 NULL、`ienabled` 恒 false、`iset` 空 | 全部实现 |
| `am/src/riscv/nemu/trap.S` | 保存/恢复基本完整 | 核对 `mcause/mepc/mstatus` 都进了 `Context` |
| 周期中断源 | nemu 平台没有 | 把 CLINT 的 MTIP 注册进来（平台层几十行） |
| `atomic_xchg` | 走 `atomic_exchange` → `__atomic_exchange_4` | 单核桩：普通 load/store |

> 工具链备注：本机只有 `riscv64-elf-gcc`（无 newlib）。
> 因此 (a) AM 的 `Makefile` 需加 `-ffreestanding`；
> (b) 需要本项目的 `sim/am_compat/include/limits.h` 垫片（通过 `CFLAGS=-I...` 注入）。

### 4.3 RT-Thread

| 项 | 说明 |
|---|---|
| 源码 | 本机没有，需 `git clone https://gitee.com/rtthread/rt-thread`（或课程提供版本） |
| BSP | 适配到 AM：单核、无 MMU、无设备框架、`putch` 走 AM |
| `rtconfig.h` | `RT_USING_HEAP`、`RT_USING_CONSOLE`、`RT_TICK_PER_SECOND=100` |

## 5. 里程碑与验收

| 里程碑 | 内容 | 验收 | 预估 |
|---|---|---|---|
| **M0** | AM `hello` 在本核上打印 | 终端出现 `Hello, AbstractMachine!` | 0.5 天 |
| **M1** | 内存外置 8MB + 原子桩 | 回归全绿 + M0 仍通过 | 1~2 天 |
| **M2** | AM CTE + 定时器中断 → `thread-os` 跑起来 | 5 线程交替打印，波形可见切栈 | 3~5 天 |
| **M3** | RT-Thread 启动 + msh | 出现 `msh />`，`list_thread` 有输出 | 3~5 天 |
| **M4** | 串口双向 + sdb + 波形打磨 | 能输入命令；`make rtt-trace` 出 FST | 1~2 天 |

**M2 是分水岭**：`ics/am-kernels/kernels/thread-os` 是一个 60 行的迷你内核，
包含 5 个线程、`kcontext`、`yield`、`iset(true)` 抢占 —— RT-Thread 需要的机制
它全都用一遍，但代码量小十倍，出错好查。

## 6. 风险与对策

| 风险 | 影响 | 对策 |
|---|---|---|
| AM CTE 全空壳 | M2 的主要工作量 | 以 `thread-os` 为验收器，单步 + 波形定位 |
| AM 平台无周期中断 | 无法抢占 | 用本 SoC 的 CLINT MTIP；先在 M2 验证 |
| RT-Thread 源码获取 | 阻塞 M3 | gitee 镜像；退路是 `thread-os`（本身即迷你 RTOS） |
| 无 newlib | 编译失败 | `-ffreestanding` + `sim/am_compat` 垫片（已验证可行） |
| 单核 vs 多核 | 配置差异 | `CPUS=1` / `RT_THREAD_...` 单核配置 |

## 7. 目录约定（本项目内新增）

```
sim/am_compat/include/limits.h   # 裸机头文件垫片
sim/tb_am.v                      # AM 程序运行器（UART 监视）
sim/veri/                        # Verilator 宿主（M1 起扩展）
tools/elf2hex.py                 # ELF → hex（已有）
docs/rtthread-plan.md            # 本文档
```

## 8. 进度记录

- [x] **M0**：AM `hello` 在本核上打印 `Hello, AbstractMachine!` ✅

      ```bash
      make am-hello
      # → Hello, AbstractMachine!
      #   mainargs = '...'
      #   [am] HALT pc=800000c8 cycles=1344 uart_bytes=96
      ```

      三个前置条件（都已落地）：
      1. `abstract-machine/Makefile` 的 `CFLAGS` 增加 `-ffreestanding`
         （本机 riscv64-elf-gcc 无 newlib，`<stdint.h>` 需要它）
      2. `sim/am_compat/include/limits.h`：GCC 的 limits.h 会 `include_next`
         找 libc 版本，这里提供最小实现（经 `CFLAGS=-I...` 注入）
      3. `sim/tb_am.v`：MEM_WORDS=16384（AM 默认栈顶在镜像后 32KB）
      4. `mmio` 增加 UART TX FIFO（AM 的 `putch` 不等 busy，否则丢字符）
- [ ] M1：内存外置
- [ ] M2：CTE + thread-os
- [ ] M3：RT-Thread + msh
- [ ] M4：交互 + 波形

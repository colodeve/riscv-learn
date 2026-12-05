IVERILOG ?= iverilog
VVP      ?= vvp
IVFLAGS  ?= -g2012

SRC := src
SIM := sim
HEX := $(SRC)/program.hex

CORE_SRCS := $(SRC)/32bit_alu.v $(SRC)/control.v $(SRC)/alu_decoder.v \
             $(SRC)/imm_gen.v $(SRC)/csr.v $(SRC)/sys_dec.v \
             $(SRC)/ram.v $(SRC)/regfile.v \
             $(SRC)/rom.v $(SRC)/rv32i_core.v $(SRC)/rv32i_single.v

SOC_SRCS := $(CORE_SRCS) $(SRC)/rv32i_pipe.v $(SRC)/mmio.v $(SRC)/clint.v \
            $(SRC)/soc_top.v \
            $(wildcard $(SRC)/periph/*.v)

.PHONY: all core run decodetest memtest regfile regress regress-pipe compare soc soc-pipe asm gui diagrams interactive netlist nemucompat veri-build elf2hex elf2hex-selftest elf-demo am-hello check clean

all: core

# ------------------------- 单周期核 -------------------------
core: $(SIM)/core.vvp

$(SIM)/core.vvp: $(CORE_SRCS) $(SIM)/tb_single.v $(HEX)
	$(IVERILOG) $(IVFLAGS) -o $@ $(CORE_SRCS) $(SIM)/tb_single.v

run: $(SIM)/core.vvp
	$(VVP) $(SIM)/core.vvp +hex=$(HEX)

# ------------------------- 译码单元测试 -------------------------
decodetest: $(SIM)/decode.vvp
	$(VVP) $(SIM)/decode.vvp

$(SIM)/decode.vvp: $(SRC)/32bit_alu.v $(SRC)/imm_gen.v $(SRC)/control.v \
                   $(SRC)/alu_decoder.v $(SIM)/tb_decode.v
	$(IVERILOG) $(IVFLAGS) -o $@ $^

# ------------------------- 访存宽度测试 -------------------------
memtest: $(SIM)/mem.vvp $(SRC)/program2.hex
	$(VVP) $(SIM)/mem.vvp +hex=$(SRC)/program2.hex

$(SIM)/mem.vvp: $(CORE_SRCS) $(SIM)/tb_mem.v
	$(IVERILOG) $(IVFLAGS) -o $@ $(CORE_SRCS) $(SIM)/tb_mem.v

# ------------------------- 寄存器堆测试 -------------------------
regfile: $(SIM)/regfile.vvp
	$(VVP) $(SIM)/regfile.vvp

$(SIM)/regfile.vvp: $(SRC)/regfile.v $(SIM)/regfile_tb.v
	$(IVERILOG) $(IVFLAGS) -o $@ $^

# ------------------------- SoC 集成测试（约 15s）-------------------------
soc: $(SIM)/soc.vvp
	$(VVP) $(SIM)/soc.vvp

$(SIM)/soc.vvp: $(SOC_SRCS) $(SIM)/tb_soc.v apps/demo.hex
	$(IVERILOG) $(IVFLAGS) -o $@ -s tb_soc $(SOC_SRCS) $(SIM)/tb_soc.v

## SoC 集成测试用五级流水线核跑
soc-pipe:
	$(IVERILOG) $(IVFLAGS) -o $(SIM)/soc_pipe.vvp -s tb_soc -Ptb_soc.USE_PIPE=1 $(SOC_SRCS) $(SIM)/tb_soc.v
	$(VVP) $(SIM)/soc_pipe.vvp

# ------------------------- Verilator 快速回归 -------------------------
# 把 RTL 编成 C++ 可执行文件，单个程序从 ~50ms 降到 ~3ms（约 15~20x）
VERI_OUT   := build/veri
VERI_FLAGS := --cc --exe --build -j 0 -O3 -Wno-fatal -Wno-WIDTH \
              -Wno-UNUSEDSIGNAL -Wno-PINMISSING -Wno-CASEINCOMPLETE
VERI_SRCS  := $(wildcard $(SRC)/*.v) $(wildcard $(SRC)/periph/*.v) \
              sim/veri/tb_top.v sim/veri/main.cpp
VERI_BINS  := $(VERI_OUT)/obj_mc/regress_mc $(VERI_OUT)/obj_pipe/regress_pipe

## 编译两个核的 Verilator 回归可执行文件
veri-build: $(VERI_BINS)

$(VERI_OUT)/obj_mc/regress_mc: $(VERI_SRCS)
	verilator $(VERI_FLAGS) --top-module tb_top -GMEM_BASE=0 -GMEM_WORDS=1024 \
	  -GCORE_PIPE=0 --Mdir $(VERI_OUT)/obj_mc -o regress_mc $(VERI_SRCS)

$(VERI_OUT)/obj_pipe/regress_pipe: $(VERI_SRCS)
	verilator $(VERI_FLAGS) --top-module tb_top -GMEM_BASE=0 -GMEM_WORDS=1024 \
	  -GCORE_PIPE=1 --Mdir $(VERI_OUT)/obj_pipe -o regress_pipe $(VERI_SRCS)

# ------------------------- 多程序回归 -------------------------
regress:
	python3 tools/regress.py

## 同一批程序用五级流水线核跑（对比 CPI）
regress-pipe:
	python3 tools/regress.py --pipe

## 多周期 vs 五级流水线：CPI 对比表
compare:
	python3 tools/regress.py --compare

# ------------------------- NEMU / AM 兼容性 -------------------------
## MEM_BASE=0x8000_0000 + 0xa000 外设窗口 + ebreak 停机
nemucompat: $(SIM)/nemu_compat.vvp
	$(VVP) $(SIM)/nemu_compat.vvp

$(SIM)/nemu_compat.vvp: $(SOC_SRCS) $(SIM)/tb_nemu_compat.v apps/nemu_compat.hex
	$(IVERILOG) $(IVFLAGS) -o $@ -s tb_nemu_compat $(SOC_SRCS) $(SIM)/tb_nemu_compat.v

apps/nemu_compat.hex: apps/nemu_compat.S tools/rvas.py
	python3 tools/rvas.py $< -o $@

# ------------------------- AM / RT-Thread -------------------------
# 依赖外部 ysyx-workbench 的 abstract-machine（可覆盖 AM_HOME）
AM_HOME   ?= $(HOME)/PROJECT/ysyx-workbench/ics/abstract-machine
AM_APPS   ?= $(AM_HOME)/../am-kernels
AM_APP    ?= kernels/hello
AM_CROSS  ?= riscv64-elf-
AM_COMPAT := $(CURDIR)/sim/am_compat/include

## M0：用 AM 编译 hello 并在本核上运行（终端应打印 Hello, AbstractMachine!）
am-hello: $(SIM)/am_test.vvp
	CFLAGS="-I$(AM_COMPAT)" $(MAKE) -C $(AM_APPS)/$(AM_APP) \
	    ARCH=riscv32-nemu CROSS_COMPILE=$(AM_CROSS)
	python3 tools/elf2hex.py \
	    $(AM_APPS)/$(AM_APP)/build/$(notdir $(AM_APP))-riscv32-nemu.elf \
	    -o build/am_$(notdir $(AM_APP)).hex --base 0x80000000
	$(VVP) $(SIM)/am_test.vvp +hex=build/am_$(notdir $(AM_APP)).hex

$(SIM)/am_test.vvp: $(SOC_SRCS) $(SIM)/tb_am.v
	$(IVERILOG) $(IVFLAGS) -o $@ -s tb_am $(SOC_SRCS) $(SIM)/tb_am.v

# ------------------------- 全部测试 -------------------------
check: run memtest decodetest regfile regress soc nemucompat

# ------------------------- ELF -> hex -------------------------
# 用法：make elf2hex ELF=path/to/img.elf [HEXOUT=build/img.hex] [BASE=0x80000000]
## AM / xv6 的 ELF 镜像转成 $readmemh 可加载的 hex
elf2hex:
	@test -n "$(ELF)" || (echo "用法: make elf2hex ELF=img.elf [HEXOUT=out.hex] [BASE=0x80000000]"; exit 1)
	python3 tools/elf2hex.py $(ELF) -o $(if $(HEXOUT),$(HEXOUT),$(basename $(ELF)).hex) $(if $(BASE),--base $(BASE),)

## elf2hex 自检（不需要 RISC-V 工具链）
elf2hex-selftest:
	python3 tools/elf2hex.py --selftest

# ------------------------- ELF 端到端演示 -------------------------
# 需要 riscv64-elf-gcc（Arch: riscv64-elf-gcc）。程序链接在 0x8000_0000，
# 编译 -> elf2hex -> 在 MEM_BASE=0x8000_0000 的 SoC 上跑，检查串口与 .bss
RVCC   ?= riscv64-elf-gcc
RVFLAGS = -march=rv32im -mabi=ilp32 -nostdlib -ffreestanding -O2
ELF_DIR := apps/elf_demo

$(ELF_DIR)/hello.elf: $(ELF_DIR)/start.S $(ELF_DIR)/hello.c $(ELF_DIR)/link.ld
	$(RVCC) $(RVFLAGS) -T $(ELF_DIR)/link.ld -o $@ $(ELF_DIR)/start.S $(ELF_DIR)/hello.c

## ELF 端到端：链接 -> elf2hex -> 仿真（检查串口输出与内存结果）
elf-demo: $(SIM)/elf_test.vvp
	$(VVP) $(SIM)/elf_test.vvp +hex=$(ELF_DIR)/hello.hex

$(SIM)/elf_test.vvp: $(SOC_SRCS) $(SIM)/tb_elf.v $(ELF_DIR)/hello.hex
	$(IVERILOG) $(IVFLAGS) -o $@ -s tb_elf $(SOC_SRCS) $(SIM)/tb_elf.v

$(ELF_DIR)/hello.hex: $(ELF_DIR)/hello.elf tools/elf2hex.py
	python3 tools/elf2hex.py $< -o $@ --base 0x80000000

# ------------------------- 工具 / GUI -------------------------
asm:
	python3 tools/rvas.py apps/demo.S -o apps/demo.hex

gui:
	$(MAKE) -C vsim
	$(MAKE) -C vsim run

# ------------------------- 结构图 -------------------------
# 01 模块层次：yosys 导出 JSON -> hier_dot.py -> graphviz
# 02/03/04：手写 .dot（数据通路 / 地址空间 / 状态机）
# ref_*：yosys show 直接生成的原始网表图（EDA 视角，参考用）
DIAG := docs/diagrams

diagrams:
	mkdir -p build/diagrams
	yosys -q -p "read_verilog -sv src/*.v src/periph/*.v; \
	             chparam -set FB_W 8 -set FB_H 8 -set IDX_W 6 vga; \
	             chparam -set MEM_WORDS 64 soc_top; \
	             hierarchy -top soc_top; proc; write_json build/diagrams/soc_top.json"
	python3 tools/hier_dot.py build/diagrams/soc_top.json $(DIAG)/01_module_hierarchy.dot
	for f in $(DIAG)/*.dot; do dot -Tsvg $$f -o $${f%.dot}.svg; done
	@echo "图已生成到 $(DIAG)/"

## 交互版：点击节点/连线高亮，点空白取消（浏览器 / VS Code Simple Browser 打开）
interactive:
	python3 tools/svg_interactive.py $(DIAG)
	@echo "打开 $(DIAG)/interactive/index.html"

netlist:
	yosys -q -p "read_verilog -sv src/*.v src/periph/*.v; \
	             hierarchy -top rv32i_core; proc; opt_clean; \
	             show -format svg -prefix $(DIAG)/ref_rv32i_core_netlist rv32i_core"


clean:
	rm -f $(SIM)/*.vvp $(SIM)/*.vcd
	rm -rf build
	$(MAKE) -C vsim clean

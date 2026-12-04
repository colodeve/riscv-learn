TOPNAME    = soc_top
NXDC_FILES = constr/soc_top.nxdc
INC_PATH  ?=

VERILATOR = verilator
VERILATOR_CFLAGS += -MMD --build -cc -O3 \
                    --x-assign fast --x-initial fast --noassert \
                    -Wno-fatal -Wno-PINMISSING -Wno-UNUSEDSIGNAL -Wno-WIDTHEXPAND

BUILD_DIR = ./build
OBJ_DIR   = $(BUILD_DIR)/obj_dir
BIN       = $(BUILD_DIR)/$(TOPNAME)
ROOT      = $(abspath ..)

default: $(BIN) compile_flags.txt

$(shell mkdir -p $(BUILD_DIR))

# 引脚约束 -> auto_bind.cpp
SRC_AUTO_BIND = $(abspath $(BUILD_DIR)/auto_bind.cpp)
$(SRC_AUTO_BIND): $(NXDC_FILES)
	python3 $(NVBOARD_HOME)/scripts/auto_pin_bind.py $^ $@

VSRCS = $(shell find $(ROOT)/src -name "*.v")
CSRCS = $(shell find $(abspath ./csrc) -name "*.cpp")
CSRCS += $(SRC_AUTO_BIND)

include $(NVBOARD_HOME)/scripts/nvboard.mk

INCFLAGS = $(addprefix -I, $(INC_PATH))
CXXFLAGS += $(INCFLAGS) -DTOP_NAME="\"V$(TOPNAME)\""

$(BIN): $(VSRCS) $(CSRCS) $(NVBOARD_ARCHIVE)
	@rm -rf $(OBJ_DIR)
	$(VERILATOR) $(VERILATOR_CFLAGS) \
		--top-module $(TOPNAME) $^ \
		$(addprefix -CFLAGS , $(CXXFLAGS)) $(addprefix -LDFLAGS , $(LDFLAGS)) \
		--Mdir $(OBJ_DIR) --exe -o $(abspath $(BIN))

all: default

# clangd 不读 Makefile，只认 compile_commands.json / compile_flags.txt。
# 这里按实际编译参数生成一份，放在 vsim/ 下（对 csrc/ 生效）。
compile_flags.txt: Makefile
	@printf '%s\n' \
	  '-xc++' \
	  '-std=c++17' \
	  '-I$(NVBOARD_HOME)/usr/include' \
	  '-I$(abspath $(OBJ_DIR))' \
	  '-I/usr/share/verilator/include' \
	  '-I/usr/share/verilator/include/vltstd' \
	  $(shell sdl2-config --cflags) \
	  '-DTOP_NAME=V$(TOPNAME)' > $@
	@echo "+ clangd 参数 -> $(CURDIR)/compile_flags.txt"

# 程序里的 INIT_FILE 是相对仓库根目录的路径，所以从根目录运行
run: $(BIN)
	cd $(ROOT) && ./vsim/build/$(TOPNAME)

clean:
	rm -rf $(BUILD_DIR) compile_flags.txt

.PHONY: default all run clean clangd

clangd: compile_flags.txt

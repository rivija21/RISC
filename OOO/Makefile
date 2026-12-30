CROSS ?= riscv64-unknown-elf-
CC_RV = $(CROSS)gcc
OBJDUMP = $(CROSS)objdump
CXX ?= g++
CXXFLAGS ?= -O2 -std=c++17 -Wall -Wextra
VERILATOR ?= verilator
RVTESTS ?= ext/riscv-tests
B := build

RV_ARCH = -march=rv32im_zicsr_zifencei -mabi=ilp32
ASM_FLAGS = $(RV_ARCH) -Wl,--no-warn-rwx-segments -static -mcmodel=medany -fvisibility=hidden -nostdlib -nostartfiles

.PHONY: all deps iss tests isa-tests directed bench test-iss sim sim-trace regress model sweep clean
all: iss model sim

deps:
	@test -d $(RVTESTS) || (mkdir -p ext && git clone --depth 1 https://github.com/riscv-software-src/riscv-tests.git $(RVTESTS) \
	  && cd $(RVTESTS) && git submodule update --init --depth 1)

ISS_SRC = iss/iss.cpp
iss: $(B)/iss
$(B)/iss: iss/main.cpp $(ISS_SRC) iss/*.h
	@mkdir -p $(B)
	$(CXX) $(CXXFLAGS) -Iiss -o $@ iss/main.cpp $(ISS_SRC)

RV32UI = simple add addi and andi auipc beq bge bgeu blt bltu bne fence_i jal jalr lb lbu lh lhu lui lw \
         ld_st st_ld or ori sb sh sll slli slt slti sltiu sltu sra srai srl srli sub sw xor xori
RV32UM = mul mulh mulhsu mulhu div divu rem remu
RV32MI = csr illegal ma_addr ma_fetch mcsr sbreak scall shamt lh-misaligned lw-misaligned sh-misaligned sw-misaligned
ISA_ELFS = $(addprefix $(B)/tests/isa/rv32ui-p-,$(RV32UI)) $(addprefix $(B)/tests/isa/rv32um-p-,$(RV32UM)) \
           $(addprefix $(B)/tests/isa/rv32mi-p-,$(RV32MI))
ISA_INC = -I$(RVTESTS)/env/p -I$(RVTESTS)/isa/macros/scalar

isa-tests: $(ISA_ELFS)
$(B)/tests/isa/rv32ui-p-%: $(RVTESTS)/isa/rv32ui/%.S
	@mkdir -p $(dir $@)
	$(CC_RV) $(ASM_FLAGS) $(ISA_INC) -T$(RVTESTS)/env/p/link.ld $< -o $@
$(B)/tests/isa/rv32um-p-%: $(RVTESTS)/isa/rv32um/%.S
	@mkdir -p $(dir $@)
	$(CC_RV) $(ASM_FLAGS) $(ISA_INC) -T$(RVTESTS)/env/p/link.ld $< -o $@
$(B)/tests/isa/rv32mi-p-%: $(RVTESTS)/isa/rv32mi/%.S
	@mkdir -p $(dir $@)
	$(CC_RV) $(ASM_FLAGS) $(ISA_INC) -T$(RVTESTS)/env/p/link.ld $< -o $@

DIRECTED = $(patsubst tests/directed/%.S,$(B)/tests/directed/%,$(wildcard tests/directed/*.S))
directed: $(DIRECTED)
$(B)/tests/directed/%: tests/directed/%.S tests/directed/env.h bench/env/link.ld
	@mkdir -p $(dir $@)
	$(CC_RV) $(ASM_FLAGS) -Itests/directed -Tbench/env/link.ld $< -o $@

BENCH_CFLAGS = $(RV_ARCH) -Wl,--no-warn-rwx-segments -static -mcmodel=medany -O2 -ffreestanding -fno-common -fno-builtin-printf \
               -fno-tree-loop-distribute-patterns -nostdlib -nostartfiles -DPREALLOCATE=1 \
               -Ibench/env/include -I$(RVTESTS)/env -I$(RVTESTS)/benchmarks/common
BENCH_ENV = bench/env/crt.S bench/env/syscalls.c
RVT_BENCH = median qsort rsort towers vvadd multiply spmv memcpy
OWN_BENCH = $(patsubst bench/src/%.c,%,$(wildcard bench/src/*.c))
BENCH_ELFS = $(addprefix $(B)/bench/,$(RVT_BENCH) $(OWN_BENCH))
bench: $(BENCH_ELFS)
$(B)/bench/%: $(RVTESTS)/benchmarks/%/*.c $(BENCH_ENV) bench/env/link.ld
	@mkdir -p $(dir $@)
	$(CC_RV) $(BENCH_CFLAGS) -I$(RVTESTS)/benchmarks/$* -Tbench/env/link.ld $(BENCH_ENV) $(wildcard $(RVTESTS)/benchmarks/$*/*.c) -o $@ -lgcc
$(B)/bench/%: bench/src/%.c $(BENCH_ENV) bench/env/link.ld
	@mkdir -p $(dir $@)
	$(CC_RV) $(BENCH_CFLAGS) -Tbench/env/link.ld $(BENCH_ENV) $< -o $@ -lgcc

tests: isa-tests directed bench

test-iss: $(B)/iss
	@scripts/run_tests.py --runner iss

RTL_PKG = rtl/ooo_pkg.sv
RTL_SRC = $(RTL_PKG) $(filter-out $(RTL_PKG),$(wildcard rtl/*.sv)) tb/tb_top.sv
VFLAGS = --cc --exe --build -j 0 -O3 --top-module tb_top +define+PIPEVIEW -Wall -Wno-fatal -Wno-UNUSEDSIGNAL \
           -Wno-UNUSEDPARAM -Wno-PINCONNECTEMPTY --x-assign fast --x-initial fast \
           -CFLAGS "-O2 -std=c++17 -I$(CURDIR)/iss" --Mdir $(B)/verilator
sim: $(B)/sim
$(B)/sim: $(RTL_SRC) tb/sim_main.cpp $(ISS_SRC) iss/*.h
	$(VERILATOR) $(VFLAGS) $(RTL_SRC) $(CURDIR)/tb/sim_main.cpp $(CURDIR)/$(ISS_SRC) -o $(CURDIR)/$@

sim-trace: $(B)/sim-trace
$(B)/sim-trace: $(RTL_SRC) tb/sim_main.cpp $(ISS_SRC) iss/*.h
	$(VERILATOR) $(VFLAGS) --trace $(RTL_SRC) $(CURDIR)/tb/sim_main.cpp $(CURDIR)/$(ISS_SRC) -o $(CURDIR)/$@ --Mdir $(B)/verilator-trace

regress: $(B)/sim $(B)/iss
	@scripts/run_tests.py --runner sim --random 200

model: $(B)/model
$(B)/model: model/*.cpp model/*.h $(ISS_SRC) iss/*.h
	@mkdir -p $(B)
	$(CXX) $(CXXFLAGS) -Iiss -Imodel -o $@ model/model_main.cpp model/ooo_model.cpp $(ISS_SRC)

sweep: $(B)/model
	@scripts/sweep.py

clean:
	rm -rf $(B)

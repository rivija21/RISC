# Makefile - builds every test program into sw/build/*.hex ($readmemh format)
#
# Requires a RISC-V GCC (riscv64-unknown-elf-gcc works: it has rv32 multilibs).
# Prebuilt .hex files are already in sw/build/, so you only need this if you
# change the software.
#
#   make            build everything
#   make clean

CROSS   ?= riscv64-unknown-elf-
CC      := $(CROSS)gcc
OBJCOPY := $(CROSS)objcopy
OBJDUMP := $(CROSS)objdump
BIN2HEX := python3 ../tools/bin2hex.py

RT      ?= ../../riscv-tests
B       := build
RAM     := 16384

CFLAGS  := -mabi=ilp32 -O2 -ffreestanding -fno-builtin -nostdlib -nostartfiles \
           -fno-tree-loop-distribute-patterns -Wall -Icommon -Tcommon/link.ld -Wl,--no-warn-rwx-segments
ASFLAGS := -mabi=ilp32 -nostdlib -nostartfiles -Tcommon/link.ld -Wl,--no-warn-rwx-segments

UI_TESTS := simple add addi and andi auipc beq bge bgeu blt bltu bne fence_i jal jalr \
            lb lbu lh lhu lw ld_st lui or ori sb sh st_ld sw sll slli slt slti sltiu sltu \
            sra srai srl srli sub xor xori
UM_TESTS := mul mulh mulhsu mulhu div divu rem remu

HEX := $(patsubst %,$(B)/rv32ui-%.hex,$(UI_TESTS)) \
       $(patsubst %,$(B)/rv32um-%.hex,$(UM_TESTS)) \
       $(B)/trap_test.hex $(B)/hello.hex $(B)/timer_demo.hex $(B)/memtest.hex \
       $(B)/bench_rv32i.hex $(B)/bench_rv32im.hex $(B)/fpga_demo.hex \
       $(B)/irq_stress_rv32i.hex $(B)/irq_stress_rv32im.hex

all: $(HEX)

$(B):
	mkdir -p $(B)

# ---- official riscv-tests (with our env/riscv_test.h) -----------------------
TFLAGS = -Itests/env -I$(RT)/isa/macros/scalar
$(B)/rv32ui-%.elf: $(RT)/isa/rv32ui/%.S | $(B)
	$(CC) -march=rv32i_zicsr_zifencei $(ASFLAGS) $(TFLAGS) $< -o $@
$(B)/rv32um-%.elf: $(RT)/isa/rv32um/%.S | $(B)
	$(CC) -march=rv32im_zicsr $(ASFLAGS) $(TFLAGS) $< -o $@

# ---- our tests / programs -----------------------------------------------------
COMMON := common/crt0.S common/lib.c
$(B)/trap_test.elf: tests/trap_test.S | $(B)
	$(CC) -march=rv32i_zicsr $(ASFLAGS) $< -o $@
$(B)/hello.elf: programs/hello.c $(COMMON) | $(B)
	$(CC) -march=rv32i_zicsr $(CFLAGS) $^ -lgcc -o $@
$(B)/timer_demo.elf: programs/timer_demo.c $(COMMON) | $(B)
	$(CC) -march=rv32i_zicsr $(CFLAGS) $^ -lgcc -o $@
$(B)/memtest.elf: programs/memtest.c $(COMMON) | $(B)
	$(CC) -march=rv32i_zicsr $(CFLAGS) $^ -lgcc -o $@
$(B)/bench_rv32i.elf: programs/bench.c $(COMMON) | $(B)
	$(CC) -march=rv32i_zicsr $(CFLAGS) $^ -lgcc -o $@
$(B)/bench_rv32im.elf: programs/bench.c $(COMMON) | $(B)
	$(CC) -march=rv32im_zicsr $(CFLAGS) $^ -lgcc -o $@
$(B)/irq_stress_rv32i.elf: tests/irq_stress.c $(COMMON) | $(B)
	$(CC) -march=rv32i_zicsr $(CFLAGS) $^ -lgcc -o $@
$(B)/irq_stress_rv32im.elf: tests/irq_stress.c $(COMMON) | $(B)
	$(CC) -march=rv32im_zicsr $(CFLAGS) $^ -lgcc -o $@
# 4 KiB image for the FPGA build (fpga_top default RAM size)
$(B)/fpga_demo.elf: programs/fpga_demo.c $(COMMON) | $(B)
	$(CC) -march=rv32i_zicsr $(CFLAGS) -Wl,--defsym=__ram_size=4096 $^ -lgcc -o $@
$(B)/fpga_demo.hex: $(B)/fpga_demo.elf
	$(OBJCOPY) -O binary $< $(B)/fpga_demo.bin
	$(BIN2HEX) $(B)/fpga_demo.bin $@ --size 4096
	$(OBJDUMP) -d $< > $(B)/fpga_demo.dis

# ---- elf -> bin -> hex (+ disassembly for debugging) --------------------------
$(B)/%.hex: $(B)/%.elf
	$(OBJCOPY) -O binary $< $(B)/$*.bin
	$(BIN2HEX) $(B)/$*.bin $@ --size $(RAM)
	$(OBJDUMP) -d $< > $(B)/$*.dis

.PRECIOUS: $(B)/%.elf
clean:
	rm -rf $(B)

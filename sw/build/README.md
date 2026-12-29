This directory contains the compiled software programs directly. 

`.elf` - Executable and Linkable Format

`.hex` - Hexadecimal memory image (loaded into the memory through INIT\_FILE or +hex=<file>)

`.dis` - disassembly listing (lists every memory address alongside its raw 32-bit hex encoding and the decoded RISC-V assembly instruction along with function labels)



These are comipled using RISC-V GCC toolchain (CROSS ?= riscv64-unknown-elf-), RV32I/IM






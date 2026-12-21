5 stage pipelined computer. (hardwired control only in this initial revision)





ROM-table (control\_rom.sv) version of pipe\_core, is a \~5-line change. (control\_rom with `HAS\_M = 1'b1` outputs the exact same `ctrl\_t` word as `control\_hardwired` bit-for-bit)


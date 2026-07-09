# smoke.s - exercises ALU, forwarding, load-use, store/load, branch, jal, jalr
        addi x1, x0, 5          # x1 = 5
        addi x2, x0, 10         # x2 = 10
        add  x3, x1, x2         # x3 = 15   (EX->EX forward of x2, MEM->EX of x1)
        sub  x4, x2, x1         # x4 = 5
        and  x5, x3, x4         # x5 = 15 & 5 = 5
        or   x6, x1, x2         # x6 = 15
        xor  x7, x3, x1         # x7 = 15 ^ 5 = 10
        slli x8, x1, 2          # x8 = 20
        srli x9, x2, 1          # x9 = 5
        slt  x10, x1, x2        # x10 = 1
        sw   x3, 0(x0)          # mem[0] = 15
        sw   x4, 4(x0)          # mem[1] = 5
        lw   x11, 0(x0)         # x11 = 15  (load)
        add  x12, x11, x1       # x12 = 20  (load-use hazard: needs a stall)
        lw   x13, 4(x0)         # x13 = 5
        beq  x1, x0, skip       # not taken (5 != 0)
        addi x14, x0, 111       # x14 = 111 (executed)
skip:   addi x15, x0, 222       # x15 = 222
        beq  x4, x13, taken     # taken (5 == 5)
        addi x16, x0, 999       # SKIPPED (must stay 0)
taken:  addi x17, x0, 333       # x17 = 333
        jal  x18, func          # x18 = return addr, jump to func
        addi x19, x0, 888       # SKIPPED by jal (must stay 0)
end:    beq  x0, x0, end        # spin forever
func:   addi x20, x0, 444       # x20 = 444
        jalr x0, 0(x18)         # return to instruction after jal (the addi x19)

# jumps.s - JAL/JALR call/return, link-register writes, function chaining
        addi x1, x0, 1
        jal  x5, f1             # x5 = &(next), call f1
        addi x1, x1, 100        # x1 = 101 after return
        jal  x6, f2             # x6 = link, call f2
        addi x1, x1, 1000       # x1 = 1101 after return
        beq  x0, x0, done

f1:     addi x2, x0, 11         # x2 = 11
        jalr x0, 0(x5)          # return

f2:     addi x3, x0, 22         # x3 = 22
        jal  x7, f3             # nested call
        addi x3, x3, 3          # x3 = 25 after f3
        jalr x0, 0(x6)          # return to caller

f3:     addi x4, x0, 33         # x4 = 33
        jalr x0, 0(x7)          # return

done:   beq  x0, x0, done

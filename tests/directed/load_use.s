# load_use.s - load-use interlock (1-cycle stall) + load->store forwarding
        addi x1, x0, 42
        addi x2, x0, 84
        sw   x1, 0(x0)          # mem[0] = 42
        sw   x2, 4(x0)          # mem[1] = 84
        lw   x3, 0(x0)          # x3 = 42
        add  x4, x3, x3         # load-use: consumes x3 immediately -> STALL, 84
        lw   x5, 4(x0)          # x5 = 84
        sub  x6, x5, x3         # load-use on x5 -> STALL, 84-42 = 42
        lw   x7, 0(x0)          # x7 = 42
        sw   x7, 8(x0)          # store the just-loaded value: mem[2] = 42
        lw   x8, 8(x0)          # x8 = 42
        addi x9, x8, 1          # load-use -> STALL, 43
done:   beq  x0, x0, done

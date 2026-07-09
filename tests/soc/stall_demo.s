# stall_demo.s - back-to-back loads/stores to make memory stalls visible
        addi x1, x0, 100
        addi x2, x0, 200
        sw   x1, 0(x0)
        sw   x2, 4(x0)
        lw   x3, 0(x0)
        add  x4, x3, x3        # load-use hazard on top of bus stall
        lw   x5, 4(x0)
        sub  x6, x5, x1
done:   beq  x0, x0, done

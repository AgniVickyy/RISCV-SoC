# branches.s - all six branch types, both taken and not-taken paths.
# Each "taken" path sets a marker register; each fall-through sets another.
        addi x1, x0, 5
        addi x2, x0, 5
        addi x3, x0, -3         # negative
        addi x4, x0, 7

        beq  x1, x2, t_beq      # taken (5==5)
        addi x10, x0, 1         # skipped
t_beq:  addi x11, x0, 1         # marker: beq taken reached

        bne  x1, x2, nt_bne     # not taken (5==5)
        addi x12, x0, 1         # executed (fall-through)
nt_bne: addi x13, x0, 1

        blt  x3, x1, t_blt      # taken (-3 < 5 signed)
        addi x14, x0, 1         # skipped
t_blt:  addi x15, x0, 1

        bge  x1, x3, t_bge      # taken (5 >= -3 signed)
        addi x16, x0, 1         # skipped
t_bge:  addi x17, x0, 1

        bltu x1, x3, t_bltu     # taken (5 < 0xFFFFFFFD unsigned)
        addi x18, x0, 1         # skipped
t_bltu: addi x19, x0, 1

        bgeu x3, x4, t_bgeu     # taken (0xFFFFFFFD >= 7 unsigned)
        addi x20, x0, 1         # skipped
t_bgeu: addi x21, x0, 1

        # a backward-taken branch loop: count down x5 from 3 to 0
        addi x5, x0, 3
        addi x6, x0, 0
loop:   addi x6, x6, 10         # accumulate
        addi x5, x5, -1
        bne  x5, x0, loop       # taken 3x, x6 ends at 30
done:   beq  x0, x0, done

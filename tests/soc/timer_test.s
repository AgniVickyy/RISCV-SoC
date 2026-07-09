# timer_test.s - prescaler/compare/IRQ (base 0x600)
#   regs: 0x00 CTRL(b0 en,b1 irq_en,b2 reload) 0x04 PRESCALE 0x08 COUNT
#         0x0C COMPARE 0x10 STATUS(b0 match, W1C)
# Expect: match flag seen (mem[0]=1) and timer_irq asserted.
        addi x1, x0, 0x600      # TIMER base
        sw   x0, 4(x1)          # PRESCALE = 0 (tick every cycle)
        addi x2, x0, 5
        sw   x2, 12(x1)         # COMPARE = 5
        addi x3, x0, 7          # en | irq_en | reload
        sw   x3, 0(x1)          # CTRL
poll:   lw   x4, 16(x1)         # STATUS
        beq  x4, x0, poll       # wait for match
        sw   x4, 0(x0)          # mem[0] = status (expect 1)
        lw   x5, 8(x1)          # COUNT
        sw   x5, 4(x0)          # mem[1] = count sample
done:   beq  x0, x0, done

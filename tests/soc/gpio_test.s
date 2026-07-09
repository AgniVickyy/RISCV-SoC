# gpio_test.s - drive GPIO outputs, read GPIO inputs (base 0x500)
#   regs: 0x00 DIR, 0x04 OUT, 0x08 IN
# TB drives gpio_in = 0xA5; expects gpio_out = 0x5A, mem[0]=0xA5, mem[1]=0x5A
        addi x1, x0, 0x500      # GPIO base
        addi x2, x0, 0xFF
        sw   x2, 0(x1)          # DIR = 0xFF (all outputs)
        addi x3, x0, 0x5A
        sw   x3, 4(x1)          # OUT = 0x5A
        lw   x4, 8(x1)          # read IN pins
        sw   x4, 0(x0)          # mem[0] = IN  (expect 0xA5)
        lw   x5, 4(x1)          # read OUT register back
        sw   x5, 4(x0)          # mem[1] = OUT (expect 0x5A)
done:   beq  x0, x0, done

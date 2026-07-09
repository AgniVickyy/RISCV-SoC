# spi_test.s - full-duplex byte transfer, MOSI looped back to MISO (base 0x700)
#   regs: 0x00 CTRL(b[7:0] clkdiv)  0x04 STATUS(b0 busy)  0x08 DATA (W:start / R:rx)
# TB loops spi_mosi -> spi_miso. Expect mem[0] = 0xB7 (== transmitted).
        addi x1, x0, 0x700      # SPI base
        addi x2, x0, 2
        sw   x2, 0(x1)          # CTRL: clkdiv = 2
        addi x3, x0, 0xB7       # byte to send
        sw   x3, 8(x1)          # DATA = 0xB7 -> start transfer
poll:   lw   x4, 4(x1)          # STATUS
        andi x5, x4, 1          # busy?
        bne  x5, x0, poll
        lw   x6, 8(x1)          # read received (loopback)
        sw   x6, 0(x0)          # mem[0] = received (expect 0xB7)
done:   beq  x0, x0, done

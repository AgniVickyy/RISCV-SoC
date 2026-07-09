# uart_test.s - transmit a byte, receive it via TB loopback (base 0x400)
#   regs: 0x00 DATA (W:tx / R:rx)  0x04 STATUS(b0 tx_busy,b1 rx_valid)  0x08 BAUD
# TB loops uart_tx -> uart_rx. Expect mem[0] = 0x41 ('A') received.
        addi x1, x0, 0x400      # UART base
        addi x2, x0, 8
        sw   x2, 8(x1)          # BAUD = 8 clks/bit (fast for sim)
        addi x3, x0, 0x41       # 'A'
        sw   x3, 0(x1)          # transmit
poll:   lw   x4, 4(x1)          # STATUS
        andi x5, x4, 2          # rx_valid?
        beq  x5, x0, poll
        lw   x6, 0(x1)          # read received byte
        sw   x6, 0(x0)          # mem[0] = received (expect 0x41)
done:   beq  x0, x0, done

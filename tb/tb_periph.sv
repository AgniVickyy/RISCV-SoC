`timescale 1ns/1ps
//==============================================================================
// tb_periph : self-checking SoC harness for peripheral tests.
//
// Drives GPIO inputs, loops back UART (tx->rx) and SPI (mosi->miso), latches
// any timer IRQ, runs the program, then dumps observable results (RAM words,
// gpio_out pins, irq_seen) for the Python checker to compare against expected.
//   +imem  +cycles  +gpioin=<hex>  +dump=<file>
//==============================================================================
module tb_periph;
    reg  clk = 0, rst = 1;
    integer cycles, i, df;
    reg [1023:0] dumpfile;
    reg [31:0] gpioin;

    wire        uart_tx;
    wire [31:0] gpio_out, gpio_oe;
    wire        timer_irq, spi_sclk, spi_mosi, spi_cs_n;
    reg  [31:0] gpio_in_r;
    reg         irq_seen;

    soc_top dut (
        .clk(clk), .rst(rst),
        .uart_tx(uart_tx), .uart_rx(uart_tx),          // UART loopback
        .gpio_out(gpio_out), .gpio_oe(gpio_oe), .gpio_in(gpio_in_r),
        .timer_irq(timer_irq),
        .spi_sclk(spi_sclk), .spi_mosi(spi_mosi), .spi_cs_n(spi_cs_n),
        .spi_miso(spi_mosi)                            // SPI loopback
    );

    always #5 clk = ~clk;

    always @(posedge clk) if (timer_irq) irq_seen <= 1'b1;

    initial begin
        if (!$value$plusargs("cycles=%d", cycles)) cycles = 2000;
        gpioin = 32'h000000A5;
        void'($value$plusargs("gpioin=%h", gpioin));
        gpio_in_r = gpioin;
        irq_seen  = 1'b0;

        rst = 1; repeat (2) @(posedge clk); #1 rst = 0;
        repeat (cycles) @(posedge clk);

        if ($value$plusargs("dump=%s", dumpfile)) df = $fopen(dumpfile, "w");
        else df = 32'h8000_0001;
        for (i = 0; i < 8; i = i + 1)
            $fdisplay(df, "m%0d %08x", i, dut.u_ram.mem[i]);
        $fdisplay(df, "gpio_out %08x", gpio_out);
        $fdisplay(df, "gpio_oe %08x", gpio_oe);
        $fdisplay(df, "irq_seen %0d", irq_seen);
        if (df != 32'h8000_0001) $fclose(df);
        $finish;
    end
endmodule

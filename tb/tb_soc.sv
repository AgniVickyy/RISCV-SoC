`timescale 1ns/1ps
//==============================================================================
// tb_soc : SoC-level harness for co-simulation against the ISS.
//
// Runs a program on soc_top (core + AXI-Lite bus + RAM + peripherals), logs the
// write-back commit stream, and dumps final regfile + RAM. RAM-only programs
// are compared to the ISS by the Python scoreboard (proves core+bus+stall).
//
// Peripheral pins are looped back (uart tx->rx, spi mosi->miso) so peripheral
// tests can self-check. Build with -DRAM_WAIT=<n> to add memory wait states.
//   +imem  +cycles  +trace  +dump
//==============================================================================
`ifndef RAM_WAIT
 `define RAM_WAIT 0
`endif
module tb_soc;
    reg clk = 0, rst = 1;
    integer cycles, i, tf, df;
    reg [1023:0] tracefile, dumpfile;

    wire        uart_tx;
    wire [31:0] gpio_out, gpio_oe;
    wire        timer_irq, spi_sclk, spi_mosi, spi_cs_n;
    reg  [31:0] gpio_in = 32'h0;

    soc_top #(.RAM_WAIT(`RAM_WAIT)) dut (
        .clk(clk), .rst(rst),
        .uart_tx(uart_tx), .uart_rx(uart_tx),          // UART loopback
        .gpio_out(gpio_out), .gpio_oe(gpio_oe), .gpio_in(gpio_in),
        .timer_irq(timer_irq),
        .spi_sclk(spi_sclk), .spi_mosi(spi_mosi), .spi_cs_n(spi_cs_n),
        .spi_miso(spi_mosi)                            // SPI loopback
    );

    always #5 clk = ~clk;

    reg [1023:0] vcdfile;
    initial begin
        if (!$value$plusargs("cycles=%d", cycles)) cycles = 800;
        if ($value$plusargs("vcd=%s", vcdfile)) begin
            $dumpfile("soc.vcd");
            $dumpvars(0, tb_soc);
        end
        tf = 0;
        if ($value$plusargs("trace=%s", tracefile)) tf = $fopen(tracefile, "w");

        rst = 1; repeat (2) @(posedge clk); #1 rst = 0;

        for (i = 0; i < cycles; i = i + 1) begin
            @(posedge clk);
            // Gate on ~mem_stall so a frozen WB instruction (which idempotently
            // re-commits while MEM is stalled) is logged as a single retirement.
            if (tf && dut.core.memwb_reg_write && (dut.core.memwb_rd != 5'd0)
                   && !dut.core.mem_stall)
                $fdisplay(tf, "COMMIT %0d %08x", dut.core.memwb_rd, dut.core.wb_data);
        end
        if (tf) $fclose(tf);

        if ($value$plusargs("dump=%s", dumpfile)) begin
            df = $fopen(dumpfile, "w");
            for (i = 0; i < 32; i = i + 1)
                $fdisplay(df, "x%0d %08x", i, dut.core.regfile_u.regs[i]);
            for (i = 0; i < 256; i = i + 1)
                if (dut.u_ram.mem[i] !== 32'b0)
                    $fdisplay(df, "m%0d %08x", i, dut.u_ram.mem[i]);
            $fclose(df);
        end
        $finish;
    end
endmodule

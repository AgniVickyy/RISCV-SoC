`timescale 1ns/1ps
//==============================================================================
// soc_top : RV32I core + AXI-Lite interconnect + RAM + UART/GPIO/Timer/SPI.
//
//   full_pipeline#(EXT_DMEM=1)  --dmem req-->  axil_master  --AXI-Lite-->
//   axil_interconnect  -->  { RAM, UART, GPIO, TIMER, SPI }
//
// Instruction memory stays internal to the core (Harvard), loaded via +imem.
// RAM_WAIT injects extra memory wait states to demonstrate the core stall.
//==============================================================================
module soc_top #(
    parameter RAM_WAIT = 0
)(
    input  wire        clk,
    input  wire        rst,
    // UART
    output wire        uart_tx,
    input  wire        uart_rx,
    // GPIO
    output wire [31:0] gpio_out,
    output wire [31:0] gpio_oe,
    input  wire [31:0] gpio_in,
    // Timer
    output wire        timer_irq,
    // SPI
    output wire        spi_sclk,
    output wire        spi_mosi,
    output wire        spi_cs_n,
    input  wire        spi_miso
);
    // ---- core <-> master --------------------------------------------------
    wire [31:0] core_addr, core_wdata, core_rdata;
    wire        core_read, core_write, core_stall;

    full_pipeline #(.EXT_DMEM(1)) core (
        .clk(clk), .rst(rst),
        .dmem_addr(core_addr), .dmem_wdata(core_wdata),
        .dmem_read(core_read), .dmem_write(core_write),
        .dmem_rdata_i(core_rdata), .dmem_stall_i(core_stall)
    );

    // ---- master AXI-Lite bus ---------------------------------------------
    wire [31:0] awaddr, wdata, araddr, rdata;  wire [3:0] wstrb;
    wire        awvalid, awready, wvalid, wready, bvalid, bready;
    wire        arvalid, arready, rvalid, rready;  wire [1:0] bresp, rresp;

    axil_master u_master (
        .clk(clk), .rst(rst),
        .req_addr(core_addr), .req_wdata(core_wdata),
        .req_read(core_read), .req_write(core_write),
        .req_rdata(core_rdata), .req_stall(core_stall),
        .m_awaddr(awaddr), .m_awvalid(awvalid), .m_awready(awready),
        .m_wdata(wdata), .m_wstrb(wstrb), .m_wvalid(wvalid), .m_wready(wready),
        .m_bresp(bresp), .m_bvalid(bvalid), .m_bready(bready),
        .m_araddr(araddr), .m_arvalid(arvalid), .m_arready(arready),
        .m_rdata(rdata), .m_rresp(rresp), .m_rvalid(rvalid), .m_rready(rready)
    );

    // ---- interconnect (flattened 5-slave buses) --------------------------
    wire [31:0] xa_awaddr, xa_wdata, xa_araddr;  wire [3:0] xa_wstrb;
    wire [4:0]  xa_awvalid, xa_awready, xa_wvalid, xa_wready;
    wire [4:0]  xa_bvalid, xa_bready, xa_arvalid, xa_arready, xa_rvalid, xa_rready;
    wire [9:0]  xa_bresp, xa_rresp;  wire [159:0] xa_rdata;

    axil_interconnect u_xbar (
        .s_awaddr(awaddr), .s_awvalid(awvalid), .s_awready(awready),
        .s_wdata(wdata), .s_wstrb(wstrb), .s_wvalid(wvalid), .s_wready(wready),
        .s_bresp(bresp), .s_bvalid(bvalid), .s_bready(bready),
        .s_araddr(araddr), .s_arvalid(arvalid), .s_arready(arready),
        .s_rdata(rdata), .s_rresp(rresp), .s_rvalid(rvalid), .s_rready(rready),
        .m_awaddr(xa_awaddr), .m_awvalid(xa_awvalid), .m_awready(xa_awready),
        .m_wdata(xa_wdata), .m_wstrb(xa_wstrb), .m_wvalid(xa_wvalid), .m_wready(xa_wready),
        .m_bresp(xa_bresp), .m_bvalid(xa_bvalid), .m_bready(xa_bready),
        .m_araddr(xa_araddr), .m_arvalid(xa_arvalid), .m_arready(xa_arready),
        .m_rdata(xa_rdata), .m_rresp(xa_rresp), .m_rvalid(xa_rvalid), .m_rready(xa_rready)
    );

    // ---- S0: RAM (0x000-0x3FF) -------------------------------------------
    axil_ram #(.AW(10), .WAIT(RAM_WAIT)) u_ram (
        .clk(clk), .rst(rst),
        .awaddr(xa_awaddr), .awvalid(xa_awvalid[0]), .awready(xa_awready[0]),
        .wdata(xa_wdata), .wstrb(xa_wstrb), .wvalid(xa_wvalid[0]), .wready(xa_wready[0]),
        .bresp(xa_bresp[1:0]), .bvalid(xa_bvalid[0]), .bready(xa_bready[0]),
        .araddr(xa_araddr), .arvalid(xa_arvalid[0]), .arready(xa_arready[0]),
        .rdata(xa_rdata[31:0]), .rresp(xa_rresp[1:0]), .rvalid(xa_rvalid[0]), .rready(xa_rready[0])
    );

    // ---- S1: UART (0x400) -------------------------------------------------
    axil_uart u_uart (
        .clk(clk), .rst(rst),
        .awaddr(xa_awaddr), .awvalid(xa_awvalid[1]), .awready(xa_awready[1]),
        .wdata(xa_wdata), .wstrb(xa_wstrb), .wvalid(xa_wvalid[1]), .wready(xa_wready[1]),
        .bresp(xa_bresp[3:2]), .bvalid(xa_bvalid[1]), .bready(xa_bready[1]),
        .araddr(xa_araddr), .arvalid(xa_arvalid[1]), .arready(xa_arready[1]),
        .rdata(xa_rdata[63:32]), .rresp(xa_rresp[3:2]), .rvalid(xa_rvalid[1]), .rready(xa_rready[1]),
        .tx(uart_tx), .rx(uart_rx)
    );

    // ---- S2: GPIO (0x500) -------------------------------------------------
    axil_gpio u_gpio (
        .clk(clk), .rst(rst),
        .awaddr(xa_awaddr), .awvalid(xa_awvalid[2]), .awready(xa_awready[2]),
        .wdata(xa_wdata), .wstrb(xa_wstrb), .wvalid(xa_wvalid[2]), .wready(xa_wready[2]),
        .bresp(xa_bresp[5:4]), .bvalid(xa_bvalid[2]), .bready(xa_bready[2]),
        .araddr(xa_araddr), .arvalid(xa_arvalid[2]), .arready(xa_arready[2]),
        .rdata(xa_rdata[95:64]), .rresp(xa_rresp[5:4]), .rvalid(xa_rvalid[2]), .rready(xa_rready[2]),
        .gpio_out(gpio_out), .gpio_oe(gpio_oe), .gpio_in(gpio_in)
    );

    // ---- S3: TIMER (0x600) ------------------------------------------------
    axil_timer u_timer (
        .clk(clk), .rst(rst),
        .awaddr(xa_awaddr), .awvalid(xa_awvalid[3]), .awready(xa_awready[3]),
        .wdata(xa_wdata), .wstrb(xa_wstrb), .wvalid(xa_wvalid[3]), .wready(xa_wready[3]),
        .bresp(xa_bresp[7:6]), .bvalid(xa_bvalid[3]), .bready(xa_bready[3]),
        .araddr(xa_araddr), .arvalid(xa_arvalid[3]), .arready(xa_arready[3]),
        .rdata(xa_rdata[127:96]), .rresp(xa_rresp[7:6]), .rvalid(xa_rvalid[3]), .rready(xa_rready[3]),
        .irq(timer_irq)
    );

    // ---- S4: SPI (0x700) --------------------------------------------------
    axil_spi u_spi (
        .clk(clk), .rst(rst),
        .awaddr(xa_awaddr), .awvalid(xa_awvalid[4]), .awready(xa_awready[4]),
        .wdata(xa_wdata), .wstrb(xa_wstrb), .wvalid(xa_wvalid[4]), .wready(xa_wready[4]),
        .bresp(xa_bresp[9:8]), .bvalid(xa_bvalid[4]), .bready(xa_bready[4]),
        .araddr(xa_araddr), .arvalid(xa_arvalid[4]), .arready(xa_arready[4]),
        .rdata(xa_rdata[159:128]), .rresp(xa_rresp[9:8]), .rvalid(xa_rvalid[4]), .rready(xa_rready[4]),
        .sclk(spi_sclk), .mosi(spi_mosi), .cs_n(spi_cs_n), .miso(spi_miso)
    );
endmodule

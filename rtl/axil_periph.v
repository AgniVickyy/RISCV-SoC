`timescale 1ns/1ps
//==============================================================================
// Functional AXI-Lite peripherals for the RV32I SoC.
//   axil_gpio  (0x500) : direction / output / input
//   axil_timer (0x600) : prescaler + up-counter + compare + IRQ
//   axil_uart  (0x400) : baud-rate 8N1 TX + RX (loopback-testable)
//   axil_spi   (0x700) : 8-bit MSB-first SPI master (mode 0), clock divider
//
// All slaves share a simple single-outstanding AXI-Lite handshake: accept a
// read/write in one cycle, present the response the next (a 2-cycle access
// from the CPU's point of view -> exercises the core's memory stall).
//==============================================================================

////////////////////////////////////////////////////////////////////////////////
// GPIO :  0x00 DIR (RW,1=out)  0x04 OUT (RW)  0x08 IN (R)
////////////////////////////////////////////////////////////////////////////////
module axil_gpio (
    input  wire        clk, rst,
    input  wire [31:0] awaddr, input wire awvalid, output wire awready,
    input  wire [31:0] wdata,  input wire [3:0] wstrb, input wire wvalid, output wire wready,
    output wire [1:0]  bresp,  output reg bvalid, input wire bready,
    input  wire [31:0] araddr, input wire arvalid, output wire arready,
    output reg  [31:0] rdata,  output wire [1:0] rresp, output reg rvalid, input wire rready,
    // pins
    output wire [31:0] gpio_out,
    output wire [31:0] gpio_oe,
    input  wire [31:0] gpio_in
);
    reg [31:0] dir, out;
    wire wr_hs = awvalid & wvalid & ~bvalid;
    wire rd_hs = arvalid & ~rvalid;
    assign awready = wr_hs; assign wready = wr_hs; assign arready = rd_hs;
    assign bresp = 2'b0; assign rresp = 2'b0;
    assign gpio_out = out; assign gpio_oe = dir;

    always @(posedge clk or posedge rst) begin
        if (rst) begin
            dir <= 0; out <= 0; bvalid <= 0; rvalid <= 0; rdata <= 0;
        end else begin
            if (wr_hs) begin
                case (awaddr[3:2])
                    2'd0: dir <= wdata;
                    2'd1: out <= wdata;
                    default: ;
                endcase
                bvalid <= 1'b1;
            end else if (bvalid & bready) bvalid <= 1'b0;

            if (rd_hs) begin
                case (araddr[3:2])
                    2'd0: rdata <= dir;
                    2'd1: rdata <= out;
                    2'd2: rdata <= gpio_in;
                    default: rdata <= 32'b0;
                endcase
                rvalid <= 1'b1;
            end else if (rvalid & rready) rvalid <= 1'b0;
        end
    end
endmodule

////////////////////////////////////////////////////////////////////////////////
// TIMER : 0x00 CTRL (RW: b0 en, b1 irq_en, b2 auto-reload)
//         0x04 PRESCALE (RW)  0x08 COUNT (R)  0x0C COMPARE (RW)
//         0x10 STATUS (R, W1C on b0 match)
////////////////////////////////////////////////////////////////////////////////
module axil_timer (
    input  wire        clk, rst,
    input  wire [31:0] awaddr, input wire awvalid, output wire awready,
    input  wire [31:0] wdata,  input wire [3:0] wstrb, input wire wvalid, output wire wready,
    output wire [1:0]  bresp,  output reg bvalid, input wire bready,
    input  wire [31:0] araddr, input wire arvalid, output wire arready,
    output reg  [31:0] rdata,  output wire [1:0] rresp, output reg rvalid, input wire rready,
    output reg         irq
);
    reg [31:0] ctrl, prescale, count, compare;
    reg [31:0] psc;                     // prescaler counter
    reg        match;                   // status flag
    wire en      = ctrl[0];
    wire irq_en  = ctrl[1];
    wire reload  = ctrl[2];

    wire wr_hs = awvalid & wvalid & ~bvalid;
    wire rd_hs = arvalid & ~rvalid;
    assign awready = wr_hs; assign wready = wr_hs; assign arready = rd_hs;
    assign bresp = 2'b0; assign rresp = 2'b0;

    wire tick = en & (psc == prescale);

    always @(posedge clk or posedge rst) begin
        if (rst) begin
            ctrl<=0; prescale<=0; count<=0; compare<=0; psc<=0; match<=0;
            irq<=0; bvalid<=0; rvalid<=0; rdata<=0;
        end else begin
            // ---- timer datapath ----
            if (!en) begin
                psc <= 0;
            end else begin
                psc <= tick ? 32'b0 : psc + 1'b1;
                if (tick) begin
                    if (count == compare) begin
                        match <= 1'b1;
                        if (irq_en) irq <= 1'b1;
                        count <= reload ? 32'b0 : count + 1'b1;
                    end else begin
                        count <= count + 1'b1;
                    end
                end
            end

            // ---- AXI write ----
            if (wr_hs) begin
                case (awaddr[4:2])
                    3'd0: ctrl     <= wdata;
                    3'd1: prescale <= wdata;
                    3'd2: count    <= wdata;
                    3'd3: compare  <= wdata;
                    3'd4: if (wdata[0]) begin match <= 1'b0; irq <= 1'b0; end // W1C
                    default: ;
                endcase
                bvalid <= 1'b1;
            end else if (bvalid & bready) bvalid <= 1'b0;

            // ---- AXI read ----
            if (rd_hs) begin
                case (araddr[4:2])
                    3'd0: rdata <= ctrl;
                    3'd1: rdata <= prescale;
                    3'd2: rdata <= count;
                    3'd3: rdata <= compare;
                    3'd4: rdata <= {31'b0, match};
                    default: rdata <= 32'b0;
                endcase
                rvalid <= 1'b1;
            end else if (rvalid & rready) rvalid <= 1'b0;
        end
    end
endmodule

////////////////////////////////////////////////////////////////////////////////
// UART (8N1) : 0x00 DATA (W: start TX / R: RX byte, clears rx_valid)
//              0x04 STATUS (R: b0 tx_busy, b1 rx_valid)
//              0x08 BAUD  (RW: clk cycles per bit)
////////////////////////////////////////////////////////////////////////////////
module axil_uart (
    input  wire        clk, rst,
    input  wire [31:0] awaddr, input wire awvalid, output wire awready,
    input  wire [31:0] wdata,  input wire [3:0] wstrb, input wire wvalid, output wire wready,
    output wire [1:0]  bresp,  output reg bvalid, input wire bready,
    input  wire [31:0] araddr, input wire arvalid, output wire arready,
    output reg  [31:0] rdata,  output wire [1:0] rresp, output reg rvalid, input wire rready,
    output reg         tx,
    input  wire        rx
);
    reg [15:0] baud;
    // ---- transmitter ----
    reg [9:0]  tx_sh;      // {stop, data[7:0], start}
    reg [3:0]  tx_cnt;
    reg [15:0] tx_bd;
    reg        tx_busy;
    // ---- receiver ----
    reg [7:0]  rx_data;
    reg [7:0]  rx_sh;
    reg [3:0]  rx_cnt;
    reg [15:0] rx_bd;
    reg        rx_busy, rx_valid;
    reg        rx_d1;

    wire wr_hs = awvalid & wvalid & ~bvalid;
    wire rd_hs = arvalid & ~rvalid;
    assign awready = wr_hs; assign wready = wr_hs; assign arready = rd_hs;
    assign bresp = 2'b0; assign rresp = 2'b0;

    always @(posedge clk or posedge rst) begin
        if (rst) begin
            baud <= 16'd16; tx <= 1'b1; tx_busy <= 0; tx_cnt <= 0; tx_bd <= 0; tx_sh <= 10'h3FF;
            rx_busy <= 0; rx_valid <= 0; rx_cnt <= 0; rx_bd <= 0; rx_sh <= 0; rx_data <= 0; rx_d1 <= 1;
            bvalid <= 0; rvalid <= 0; rdata <= 0;
        end else begin
            rx_d1 <= rx;
            // ---- TX engine ----
            if (tx_busy) begin
                if (tx_bd == 0) begin
                    tx     <= tx_sh[0];
                    tx_sh  <= {1'b1, tx_sh[9:1]};
                    tx_bd  <= baud - 1'b1;
                    if (tx_cnt == 0) tx_busy <= 1'b0;
                    else             tx_cnt  <= tx_cnt - 1'b1;
                end else tx_bd <= tx_bd - 1'b1;
            end else tx <= 1'b1;

            // ---- RX engine ----
            if (!rx_busy) begin
                if (rx_d1 & ~rx) begin          // start-bit falling edge
                    rx_busy <= 1'b1;
                    rx_bd   <= baud + (baud >> 1) - 1'b1;  // 1.5 bit -> mid of bit0
                    rx_cnt  <= 4'd8;
                end
            end else begin
                if (rx_bd == 0) begin
                    if (rx_cnt == 0) begin       // stop bit -> done
                        rx_busy  <= 1'b0;
                        rx_data  <= rx_sh;
                        rx_valid <= 1'b1;
                    end else begin
                        rx_sh  <= {rx, rx_sh[7:1]};   // LSB first
                        rx_cnt <= rx_cnt - 1'b1;
                        rx_bd  <= baud - 1'b1;
                    end
                end else rx_bd <= rx_bd - 1'b1;
            end

            // ---- AXI write ----
            if (wr_hs) begin
                case (awaddr[3:2])
                    2'd0: if (!tx_busy) begin           // DATA -> start TX
                              tx_sh   <= {1'b1, wdata[7:0], 1'b0};
                              tx_cnt  <= 4'd9;           // start+8+stop shifted out
                              tx_bd   <= 16'd0;
                              tx_busy <= 1'b1;
                          end
                    2'd2: baud <= wdata[15:0];
                    default: ;
                endcase
                bvalid <= 1'b1;
            end else if (bvalid & bready) bvalid <= 1'b0;

            // ---- AXI read ----
            if (rd_hs) begin
                case (araddr[3:2])
                    2'd0: begin rdata <= {24'b0, rx_data}; rx_valid <= 1'b0; end
                    2'd1: rdata <= {30'b0, rx_valid, tx_busy};
                    2'd2: rdata <= {16'b0, baud};
                    default: rdata <= 32'b0;
                endcase
                rvalid <= 1'b1;
            end else if (rvalid & rready) rvalid <= 1'b0;
        end
    end
endmodule

////////////////////////////////////////////////////////////////////////////////
// SPI master (mode 0, MSB first) :
//   0x00 CTRL (RW: b[7:0] clkdiv = sclk half-period in clk cycles)
//   0x04 STATUS (R: b0 busy)
//   0x08 DATA (W: load byte + start; R: last received byte)
////////////////////////////////////////////////////////////////////////////////
module axil_spi (
    input  wire        clk, rst,
    input  wire [31:0] awaddr, input wire awvalid, output wire awready,
    input  wire [31:0] wdata,  input wire [3:0] wstrb, input wire wvalid, output wire wready,
    output wire [1:0]  bresp,  output reg bvalid, input wire bready,
    input  wire [31:0] araddr, input wire arvalid, output wire arready,
    output reg  [31:0] rdata,  output wire [1:0] rresp, output reg rvalid, input wire rready,
    output reg         sclk,
    output reg         mosi,
    output reg         cs_n,
    input  wire        miso
);
    reg [7:0]  clkdiv;
    reg [7:0]  tx_sh, rx_sh;
    reg [3:0]  bitcnt;
    reg [7:0]  half;
    reg        busy, phase;             // phase: 0=about to sample, 1=about to shift

    wire wr_hs = awvalid & wvalid & ~bvalid;
    wire rd_hs = arvalid & ~rvalid;
    assign awready = wr_hs; assign wready = wr_hs; assign arready = rd_hs;
    assign bresp = 2'b0; assign rresp = 2'b0;

    always @(posedge clk or posedge rst) begin
        if (rst) begin
            clkdiv<=8'd4; sclk<=0; mosi<=0; cs_n<=1; busy<=0; phase<=0;
            tx_sh<=0; rx_sh<=0; bitcnt<=0; half<=0; bvalid<=0; rvalid<=0; rdata<=0;
        end else begin
            // ---- SPI mode-0 shift engine ----
            if (busy) begin
                if (half == 0) begin
                    half <= clkdiv - 1'b1;
                    if (!phase) begin           // rising edge: sample MISO
                        sclk  <= 1'b1;
                        rx_sh <= {rx_sh[6:0], miso};
                        phase <= 1'b1;
                    end else begin              // falling edge: shift MOSI
                        sclk <= 1'b0;
                        phase <= 1'b0;
                        if (bitcnt == 0) begin
                            busy <= 1'b0; cs_n <= 1'b1;
                        end else begin
                            bitcnt <= bitcnt - 1'b1;
                            tx_sh  <= {tx_sh[6:0], 1'b0};
                            mosi   <= tx_sh[6];
                        end
                    end
                end else half <= half - 1'b1;
            end

            // ---- AXI write ----
            if (wr_hs) begin
                case (awaddr[3:2])
                    2'd0: clkdiv <= wdata[7:0];
                    2'd2: if (!busy) begin       // DATA -> start transfer
                              tx_sh  <= wdata[7:0];
                              mosi   <= wdata[7];
                              bitcnt <= 4'd7;
                              half   <= clkdiv - 1'b1;
                              phase  <= 1'b0;
                              sclk   <= 1'b0;
                              cs_n   <= 1'b0;
                              busy   <= 1'b1;
                          end
                    default: ;
                endcase
                bvalid <= 1'b1;
            end else if (bvalid & bready) bvalid <= 1'b0;

            // ---- AXI read ----
            if (rd_hs) begin
                case (araddr[3:2])
                    2'd0: rdata <= {24'b0, clkdiv};
                    2'd1: rdata <= {31'b0, busy};
                    2'd2: rdata <= {24'b0, rx_sh};
                    default: rdata <= 32'b0;
                endcase
                rvalid <= 1'b1;
            end else if (rvalid & rready) rvalid <= 1'b0;
        end
    end
endmodule

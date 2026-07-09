`timescale 1ns/1ps
//==============================================================================
// AXI-Lite bus fabric for the RV32I SoC.
//
//   axil_master       : converts the core's single-port data request
//                       (addr/wdata/read/write + stall/rdata) into full
//                       5-channel AXI-Lite (AW/W/B/AR/R) transactions.
//   axil_interconnect : 1 master -> 5 slaves, combinational address decode,
//                       per-channel routing + response mux (single outstanding).
//   axil_ram          : AXI-Lite block-RAM slave with parametrizable wait
//                       states (WAIT) to exercise the core's memory stall.
//
// Data width 32, full-word accesses (wstrb = 4'hF); this DUT issues only lw/sw.
//==============================================================================

////////////////////////////////////////////////////////////////////////////////
module axil_master (
    input  wire        clk,
    input  wire        rst,
    // ---- core (CPU) side --------------------------------------------------
    input  wire [31:0] req_addr,
    input  wire [31:0] req_wdata,
    input  wire        req_read,
    input  wire        req_write,
    output wire [31:0] req_rdata,
    output wire        req_stall,
    // ---- AXI-Lite master port --------------------------------------------
    output reg  [31:0] m_awaddr,  output reg  m_awvalid, input wire m_awready,
    output reg  [31:0] m_wdata,   output reg  [3:0] m_wstrb,
    output reg         m_wvalid,  input  wire m_wready,
    input  wire [1:0]  m_bresp,   input  wire m_bvalid, output reg m_bready,
    output reg  [31:0] m_araddr,  output reg  m_arvalid, input wire m_arready,
    input  wire [31:0] m_rdata,   input  wire [1:0] m_rresp,
    input  wire        m_rvalid,  output reg  m_rready
);
    localparam S_IDLE = 3'd0, S_W = 3'd1, S_B = 3'd2, S_AR = 3'd3, S_R = 3'd4;
    reg [2:0]  st;
    reg        aw_done, w_done;
    reg [31:0] rdata_r;

    always @(posedge clk or posedge rst) begin
        if (rst) begin
            st <= S_IDLE; aw_done <= 1'b0; w_done <= 1'b0; rdata_r <= 32'b0;
            m_awaddr <= 0; m_wdata <= 0; m_wstrb <= 0; m_araddr <= 0;
        end else begin
            case (st)
                S_IDLE: begin
                    aw_done <= 1'b0; w_done <= 1'b0;
                    if (req_write) begin
                        m_awaddr <= req_addr; m_wdata <= req_wdata;
                        m_wstrb  <= 4'hF;     st     <= S_W;
                    end else if (req_read) begin
                        m_araddr <= req_addr; st     <= S_AR;
                    end
                end
                S_W: begin
                    if (m_awready) aw_done <= 1'b1;
                    if (m_wready)  w_done  <= 1'b1;
                    if ((m_awready | aw_done) && (m_wready | w_done)) st <= S_B;
                end
                S_B:  if (m_bvalid) st <= S_IDLE;
                S_AR: if (m_arready) st <= S_R;
                S_R:  if (m_rvalid) begin rdata_r <= m_rdata; st <= S_IDLE; end
                default: st <= S_IDLE;
            endcase
        end
    end

    // combinational channel qualifiers
    always @(*) begin
        m_awvalid = (st == S_W) & ~aw_done;
        m_wvalid  = (st == S_W) & ~w_done;
        m_bready  = (st == S_B);
        m_arvalid = (st == S_AR);
        m_rready  = (st == S_R);
    end

    wire completing = ((st == S_B) & m_bvalid) | ((st == S_R) & m_rvalid);
    assign req_stall = (req_read | req_write) & ~completing;
    // Present live read data on the completing cycle (core latches it then).
    assign req_rdata = m_rvalid ? m_rdata : rdata_r;
endmodule

////////////////////////////////////////////////////////////////////////////////
// 1-master, 5-slave AXI-Lite interconnect with combinational address decode.
// Slave map (compact, reachable from a 12-bit immediate + x0):
//   S0 RAM   0x000-0x3FF   (addr[10]==0)
//   S1 UART  0x400-0x4FF   (addr[10]==1, addr[9:8]==00)
//   S2 GPIO  0x500-0x5FF   (addr[10]==1, addr[9:8]==01)
//   S3 TIMER 0x600-0x6FF   (addr[10]==1, addr[9:8]==10)
//   S4 SPI   0x700-0x7FF   (addr[10]==1, addr[9:8]==11)
////////////////////////////////////////////////////////////////////////////////
module axil_interconnect (
    // ---- upstream: from master -------------------------------------------
    input  wire [31:0] s_awaddr,  input wire s_awvalid, output wire s_awready,
    input  wire [31:0] s_wdata,   input wire [3:0] s_wstrb,
    input  wire        s_wvalid,  output wire s_wready,
    output wire [1:0]  s_bresp,   output wire s_bvalid, input wire s_bready,
    input  wire [31:0] s_araddr,  input wire s_arvalid, output wire s_arready,
    output wire [31:0] s_rdata,   output wire [1:0] s_rresp,
    output wire        s_rvalid,  input wire s_rready,
    // ---- downstream: to 5 slaves (flattened) -----------------------------
    output wire [31:0] m_awaddr,  output wire [4:0] m_awvalid, input wire [4:0] m_awready,
    output wire [31:0] m_wdata,   output wire [3:0] m_wstrb,
    output wire [4:0]  m_wvalid,  input  wire [4:0] m_wready,
    input  wire [9:0]  m_bresp,   input  wire [4:0] m_bvalid, output wire [4:0] m_bready,
    output wire [31:0] m_araddr,  output wire [4:0] m_arvalid, input wire [4:0] m_arready,
    input  wire [159:0] m_rdata,  input wire [9:0] m_rresp,
    input  wire [4:0]  m_rvalid,  output wire [4:0] m_rready
);
    function [2:0] decode(input [31:0] a);
        if (a[10] == 1'b0) decode = 3'd0;               // RAM
        else case (a[9:8])
            2'b00: decode = 3'd1;                        // UART
            2'b01: decode = 3'd2;                        // GPIO
            2'b10: decode = 3'd3;                        // TIMER
            default: decode = 3'd4;                       // SPI
        endcase
    endfunction

    wire [2:0] sel_w = decode(s_awaddr);
    wire [2:0] sel_r = decode(s_araddr);

    // broadcast address/data buses
    assign m_awaddr = s_awaddr;
    assign m_wdata  = s_wdata;
    assign m_wstrb  = s_wstrb;
    assign m_araddr = s_araddr;

    genvar i;
    generate
        for (i = 0; i < 5; i = i + 1) begin : g_route
            assign m_awvalid[i] = s_awvalid & (sel_w == i);
            assign m_wvalid[i]  = s_wvalid  & (sel_w == i);
            assign m_bready[i]  = s_bready  & (sel_w == i);
            assign m_arvalid[i] = s_arvalid & (sel_r == i);
            assign m_rready[i]  = s_rready  & (sel_r == i);
        end
    endgenerate

    // response mux back to master
    assign s_awready = m_awready[sel_w];
    assign s_wready  = m_wready[sel_w];
    assign s_bvalid  = m_bvalid[sel_w];
    assign s_bresp   = m_bresp[sel_w*2 +: 2];
    assign s_arready = m_arready[sel_r];
    assign s_rvalid  = m_rvalid[sel_r];
    assign s_rdata   = m_rdata[sel_r*32 +: 32];
    assign s_rresp   = m_rresp[sel_r*2 +: 2];
endmodule

////////////////////////////////////////////////////////////////////////////////
// AXI-Lite block-RAM slave. WAIT inserts extra stall cycles before accepting a
// request (models a slow memory / demonstrates the core's memory stall).
////////////////////////////////////////////////////////////////////////////////
module axil_ram #(
    parameter AW = 10,                 // byte-address width (1 KB)
    parameter WAIT = 0
)(
    input  wire        clk,
    input  wire        rst,
    input  wire [31:0] awaddr, input wire awvalid, output wire awready,
    input  wire [31:0] wdata,  input wire [3:0] wstrb,
    input  wire        wvalid, output wire wready,
    output wire [1:0]  bresp,  output reg  bvalid, input wire bready,
    input  wire [31:0] araddr, input wire arvalid, output wire arready,
    output reg  [31:0] rdata,  output wire [1:0] rresp,
    output reg         rvalid, input wire rready
);
    localparam WORDS = (1 << AW) >> 2;
    reg [31:0] mem [0:WORDS-1];
    integer k;
    initial for (k = 0; k < WORDS; k = k + 1) mem[k] = 32'b0;

    // wait-state counter shared by read/write (single outstanding)
    reg [7:0] wcnt;
    wire req = (arvalid & ~rvalid) | (awvalid & wvalid & ~bvalid);
    wire go  = (WAIT == 0) ? 1'b1 : (wcnt >= WAIT[7:0]);
    always @(posedge clk or posedge rst) begin
        if (rst) wcnt <= 0;
        else if (req & ~go) wcnt <= wcnt + 1'b1;
        else if (go)        wcnt <= 0;
    end

    wire rd_hs = arvalid & ~rvalid & go;
    wire wr_hs = awvalid & wvalid & ~bvalid & go;
    assign arready = rd_hs;
    assign awready = wr_hs;
    assign wready  = wr_hs;
    assign bresp = 2'b00;
    assign rresp = 2'b00;

    wire [AW-3:0] widx = araddr[AW-1:2];
    wire [AW-3:0] wadr = awaddr[AW-1:2];

    always @(posedge clk or posedge rst) begin
        if (rst) begin
            rvalid <= 1'b0; bvalid <= 1'b0; rdata <= 32'b0;
        end else begin
            // read
            if (rd_hs) begin rdata <= mem[widx]; rvalid <= 1'b1; end
            else if (rvalid & rready) rvalid <= 1'b0;
            // write
            if (wr_hs) begin mem[wadr] <= wdata; bvalid <= 1'b1; end
            else if (bvalid & bready) bvalid <= 1'b0;
        end
    end
endmodule

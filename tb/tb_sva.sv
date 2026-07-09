`timescale 1ns/1ps
//==============================================================================
// tb_sva : minimal Verilator harness whose only job is to drive the DUT so the
// bound SVA checker (rv32i_sva) and its cover properties get exercised.
// No hierarchical state dumping here (that lives in tb_dump for iverilog).
//   +imem=<file>   program to load
//   +cycles=<n>    cycles to run (default 500)
//==============================================================================
module tb_sva;
    reg clk = 0;
    reg rst = 1;
    integer cycles;

    full_pipeline dut (.clk(clk), .rst(rst));

    always #5 clk = ~clk;

    initial begin
        if (!$value$plusargs("cycles=%d", cycles)) cycles = 500;
        rst = 1;
        repeat (2) @(posedge clk);
        #1 rst = 0;
        repeat (cycles) @(posedge clk);
        $display("[tb_sva] finished %0d cycles with no assertion failures", cycles);
        $finish;
    end
endmodule

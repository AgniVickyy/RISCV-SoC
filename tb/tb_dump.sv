`timescale 1ns/1ps
//==============================================================================
// tb_dump : generic state-dump harness for the RV32I pipeline.
//   +imem=<file>     hex program to load into instruction memory
//   +cycles=<n>      number of clock cycles to run (default 500)
//   +dump=<file>     file to write final architectural state to
//   +vcd=<file>      optional VCD dump
//
// Emits final regfile x0..x31 and any non-zero data-memory words, in a format
// the Python scoreboard parses and compares against the ISS golden model.
//==============================================================================
module tb_dump;
    reg clk = 0;
    reg rst = 1;
    integer cycles, i, fd;
    reg [1023:0] dumpfile, vcdfile;

    full_pipeline dut (.clk(clk), .rst(rst));

    always #5 clk = ~clk;   // 100 MHz

    initial begin
        if (!$value$plusargs("cycles=%d", cycles)) cycles = 500;

        if ($value$plusargs("vcd=%s", vcdfile)) begin
            $dumpfile("dump.vcd");
            $dumpvars(0, tb_dump);
        end

        // reset for 2 full cycles
        rst = 1;
        repeat (2) @(posedge clk);
        #1 rst = 0;

        repeat (cycles) @(posedge clk);

        // ---- dump architectural state ----------------------------------
        if ($value$plusargs("dump=%s", dumpfile)) begin
            fd = $fopen(dumpfile, "w");
        end else begin
            fd = 32'h8000_0001;   // stdout
        end

        $fdisplay(fd, "# RV32I final architectural state");
        for (i = 0; i < 32; i = i + 1)
            $fdisplay(fd, "x%0d %08x", i, dut.regfile_u.regs[i]);
        for (i = 0; i < 256; i = i + 1)
            if (dut.g_int_dmem.dmem_u.memory[i] !== 32'b0)
                $fdisplay(fd, "m%0d %08x", i, dut.g_int_dmem.dmem_u.memory[i]);
        if (fd != 32'h8000_0001) $fclose(fd);

        $finish;
    end
endmodule

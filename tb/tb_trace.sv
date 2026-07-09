`timescale 1ns/1ps
//==============================================================================
// tb_trace : commit-log harness for transaction-level scoreboarding.
//
// Logs every ARCHITECTURAL register write-back as "COMMIT <rd> <wdata>" (in
// program order, since the in-order pipeline retires in order). x0 writes are
// omitted (architecturally no-ops). Also dumps final state like tb_dump.
//
// The Python scoreboard compares this commit stream instruction-by-instruction
// against the ISS golden trace -- the open-tool equivalent of a UVM scoreboard
// consuming monitored transactions.
//   +imem=<file>  +cycles=<n>  +trace=<file>  +dump=<file>
//==============================================================================
module tb_trace;
    reg clk = 0, rst = 1;
    integer cycles, i, tf, df;
    reg [1023:0] tracefile, dumpfile;

    full_pipeline dut (.clk(clk), .rst(rst));
    always #5 clk = ~clk;

    initial begin
        if (!$value$plusargs("cycles=%d", cycles)) cycles = 500;
        tf = 0;
        if ($value$plusargs("trace=%s", tracefile)) tf = $fopen(tracefile, "w");

        rst = 1; repeat (2) @(posedge clk); #1 rst = 0;

        // sample WB-stage commits each cycle
        for (i = 0; i < cycles; i = i + 1) begin
            @(posedge clk);
            if (tf && dut.memwb_reg_write && (dut.memwb_rd != 5'd0)
                   && !dut.mem_stall)
                $fdisplay(tf, "COMMIT %0d %08x", dut.memwb_rd, dut.wb_data);
        end

        if (tf) $fclose(tf);

        if ($value$plusargs("dump=%s", dumpfile)) begin
            df = $fopen(dumpfile, "w");
            for (i = 0; i < 32; i = i + 1)
                $fdisplay(df, "x%0d %08x", i, dut.regfile_u.regs[i]);
            for (i = 0; i < 256; i = i + 1)
                if (dut.g_int_dmem.dmem_u.memory[i] !== 32'b0)
                    $fdisplay(df, "m%0d %08x", i, dut.g_int_dmem.dmem_u.memory[i]);
            $fclose(df);
        end
        $finish;
    end
endmodule

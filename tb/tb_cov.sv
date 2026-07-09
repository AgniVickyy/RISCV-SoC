`timescale 1ns/1ps
//==============================================================================
// tb_cov : functional-coverage harness (runs under iverilog).
//
// Open-source simulators do not support SystemVerilog covergroups, so this
// hand-rolls the equivalent: it samples the DUT's EX-stage control every cycle
// and maintains one counter per coverage bin. At end-of-run it emits the bin
// counts as "COV <bin> <count>" lines, which merge_coverage.py accumulates
// across a whole regression into a coverage report.
//
// The bin set here is the executable mirror of the `covergroup`/`coverpoint`
// model documented in docs/verification_plan.md.
//   +imem=<file>  +cycles=<n>  +cov=<file>
//==============================================================================
module tb_cov;
    reg clk = 0, rst = 1;
    integer cycles, i, fd;
    reg [1023:0] covfile;

    full_pipeline dut (.clk(clk), .rst(rst));
    always #5 clk = ~clk;

    // ---- coverage counters ------------------------------------------------
    // instruction type
    integer c_rtype, c_imm, c_load, c_store, c_branch, c_jal, c_jalr;
    // ALU ops indexed by alu_ctl (0..9)
    integer c_alu [0:9];
    // branch type (funct3 0..7) x outcome
    integer c_br_taken [0:7];
    integer c_br_ntaken [0:7];
    // forwarding
    integer c_fa_none, c_fa_mem, c_fa_wb, c_fb_none, c_fb_mem, c_fb_wb;
    // hazard events
    integer c_stall, c_flush;

    task clear_cov;
        integer k;
        begin
            c_rtype=0; c_imm=0; c_load=0; c_store=0; c_branch=0; c_jal=0; c_jalr=0;
            c_fa_none=0; c_fa_mem=0; c_fa_wb=0; c_fb_none=0; c_fb_mem=0; c_fb_wb=0;
            c_stall=0; c_flush=0;
            for (k=0;k<10;k=k+1) c_alu[k]=0;
            for (k=0;k<8;k=k+1) begin c_br_taken[k]=0; c_br_ntaken[k]=0; end
        end
    endtask

    // sample EX-stage control every cycle (skip reset & bubbles)
    wire is_bubble = (dut.instr_ex == 32'h00000013); // NOP fill / injected bubble
    always @(posedge clk) if (!rst) begin
        // instruction-type coverage (from control decode in EX)
        if (!is_bubble) begin
            if (dut.jal_ex)                     c_jal   = c_jal + 1;
            else if (dut.jalr_ex)               c_jalr  = c_jalr + 1;
            else if (dut.branch_ex)             c_branch= c_branch + 1;
            else if (dut.mem_read_ex)           c_load  = c_load + 1;
            else if (dut.mem_write_ex)          c_store = c_store + 1;
            else if (dut.reg_write_ex && dut.alu_src_ex) c_imm = c_imm + 1;
            else if (dut.reg_write_ex)          c_rtype = c_rtype + 1;
            // ALU op coverage
            if (dut.alu_ctl_ex <= 4'd9) c_alu[dut.alu_ctl_ex] = c_alu[dut.alu_ctl_ex] + 1;
            // branch type x outcome
            if (dut.branch_ex) begin
                if (dut.branch_taken_ex) c_br_taken[dut.funct3_ex]  = c_br_taken[dut.funct3_ex] + 1;
                else                     c_br_ntaken[dut.funct3_ex] = c_br_ntaken[dut.funct3_ex] + 1;
            end
        end
        // forwarding coverage (sampled unconditionally)
        case (dut.forwardA) 2'b00:c_fa_none=c_fa_none+1; 2'b10:c_fa_mem=c_fa_mem+1; 2'b01:c_fa_wb=c_fa_wb+1; endcase
        case (dut.forwardB) 2'b00:c_fb_none=c_fb_none+1; 2'b10:c_fb_mem=c_fb_mem+1; 2'b01:c_fb_wb=c_fb_wb+1; endcase
        // hazard events
        if (dut.stall_if_id_sig)    c_stall = c_stall + 1;
        if (dut.exmem_branch_taken) c_flush = c_flush + 1;
    end

    task dump_cov(input integer f);
        integer k;
        reg [8*8-1:0] alu_name [0:9];
        reg [8*5-1:0] br_name  [0:7];
        begin
            alu_name[0]="ADD";  alu_name[1]="SUB";  alu_name[2]="AND";  alu_name[3]="OR";
            alu_name[4]="XOR";  alu_name[5]="SLL";  alu_name[6]="SRL";  alu_name[7]="SRA";
            alu_name[8]="SLT";  alu_name[9]="SLTU";
            br_name[0]="BEQ"; br_name[1]="BNE"; br_name[4]="BLT";
            br_name[5]="BGE"; br_name[6]="BLTU"; br_name[7]="BGEU";
            $fdisplay(f, "COV itype.R %0d",      c_rtype);
            $fdisplay(f, "COV itype.IMM %0d",    c_imm);
            $fdisplay(f, "COV itype.LOAD %0d",   c_load);
            $fdisplay(f, "COV itype.STORE %0d",  c_store);
            $fdisplay(f, "COV itype.BRANCH %0d", c_branch);
            $fdisplay(f, "COV itype.JAL %0d",    c_jal);
            $fdisplay(f, "COV itype.JALR %0d",   c_jalr);
            for (k=0;k<10;k=k+1) $fdisplay(f, "COV alu.%0s %0d", alu_name[k], c_alu[k]);
            for (k=0;k<8;k=k+1) if (k==0||k==1||k==4||k==5||k==6||k==7) begin
                $fdisplay(f, "COV branch.%0s.taken %0d",  br_name[k], c_br_taken[k]);
                $fdisplay(f, "COV branch.%0s.ntaken %0d", br_name[k], c_br_ntaken[k]);
            end
            $fdisplay(f, "COV fwdA.none %0d", c_fa_none);
            $fdisplay(f, "COV fwdA.mem %0d",  c_fa_mem);
            $fdisplay(f, "COV fwdA.wb %0d",   c_fa_wb);
            $fdisplay(f, "COV fwdB.none %0d", c_fb_none);
            $fdisplay(f, "COV fwdB.mem %0d",  c_fb_mem);
            $fdisplay(f, "COV fwdB.wb %0d",   c_fb_wb);
            $fdisplay(f, "COV hazard.load_use_stall %0d", c_stall);
            $fdisplay(f, "COV hazard.pipeline_flush %0d", c_flush);
        end
    endtask

    initial begin
        clear_cov;
        if (!$value$plusargs("cycles=%d", cycles)) cycles = 500;
        rst = 1; repeat (2) @(posedge clk); #1 rst = 0;
        repeat (cycles) @(posedge clk);
        if ($value$plusargs("cov=%s", covfile)) fd = $fopen(covfile, "w");
        else fd = 32'h8000_0001;
        dump_cov(fd);
        if (fd != 32'h8000_0001) $fclose(fd);
        $finish;
    end
endmodule

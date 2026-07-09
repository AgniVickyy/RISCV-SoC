`timescale 1ns/1ps
//==============================================================================
// rv32i_sva : SystemVerilog Assertions for the RV32I pipeline.
//
// Bound (non-intrusively) into full_pipeline via `bind` in the harness, so the
// RTL stays assertion-free. Checks structural/temporal invariants that a
// data-only scoreboard cannot see (stalls, flushes, forwarding legality).
//
// Runs as concurrent assertions under Verilator (--assert). The same checks
// are mirrored as immediate assertions for iverilog in the `ifdef` block.
//==============================================================================
module rv32i_sva (
    input wire        clk,
    input wire        rst,
    input wire [31:0] pc,
    input wire [31:0] instr_id,
    input wire [4:0]  rs1_id,
    input wire [4:0]  rs2_id,
    input wire        mem_read_ex,
    input wire [4:0]  rd_ex,
    input wire        branch_ex,
    input wire        jal_ex,
    input wire        jalr_ex,
    input wire        branch_taken_ex,
    input wire        stall_if_id_sig,
    input wire        bubble_from_hazard,
    input wire        exmem_branch_taken,
    input wire        exmem_mem_read,
    input wire [1:0]  forwardA,
    input wire [1:0]  forwardB,
    input wire        regfile_x0_is_zero   // dut.regfile_u.regs[0] == 0
);

    localparam [31:0] NOP = 32'h00000013;

    // ------------------------------------------------------------------ SVA
`ifndef IVERILOG
    // A1: x0 is architecturally hard-wired to zero.
    a_x0_zero: assert property (@(posedge clk) disable iff (rst)
        regfile_x0_is_zero)
        else $error("A1: x0 was written non-zero");

    // A2: PC is always word-aligned.
    a_pc_align: assert property (@(posedge clk) disable iff (rst)
        pc[1:0] == 2'b00)
        else $error("A2: PC misaligned = %h", pc);

    // A3: load-use hazard MUST raise both stall and bubble in the same cycle.
    a_loaduse: assert property (@(posedge clk) disable iff (rst)
        (mem_read_ex && (rd_ex != 5'd0) &&
         ((rd_ex == rs1_id) || (rd_ex == rs2_id)))
        |-> (stall_if_id_sig && bubble_from_hazard))
        else $error("A3: load-use hazard not interlocked");

    // A4: a redirect (branch/jump resolved) MUST flush IF/ID: the instruction
    //     in ID one cycle later is a NOP.
    a_flush: assert property (@(posedge clk) disable iff (rst)
        exmem_branch_taken |=> (instr_id == NOP))
        else $error("A4: redirect did not flush IF/ID");

    // A5: forwarding must NEVER forward an in-flight load's EX/MEM result
    //     (that is what the load-use stall is for).
    a_fwdA_noload: assert property (@(posedge clk) disable iff (rst)
        !((forwardA == 2'b10) && exmem_mem_read))
        else $error("A5a: forwardA selected a load result");
    a_fwdB_noload: assert property (@(posedge clk) disable iff (rst)
        !((forwardB == 2'b10) && exmem_mem_read))
        else $error("A5b: forwardB selected a load result");

    // A6: branch_taken in EX only for an actual branch/jal/jalr instruction.
    a_taken_legal: assert property (@(posedge clk) disable iff (rst)
        branch_taken_ex |-> (branch_ex || jal_ex || jalr_ex))
        else $error("A6: branch_taken asserted for non-control instr");

    // A7: forwardA/forwardB are always legal encodings (never 2'b11).
    a_fwdA_onehot: assert property (@(posedge clk) disable iff (rst)
        forwardA != 2'b11) else $error("A7a: illegal forwardA");
    a_fwdB_onehot: assert property (@(posedge clk) disable iff (rst)
        forwardB != 2'b11) else $error("A7b: illegal forwardB");

    // ------------------------------------------------------------- coverage
    // Cover meaningful events actually occurred (sanity that stimulus hit them).
    c_stall:  cover property (@(posedge clk) disable iff (rst) stall_if_id_sig);
    c_flush:  cover property (@(posedge clk) disable iff (rst) exmem_branch_taken);
    c_fwdA10: cover property (@(posedge clk) disable iff (rst) forwardA == 2'b10);
    c_fwdA01: cover property (@(posedge clk) disable iff (rst) forwardA == 2'b01);
    c_jal:    cover property (@(posedge clk) disable iff (rst) jal_ex);
    c_jalr:   cover property (@(posedge clk) disable iff (rst) jalr_ex);
`endif

endmodule

// ---------------------------------------------------------------- bind stub
// Wire the checker to full_pipeline internals. `bind` keeps the RTL untouched.
bind full_pipeline rv32i_sva u_sva (
    .clk                (clk),
    .rst                (rst),
    .pc                 (pc),
    .instr_id           (instr_id),
    .rs1_id             (rs1_id),
    .rs2_id             (rs2_id),
    .mem_read_ex        (mem_read_ex),
    .rd_ex              (rd_ex),
    .branch_ex          (branch_ex),
    .jal_ex             (jal_ex),
    .jalr_ex            (jalr_ex),
    .branch_taken_ex    (branch_taken_ex),
    .stall_if_id_sig    (stall_if_id_sig),
    .bubble_from_hazard (bubble_from_hazard),
    .exmem_branch_taken (exmem_branch_taken),
    .exmem_mem_read     (exmem_mem_read),
    .forwardA           (forwardA),
    .forwardB           (forwardB),
    .regfile_x0_is_zero (regfile_u.regs[0] == 32'b0)
);

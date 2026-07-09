`timescale 1ns/1ps
//==============================================================================
// RV32I 5-stage pipeline (IF-ID-EX-MEM-WB), forwarding + hazard detection
// FIXED VERSION - see docs/verification_plan.md "Bug History" for the list of
// bugs found in the original RTL and fixed here:
//   BUG-01 (syntax)   : ID_EX_Reg trailing comma in port list
//   BUG-02 (syntax)   : MEM_WB_Reg missing comma after jal_in
//   BUG-03 (function) : EX branch resolution used ID-stage funct3 (wrong instr)
//   BUG-04 (function) : wrong-path instruction in ID escaped the branch flush
//   BUG-05 (function) : PC advanced during load-use stall -> instruction lost
//   BUG-06 (function) : no regfile write-through bypass -> distance-3 RAW fail
//   BUG-07 (function) : JAL/JALR never redirected the PC (fall-through)
//
// Supported ISA subset: R-type ALU, OP-IMM, LW, SW, BEQ/BNE/BLT/BGE/BLTU/BGEU,
//                       JAL, JALR.
// NOT supported (documented, excluded from stimulus): LUI, AUIPC, LB/LH/SB/SH,
//                       FENCE, CSR, ECALL/EBREAK.
//==============================================================================

////////////////////////////////////////////////////////////////////////////////
module PC #(
    parameter RESET_ADDR = 32'h00000000
)(
    input  wire        clk,
    input  wire        rst,        // async active-high
    input  wire [31:0] nextpc,
    output reg  [31:0] pc
);
    always @(posedge clk or posedge rst) begin
        if (rst) pc <= RESET_ADDR;
        else     pc <= nextpc;
    end
endmodule

////////////////////////////////////////////////////////////////////////////////
module InstructionMemory #(
    parameter AW = 8,
    parameter DEPTH = (1 << AW)
)(
    input  wire [31:0] addr,          // byte address
    output reg  [31:0] instruction
);
    reg [31:0] memory [0:DEPTH-1];
    integer i;
    reg [1023:0] hexfile;

    initial begin
        // NOP-fill so runaway PCs execute harmless ADDI x0,x0,0
        for (i = 0; i < DEPTH; i = i + 1) memory[i] = 32'h00000013;
        if ($value$plusargs("imem=%s", hexfile)) begin
            $display("[IMEM] loading %0s", hexfile);
            $readmemh(hexfile, memory);
        end
    end

    always @(*) begin
        instruction = memory[addr[AW+1:2]];
    end
endmodule

////////////////////////////////////////////////////////////////////////////////
module DataMemory #(
    parameter AW = 8,
    parameter DEPTH = (1 << AW)
)(
    input  wire        clk,
    input  wire        rst,
    input  wire [31:0] addr,
    input  wire [31:0] wdata,
    input  wire        MemRead,
    input  wire        MemWrite,
    output reg  [31:0] rdata
);
    reg [31:0] memory [0:DEPTH-1];
    integer i;
    initial for (i = 0; i < DEPTH; i = i + 1) memory[i] = 32'b0;

    always @(posedge clk) begin
        if (MemWrite) memory[addr[AW+1:2]] <= wdata;
    end

    always @(*) begin
        if (MemRead)
            rdata = memory[addr[AW+1:2]];
        else
            rdata = 32'b0;
    end
endmodule

////////////////////////////////////////////////////////////////////////////////
module REGFILE (
    input  wire        clk,
    input  wire        reset,
    input  wire [4:0]  rs1,
    input  wire [4:0]  rs2,
    input  wire [4:0]  rd,
    input  wire [31:0] wdata,
    input  wire        we,
    output wire [31:0] rdata1,
    output wire [31:0] rdata2
);
    reg [31:0] regs [0:31];
    integer i;
    always @(posedge clk or posedge reset) begin
        if (reset) begin
            for (i = 0; i < 32; i = i + 1) regs[i] <= 32'b0;
        end else begin
            if (we && (rd != 5'b0)) regs[rd] <= wdata;
        end
    end
    // FIX BUG-06: write-through bypass. A distance-3 producer is in WB while
    // the consumer reads in ID; without this bypass the consumer latches the
    // stale pre-write value and no forwarding path can save it later.
    assign rdata1 = (we && (rd != 5'b0) && (rd == rs1)) ? wdata : regs[rs1];
    assign rdata2 = (we && (rd != 5'b0) && (rd == rs2)) ? wdata : regs[rs2];
endmodule

////////////////////////////////////////////////////////////////////////////////
module ALU32 (
    input  wire [31:0] A,
    input  wire [31:0] B,
    input  wire [3:0]  alu_ctl,
    output reg  [31:0] Result,
    output reg         Zero,
    output reg         Carry,
    output reg         Overflow
);
    reg [32:0] tmp;
    always @(*) begin
        Result = 32'b0; Zero = 1'b0; Carry = 1'b0; Overflow = 1'b0; tmp = 33'b0;
        case (alu_ctl)
            4'b0000: begin
                    tmp = {1'b0,A} + {1'b0,B};
                    Result = tmp[31:0];
                    Carry = tmp[32];
                    Overflow = ((A[31]==B[31]) && (Result[31] != A[31]));
            end
            4'b0001: begin
                tmp = {1'b0,A} - {1'b0,B};
                Result = tmp[31:0];
                Carry = tmp[32];
                Overflow = ((A[31] != B[31]) && (Result[31] != A[31]));
            end
            4'b0010: Result = A & B;
            4'b0011: Result = A | B;
            4'b0100: Result = A ^ B;
            4'b0101: Result = A << B[4:0];
            4'b0110: Result = A >> B[4:0];
            4'b0111: Result = $signed(A) >>> B[4:0];
            4'b1000: Result = ($signed(A) < $signed(B)) ? 32'd1 : 32'd0;
            4'b1001: Result = (A < B) ? 32'd1 : 32'd0;
            default: Result = 32'd0;
        endcase
        Zero = (Result == 32'd0);
    end
endmodule

////////////////////////////////////////////////////////////////////////////////
module ID_stage (
    input  wire [31:0] instr_in,
    output wire [6:0]  opcode,
    output wire [4:0]  rd,
    output wire [4:0]  rs1,
    output wire [4:0]  rs2,
    output wire [2:0]  funct3,
    output wire [6:0]  funct7,
    output reg  [31:0] imm_out
);
    assign opcode = instr_in[6:0];
    assign rd     = instr_in[11:7];
    assign funct3 = instr_in[14:12];
    assign rs1    = instr_in[19:15];
    assign rs2    = instr_in[24:20];
    assign funct7 = instr_in[31:25];

    wire [31:0] imm_I = {{20{instr_in[31]}}, instr_in[31:20]};
    wire [31:0] imm_S = {{20{instr_in[31]}}, instr_in[31:25], instr_in[11:7]};
    wire [31:0] imm_B = {{19{instr_in[31]}}, instr_in[31], instr_in[7], instr_in[30:25], instr_in[11:8], 1'b0};
    wire [31:0] imm_U = {instr_in[31:12], 12'b0};
    wire [31:0] imm_J = {{11{instr_in[31]}}, instr_in[31], instr_in[19:12], instr_in[20], instr_in[30:21], 1'b0};

    always @(*) begin
        case (instr_in[6:0])
            7'b0000011: imm_out = imm_I; // LOAD
            7'b0010011: imm_out = imm_I; // OP-IMM
            7'b1100111: imm_out = imm_I; // JALR
            7'b0100011: imm_out = imm_S; // STORE
            7'b1100011: imm_out = imm_B; // BRANCH
            7'b0110111: imm_out = imm_U; // LUI (decoded, not executed)
            7'b0010111: imm_out = imm_U; // AUIPC (decoded, not executed)
            7'b1101111: imm_out = imm_J; // JAL
            default:    imm_out = 32'b0;
        endcase
    end
endmodule

////////////////////////////////////////////////////////////////////////////////
module ControlUnit (
    input  wire [6:0] opcode,
    input  wire [2:0] funct3,
    input  wire [6:0] funct7,
    output reg  [3:0] alu_ctl,
    output reg        alu_src,
    output reg        mem_read,
    output reg        mem_write,
    output reg        reg_write,
    output reg        mem_to_reg,
    output reg        branch,
    output reg        jal,
    output reg        jalr
);
    localparam ALU_ADD  = 4'b0000;
    localparam ALU_SUB  = 4'b0001;
    localparam ALU_AND  = 4'b0010;
    localparam ALU_OR   = 4'b0011;
    localparam ALU_XOR  = 4'b0100;
    localparam ALU_SLL  = 4'b0101;
    localparam ALU_SRL  = 4'b0110;
    localparam ALU_SRA  = 4'b0111;
    localparam ALU_SLT  = 4'b1000;
    localparam ALU_SLTU = 4'b1001;

    always @(*) begin
        alu_ctl    = ALU_ADD;
        alu_src    = 1'b0;
        mem_read   = 1'b0;
        mem_write  = 1'b0;
        reg_write  = 1'b0;
        mem_to_reg = 1'b0;
        branch     = 1'b0;
        jal        = 1'b0;
        jalr       = 1'b0;

        case (opcode)
            7'b0110011: begin // R-type
                reg_write = 1'b1;
                alu_src = 1'b0;
                mem_to_reg = 1'b0;
                case (funct3)
                    3'b000: alu_ctl = (funct7 == 7'b0100000) ? ALU_SUB : ALU_ADD;
                    3'b111: alu_ctl = ALU_AND;
                    3'b110: alu_ctl = ALU_OR;
                    3'b100: alu_ctl = ALU_XOR;
                    3'b001: alu_ctl = ALU_SLL;
                    3'b101: alu_ctl = (funct7 == 7'b0100000) ? ALU_SRA : ALU_SRL;
                    3'b010: alu_ctl = ALU_SLT;
                    3'b011: alu_ctl = ALU_SLTU;
                    default: alu_ctl = ALU_ADD;
                endcase
            end

            7'b0010011: begin // I-type ALU immediate
                reg_write = 1'b1;
                alu_src = 1'b1;
                mem_to_reg = 1'b0;
                case (funct3)
                    3'b000: alu_ctl = ALU_ADD;
                    3'b111: alu_ctl = ALU_AND;
                    3'b110: alu_ctl = ALU_OR;
                    3'b100: alu_ctl = ALU_XOR;
                    3'b001: alu_ctl = ALU_SLL;
                    3'b101: alu_ctl = (funct7 == 7'b0100000) ? ALU_SRA : ALU_SRL;
                    3'b010: alu_ctl = ALU_SLT;
                    3'b011: alu_ctl = ALU_SLTU;
                    default: alu_ctl = ALU_ADD;
                endcase
            end

            7'b0000011: begin // LOAD (LW only)
                mem_read = 1'b1;
                reg_write = 1'b1;
                mem_to_reg = 1'b1;
                alu_src = 1'b1;
                alu_ctl = ALU_ADD;
            end

            7'b0100011: begin // STORE (SW only)
                mem_write = 1'b1;
                alu_src = 1'b1;
                alu_ctl = ALU_ADD;
            end

            7'b1100011: begin // BRANCH
                branch = 1'b1;
                case (funct3)
                    3'b000: alu_ctl = ALU_SUB;  // BEQ
                    3'b001: alu_ctl = ALU_SUB;  // BNE
                    3'b100: alu_ctl = ALU_SLT;  // BLT
                    3'b101: alu_ctl = ALU_SLT;  // BGE
                    3'b110: alu_ctl = ALU_SLTU; // BLTU
                    3'b111: alu_ctl = ALU_SLTU; // BGEU
                    default: alu_ctl = ALU_SUB;
                endcase
            end

            7'b1101111: begin // JAL
                jal = 1'b1;
                reg_write = 1'b1;
                mem_to_reg = 1'b0;
            end

            7'b1100111: begin // JALR
                jalr = 1'b1;
                reg_write = 1'b1;
                alu_src = 1'b1;
                alu_ctl = ALU_ADD;
            end

            default: begin
                // keep defaults (NOP)
            end
        endcase
    end
endmodule

////////////////////////////////////////////////////////////////////////////////
module IF_ID_Reg(
    input  wire        clk,
    input  wire        rst,
    input  wire        stall,
    input  wire        flush,
    input  wire [31:0] pc_in,
    input  wire [31:0] instr_in,
    output reg  [31:0] pc_out,
    output reg  [31:0] instr_out
);
    localparam [31:0] NOP = 32'h00000013; // addi x0,x0,0
    always @(posedge clk or posedge rst) begin
        if (rst) begin
            pc_out    <= 32'b0;
            instr_out <= NOP;
        end else if (flush) begin
            // FIX BUG-04 (part): flush has priority over stall. A stall
            // computed on a wrong-path instruction must not preserve it.
            pc_out    <= 32'b0;
            instr_out <= NOP;
        end else if (stall) begin
            pc_out    <= pc_out;
            instr_out <= instr_out;
        end else begin
            pc_out    <= pc_in;
            instr_out <= instr_in;
        end
    end
endmodule

////////////////////////////////////////////////////////////////////////////////
module ID_EX_Reg(
    input  wire        clk,
    input  wire        rst,
    input  wire        stall,      // freeze (hold) on a downstream memory stall
    input  wire        bubble,
    input  wire [31:0] pc_in,
    input  wire [31:0] instr_in,
    input  wire [31:0] rs1_data_in,
    input  wire [31:0] rs2_data_in,
    input  wire [31:0] imm_in,
    input  wire [4:0]  rs1_in,
    input  wire [4:0]  rs2_in,
    input  wire [4:0]  rd_in,
    input  wire [2:0]  funct3_in,
    input  wire [3:0]  alu_ctl_in,
    input  wire        alu_src_in,
    input  wire        mem_read_in,
    input  wire        mem_write_in,
    input  wire        reg_write_in,
    input  wire        mem_to_reg_in,
    input  wire        branch_in,
    input  wire        jal_in,
    input  wire        jalr_in,
    output reg  [31:0] pc_out,
    output reg  [31:0] instr_out,
    output reg  [31:0] rs1_data_out,
    output reg  [31:0] rs2_data_out,
    output reg  [31:0] imm_out,
    output reg  [4:0]  rs1_out,
    output reg  [4:0]  rs2_out,
    output reg  [4:0]  rd_out,
    output reg  [2:0]  funct3_out,
    output reg  [3:0]  alu_ctl_out,
    output reg         alu_src_out,
    output reg         mem_read_out,
    output reg         mem_write_out,
    output reg         reg_write_out,
    output reg         mem_to_reg_out,
    output reg         branch_out,
    output reg         jal_out,
    output reg         jalr_out   // FIX BUG-01: trailing comma removed, JALR piped
);
    localparam [31:0] ZERO32 = 32'b0;
    localparam [3:0]  ZERO4  = 4'b0000;
    // Priority: reset > stall(hold) > bubble(insert NOP) > normal load.
    // A memory stall freezes the whole pipeline, so holding wins over the
    // load-use bubble that may be requested in the same cycle.
    always @(posedge clk or posedge rst) begin
        if (rst) begin
            pc_out         <= ZERO32; instr_out <= 32'h00000013;
            rs1_data_out   <= ZERO32; rs2_data_out <= ZERO32;
            imm_out        <= ZERO32;
            rs1_out        <= 5'b0; rs2_out <= 5'b0; rd_out <= 5'b0;
            funct3_out     <= 3'b0;
            alu_ctl_out    <= ZERO4; alu_src_out <= 1'b0;
            mem_read_out   <= 1'b0; mem_write_out <= 1'b0;
            reg_write_out  <= 1'b0; mem_to_reg_out <= 1'b0;
            branch_out     <= 1'b0;
            jal_out        <= 1'b0;
            jalr_out       <= 1'b0;
        end else if (stall) begin
            // hold all outputs
            pc_out <= pc_out; instr_out <= instr_out;
        end else if (bubble) begin
            pc_out         <= ZERO32; instr_out <= 32'h00000013;
            rs1_data_out   <= ZERO32; rs2_data_out <= ZERO32;
            imm_out        <= ZERO32;
            rs1_out        <= 5'b0; rs2_out <= 5'b0; rd_out <= 5'b0;
            funct3_out     <= 3'b0;
            alu_ctl_out    <= ZERO4; alu_src_out <= 1'b0;
            mem_read_out   <= 1'b0; mem_write_out <= 1'b0;
            reg_write_out  <= 1'b0; mem_to_reg_out <= 1'b0;
            branch_out     <= 1'b0;
            jal_out        <= 1'b0;
            jalr_out       <= 1'b0;
        end else begin
            pc_out         <= pc_in; instr_out <= instr_in;
            rs1_data_out   <= rs1_data_in; rs2_data_out <= rs2_data_in;
            imm_out        <= imm_in;
            rs1_out        <= rs1_in; rs2_out <= rs2_in; rd_out <= rd_in;
            funct3_out     <= funct3_in;
            alu_ctl_out    <= alu_ctl_in; alu_src_out <= alu_src_in;
            mem_read_out   <= mem_read_in; mem_write_out <= mem_write_in;
            reg_write_out  <= reg_write_in; mem_to_reg_out <= mem_to_reg_in;
            branch_out     <= branch_in;
            jal_out        <= jal_in;
            jalr_out       <= jalr_in;
        end
    end
endmodule

////////////////////////////////////////////////////////////////////////////////
module EX_stage (
    input  wire [31:0] pc_in,
    input  wire [31:0] rs1_data,
    input  wire [31:0] rs2_data,
    input  wire [31:0] imm,
    input  wire [3:0]  alu_ctl,
    input  wire        alu_src,
    input  wire        branch,
    input  wire        jal,
    input  wire        jalr,
    input  wire [2:0]  funct3,
    output wire [31:0] alu_result,
    output wire        zero_flag,
    output wire        branch_taken,
    output wire [31:0] branch_target,
    output wire [31:0] pc_plus_4
);
    wire [31:0] operand2 = (alu_src) ? imm : rs2_data;
    wire alu_zero, alu_carry, alu_ov;
    wire [31:0] alu_res;
    ALU32 alu_u (.A(rs1_data), .B(operand2), .alu_ctl(alu_ctl),
                 .Result(alu_res), .Zero(alu_zero), .Carry(alu_carry), .Overflow(alu_ov));
    assign alu_result = alu_res;
    assign zero_flag  = alu_zero;

    // FIX BUG-07: JAL target = pc+imm, JALR target = (rs1+imm) & ~1
    assign branch_target = jalr ? ((rs1_data + imm) & 32'hFFFF_FFFE)
                                : (pc_in + imm);
    assign pc_plus_4 = pc_in + 32'd4;

    // comparisons for branch types
    wire signed_less   = ($signed(rs1_data) < $signed(rs2_data));
    wire unsigned_less = (rs1_data < rs2_data);
    wire beq  = (funct3 == 3'b000);
    wire bne  = (funct3 == 3'b001);
    wire blt  = (funct3 == 3'b100);
    wire bge  = (funct3 == 3'b101);
    wire bltu = (funct3 == 3'b110);
    wire bgeu = (funct3 == 3'b111);

    wire cond_met = (beq  & alu_zero) |
                    (bne  & ~alu_zero) |
                    (blt  & signed_less) |
                    (bge  & ~signed_less) |
                    (bltu & unsigned_less) |
                    (bgeu & ~unsigned_less);

    // FIX BUG-07: jumps are unconditional redirects
    assign branch_taken = (branch & cond_met) | jal | jalr;
endmodule

////////////////////////////////////////////////////////////////////////////////
module EX_MEM_Reg (
    input  wire        clk,
    input  wire        rst,
    input  wire        stall,      // hold the memory op in MEM during a bus stall
    input  wire [31:0] alu_result_in,
    input  wire [31:0] reg_data2_in,
    input  wire        mem_read_in,
    input  wire        mem_write_in,
    input  wire        reg_write_in,
    input  wire        mem_to_reg_in,
    input  wire        branch_taken_in,
    input  wire [31:0] branch_target_in,
    input  wire [31:0] pc_plus_4_in,
    input  wire [4:0]  rd_in,
    input  wire        link_in,           // jal|jalr: select pc+4 at WB
    output reg  [31:0] alu_result_out,
    output reg  [31:0] reg_data2_out,
    output reg         mem_read_out,
    output reg         mem_write_out,
    output reg         reg_write_out,
    output reg         mem_to_reg_out,
    output reg         branch_taken_out,
    output reg  [31:0] branch_target_out,
    output reg  [31:0] pc_plus_4_out,
    output reg  [4:0]  rd_out,
    output reg         link_out
);
    always @(posedge clk or posedge rst) begin
        if (rst) begin
            alu_result_out    <= 32'b0;
            reg_data2_out     <= 32'b0;
            mem_read_out      <= 1'b0;
            mem_write_out     <= 1'b0;
            reg_write_out     <= 1'b0;
            mem_to_reg_out    <= 1'b0;
            branch_taken_out  <= 1'b0;
            branch_target_out <= 32'b0;
            pc_plus_4_out     <= 32'b0;
            rd_out            <= 5'b0;
            link_out          <= 1'b0;
        end else if (stall) begin
            // hold: the memory op is stalled in the MEM stage
            alu_result_out    <= alu_result_out;
        end else begin
            alu_result_out    <= alu_result_in;
            reg_data2_out     <= reg_data2_in;
            mem_read_out      <= mem_read_in;
            mem_write_out     <= mem_write_in;
            reg_write_out     <= reg_write_in;
            mem_to_reg_out    <= mem_to_reg_in;
            branch_taken_out  <= branch_taken_in;
            branch_target_out <= branch_target_in;
            pc_plus_4_out     <= pc_plus_4_in;
            rd_out            <= rd_in;
            link_out          <= link_in;
        end
    end
endmodule

////////////////////////////////////////////////////////////////////////////////
module MEM_WB_Reg (
    input  wire        clk,
    input  wire        rst,
    input  wire        stall,      // hold (freeze) while MEM is stalled
    input  wire [31:0] alu_result_in,
    input  wire [31:0] mem_rdata_in,
    input  wire [4:0]  rd_in,
    input  wire        reg_write_in,
    input  wire        mem_to_reg_in,
    input  wire [31:0] pc_plus_4_in,
    input  wire        link_in,           // FIX BUG-02: comma restored
    output reg  [31:0] alu_result_out,
    output reg  [31:0] mem_rdata_out,
    output reg  [4:0]  rd_out,
    output reg         reg_write_out,
    output reg         mem_to_reg_out,
    output reg  [31:0] pc_plus_4_out,
    output reg         link_out
);
    always @(posedge clk or posedge rst) begin
        if (rst) begin
            alu_result_out <= 32'b0;
            mem_rdata_out  <= 32'b0;
            rd_out         <= 5'b0;
            reg_write_out  <= 1'b0;
            mem_to_reg_out <= 1'b0;
            pc_plus_4_out  <= 32'b0;
            link_out       <= 1'b0;
        end else if (stall) begin
            // Freeze on a memory stall. The WB instruction re-commits its
            // (unchanged) result idempotently, keeping it available as a
            // forwarding source for an instruction frozen in EX behind it.
            alu_result_out <= alu_result_out;
        end else begin
            alu_result_out <= alu_result_in;
            mem_rdata_out  <= mem_rdata_in;
            rd_out         <= rd_in;
            reg_write_out  <= reg_write_in;
            mem_to_reg_out <= mem_to_reg_in;
            pc_plus_4_out  <= pc_plus_4_in;
            link_out       <= link_in;
        end
    end
endmodule

////////////////////////////////////////////////////////////////////////////////
module ForwardingUnit (
    input  wire [4:0] id_ex_rs1,
    input  wire [4:0] id_ex_rs2,
    input  wire [4:0] ex_mem_rd,
    input  wire [4:0] mem_wb_rd,
    input  wire       ex_mem_reg_write,
    input  wire       ex_mem_mem_read,
    input  wire       mem_wb_reg_write,
    output reg  [1:0] forwardA,
    output reg  [1:0] forwardB
);
    always @(*) begin
        forwardA = 2'b00;
        forwardB = 2'b00;
        // EX/MEM forwarding (priority). Never forward a load's ALU result:
        // load-use is handled by the hazard unit stall.
        if (ex_mem_reg_write && !ex_mem_mem_read && (ex_mem_rd != 5'b0) && (ex_mem_rd == id_ex_rs1)) forwardA = 2'b10;
        else if (mem_wb_reg_write && (mem_wb_rd != 5'b0) && (mem_wb_rd == id_ex_rs1)) forwardA = 2'b01;
        if (ex_mem_reg_write && !ex_mem_mem_read && (ex_mem_rd != 5'b0) && (ex_mem_rd == id_ex_rs2)) forwardB = 2'b10;
        else if (mem_wb_reg_write && (mem_wb_rd != 5'b0) && (mem_wb_rd == id_ex_rs2)) forwardB = 2'b01;
    end
endmodule

////////////////////////////////////////////////////////////////////////////////
module HazardUnit (
    input  wire       id_ex_mem_read,
    input  wire [4:0] id_ex_rd,
    input  wire [4:0] if_id_rs1,
    input  wire [4:0] if_id_rs2,
    output reg        stall_if_id,
    output reg        bubble_id_ex
);
    always @(*) begin
        if (id_ex_mem_read && (id_ex_rd != 5'b0) &&
           ((id_ex_rd == if_id_rs1) || (id_ex_rd == if_id_rs2))) begin
            stall_if_id  = 1;
            bubble_id_ex = 1;
        end else begin
            stall_if_id  = 0;
            bubble_id_ex = 0;
        end
    end
endmodule

////////////////////////////////////////////////////////////////////////////////
module full_pipeline #(
    parameter EXT_DMEM = 0        // 0: internal single-cycle DataMemory (pipeline
                                  //    verification). 1: external AXI-Lite data bus
                                  //    with wait states via dmem_stall_i (SoC).
)(
    input  wire clk,
    input  wire rst,
    // External data-memory interface (used only when EXT_DMEM = 1). Left
    // unconnected in pipeline-level testbenches, where EXT_DMEM defaults to 0.
    output wire [31:0] dmem_addr,
    output wire [31:0] dmem_wdata,
    output wire        dmem_read,
    output wire        dmem_write,
    input  wire [31:0] dmem_rdata_i,
    input  wire        dmem_stall_i
);
    // IF wires
    wire [31:0] pc, next_pc, instr_if;

    // IF/ID
    wire [31:0] pc_id, instr_id;

    // ID outputs
    wire [6:0] opcode; wire [4:0] rd_id, rs1_id, rs2_id; wire [2:0] funct3_id; wire [6:0] funct7_id;
    wire [31:0] imm_id;

    // Regfile read
    wire [31:0] reg_rdata1, reg_rdata2;

    // ID/EX (latched)
    wire [31:0] pc_ex, instr_ex, rs1_data_ex, rs2_data_ex, imm_ex;
    wire [4:0] rs1_ex, rs2_ex, rd_ex;
    wire [2:0] funct3_ex;
    wire [3:0] alu_ctl_ex; wire alu_src_ex, mem_read_ex, mem_write_ex, reg_write_ex, mem_to_reg_ex, branch_ex;
    wire        jal_ex, jalr_ex;

    // EX outputs
    wire [31:0] alu_result_ex; wire zero_ex, branch_taken_ex; wire [31:0] branch_target_ex, pc_plus_4_ex;
    wire [31:0] reg_data2_forwarded;

    // EX/MEM latched
    wire [31:0] exmem_alu_result, exmem_reg_data2, exmem_branch_target, exmem_pc_plus4;
    wire exmem_mem_read, exmem_mem_write, exmem_reg_write, exmem_mem_to_reg, exmem_branch_taken;
    wire [4:0] exmem_rd;
    wire       exmem_link;

    // MEM outputs
    wire [31:0] mem_rdata;

    // MEM/WB latched
    wire [31:0] memwb_alu_result, memwb_mem_rdata, memwb_pc_plus4;
    wire [4:0] memwb_rd;
    wire memwb_reg_write, memwb_mem_to_reg;
    wire memwb_link;

    // forwarding & hazard
    wire [1:0] forwardA, forwardB;
    wire stall_if_id_sig, bubble_from_hazard;

    // wb data
    wire [31:0] wb_data;

    // ---- data-memory bus (internal RAM or external AXI-Lite) --------------
    wire [31:0] int_mem_rdata;                 // from internal DataMemory
    wire mem_stall = (EXT_DMEM != 0) ? dmem_stall_i : 1'b0;
    assign mem_rdata  = (EXT_DMEM != 0) ? dmem_rdata_i : int_mem_rdata;
    assign dmem_addr  = exmem_alu_result;
    assign dmem_wdata = exmem_reg_data2;
    assign dmem_read  = exmem_mem_read;
    assign dmem_write = exmem_mem_write;

    // FIX BUG-05: hold PC during a load-use stall so the fetched instruction
    // is not dropped. Priority: branch/jump redirect > memory stall / load-use
    // hold > sequential. (A branch in MEM never coincides with a memory stall,
    // since a branch performs no data access.)
    assign next_pc = (exmem_branch_taken)          ? exmem_branch_target :
                     (mem_stall | stall_if_id_sig) ? pc :
                                                     (pc + 32'd4);

    // instantiate IF components
    PC pc_u (.clk(clk), .rst(rst), .nextpc(next_pc), .pc(pc));
    InstructionMemory #(.AW(8)) imem_u (.addr(pc), .instruction(instr_if));

    // IF/ID reg (flush on exmem_branch_taken; stall from hazard)
    IF_ID_Reg if_id_u (
        .clk(clk), .rst(rst),
        .stall(stall_if_id_sig | mem_stall),
        .flush(exmem_branch_taken),
        .pc_in(pc), .instr_in(instr_if),
        .pc_out(pc_id), .instr_out(instr_id)
    );

    // ID stage decode + immediate
    ID_stage id_u (.instr_in(instr_id),
                  .opcode(opcode), .rd(rd_id), .rs1(rs1_id), .rs2(rs2_id),
                  .funct3(funct3_id), .funct7(funct7_id), .imm_out(imm_id));

    // Control unit
    wire [3:0] alu_ctl_id; wire alu_src_id, mem_read_id, mem_write_id, reg_write_id, mem_to_reg_id, branch_id;
    wire jal_id, jalr_id;
    ControlUnit ctrl_u (.opcode(opcode), .funct3(funct3_id), .funct7(funct7_id),
                        .alu_ctl(alu_ctl_id), .alu_src(alu_src_id),
                        .mem_read(mem_read_id), .mem_write(mem_write_id),
                        .reg_write(reg_write_id), .mem_to_reg(mem_to_reg_id),
                        .branch(branch_id), .jal(jal_id), .jalr(jalr_id));

    // Register file (write-back from MEM/WB stage)
    REGFILE regfile_u (
        .clk(clk), .reset(rst),
        .rs1(rs1_id), .rs2(rs2_id),
        .rd(memwb_rd), .wdata(wb_data), .we(memwb_reg_write),
        .rdata1(reg_rdata1), .rdata2(reg_rdata2)
    );

    // ID/EX register
    wire bubble_id_ex_final;
    ID_EX_Reg id_ex_u (
        .clk(clk), .rst(rst), .stall(mem_stall), .bubble(bubble_id_ex_final),
        .pc_in(pc_id), .instr_in(instr_id),
        .rs1_data_in(reg_rdata1), .rs2_data_in(reg_rdata2),
        .imm_in(imm_id), .rs1_in(rs1_id), .rs2_in(rs2_id), .rd_in(rd_id),
        .funct3_in(funct3_id),                    // FIX BUG-03: funct3 is pipelined
        .alu_ctl_in(alu_ctl_id), .alu_src_in(alu_src_id),
        .mem_read_in(mem_read_id), .mem_write_in(mem_write_id),
        .reg_write_in(reg_write_id), .mem_to_reg_in(mem_to_reg_id),
        .branch_in(branch_id),
        .jal_in(jal_id),
        .jalr_in(jalr_id),

        .pc_out(pc_ex), .instr_out(instr_ex),
        .rs1_data_out(rs1_data_ex), .rs2_data_out(rs2_data_ex),
        .imm_out(imm_ex), .rs1_out(rs1_ex), .rs2_out(rs2_ex), .rd_out(rd_ex),
        .funct3_out(funct3_ex),
        .alu_ctl_out(alu_ctl_ex), .alu_src_out(alu_src_ex),
        .mem_read_out(mem_read_ex), .mem_write_out(mem_write_ex),
        .reg_write_out(reg_write_ex), .mem_to_reg_out(mem_to_reg_ex),
        .branch_out(branch_ex),
        .jal_out(jal_ex),
        .jalr_out(jalr_ex)
    );

    // Forwarding unit uses EX/MEM and MEM/WB latched rd
    ForwardingUnit fwd_u (
        .id_ex_rs1(rs1_ex),
        .id_ex_rs2(rs2_ex),
        .ex_mem_rd(exmem_rd),
        .mem_wb_rd(memwb_rd),
        .ex_mem_reg_write(exmem_reg_write),
        .ex_mem_mem_read(exmem_mem_read),
        .mem_wb_reg_write(memwb_reg_write),
        .forwardA(forwardA),
        .forwardB(forwardB)
    );

    // Forward multiplexers
    wire [31:0] fwdA_mux_ex = (forwardA == 2'b10) ? exmem_alu_result :
                              (forwardA == 2'b01) ? wb_data : rs1_data_ex;
    wire [31:0] fwdB_mux_ex = (forwardB == 2'b10) ? exmem_alu_result :
                              (forwardB == 2'b01) ? wb_data : rs2_data_ex;

    assign reg_data2_forwarded = fwdB_mux_ex;

    // EX stage (use forwarded operands)
    EX_stage ex_u (
        .pc_in(pc_ex),
        .rs1_data(fwdA_mux_ex),
        .rs2_data(fwdB_mux_ex),
        .imm(imm_ex),
        .alu_ctl(alu_ctl_ex),
        .alu_src(alu_src_ex),
        .branch(branch_ex),
        .jal(jal_ex),
        .jalr(jalr_ex),
        .funct3(funct3_ex),                       // FIX BUG-03
        .alu_result(alu_result_ex),
        .zero_flag(zero_ex),
        .branch_taken(branch_taken_ex),
        .branch_target(branch_target_ex),
        .pc_plus_4(pc_plus_4_ex)
    );

    // EX/MEM register
    EX_MEM_Reg exmem_u (
        .clk(clk), .rst(rst), .stall(mem_stall),
        .alu_result_in(alu_result_ex),
        .reg_data2_in(reg_data2_forwarded),
        .mem_read_in(mem_read_ex),
        .mem_write_in(mem_write_ex),
        .reg_write_in(reg_write_ex),
        .mem_to_reg_in(mem_to_reg_ex),
        .branch_taken_in(branch_taken_ex),
        .branch_target_in(branch_target_ex),
        .pc_plus_4_in(pc_plus_4_ex),
        .rd_in(rd_ex),
        .link_in(jal_ex | jalr_ex),

        .alu_result_out(exmem_alu_result),
        .reg_data2_out(exmem_reg_data2),
        .mem_read_out(exmem_mem_read),
        .mem_write_out(exmem_mem_write),
        .reg_write_out(exmem_reg_write),
        .mem_to_reg_out(exmem_mem_to_reg),
        .branch_taken_out(exmem_branch_taken),
        .branch_target_out(exmem_branch_target),
        .pc_plus_4_out(exmem_pc_plus4),
        .rd_out(exmem_rd),
        .link_out(exmem_link)
    );

    // Data memory: internal single-cycle RAM (pipeline-level, EXT_DMEM=0) or
    // an external AXI-Lite bus (SoC-level, EXT_DMEM=1).
    generate
        if (EXT_DMEM == 0) begin : g_int_dmem
            DataMemory #(.AW(8)) dmem_u (
                .clk(clk), .rst(rst),
                .addr(exmem_alu_result),
                .wdata(exmem_reg_data2),
                .MemRead(exmem_mem_read),
                .MemWrite(exmem_mem_write),
                .rdata(int_mem_rdata)
            );
        end else begin : g_ext_dmem
            assign int_mem_rdata = 32'b0;   // unused: bus drives mem_rdata
        end
    endgenerate

    // MEM/WB register
    MEM_WB_Reg memwb_u (
        .clk(clk), .rst(rst), .stall(mem_stall),
        .alu_result_in(exmem_alu_result),
        .mem_rdata_in(mem_rdata),
        .rd_in(exmem_rd),
        .reg_write_in(exmem_reg_write),
        .mem_to_reg_in(exmem_mem_to_reg),
        .pc_plus_4_in(exmem_pc_plus4),
        .link_in(exmem_link),

        .alu_result_out(memwb_alu_result),
        .mem_rdata_out(memwb_mem_rdata),
        .rd_out(memwb_rd),
        .reg_write_out(memwb_reg_write),
        .mem_to_reg_out(memwb_mem_to_reg),
        .pc_plus_4_out(memwb_pc_plus4),
        .link_out(memwb_link)
    );

    // Hazard detection unit (load-use)
    HazardUnit hazard_u (
        .id_ex_mem_read(mem_read_ex),
        .id_ex_rd(rd_ex),
        .if_id_rs1(rs1_id),
        .if_id_rs2(rs2_id),
        .stall_if_id(stall_if_id_sig),
        .bubble_id_ex(bubble_from_hazard)
    );

    // FIX BUG-04: a taken branch/jump must kill BOTH in-flight wrong-path
    // instructions: the one entering EX (branch_taken_ex, cycle N) and the
    // one sitting in ID when the redirect fires from MEM (exmem_branch_taken,
    // cycle N+1). The original only killed the first.
    assign bubble_id_ex_final = bubble_from_hazard | branch_taken_ex | exmem_branch_taken;

    // WB data selection
    assign wb_data = (memwb_mem_to_reg) ? memwb_mem_rdata :
                     (memwb_link ? memwb_pc_plus4 : memwb_alu_result);

endmodule

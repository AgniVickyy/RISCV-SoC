#!/usr/bin/env python3
"""
Minimal RV32I assembler for the supported ISA subset of the DUT.

Supported: R-type ALU, OP-IMM, LW, SW, BEQ/BNE/BLT/BGE/BLTU/BGEU, JAL, JALR.
Pseudo-ops: nop, mv rd,rs, li rd,imm (12-bit only), j label, beqz/bnez.

Produces a Verilog $readmemh-compatible hex file (one 32-bit word per line,
word-addressed, matching InstructionMemory addr[AW+1:2] indexing).

Usage:
    from rv32i_asm import assemble
    words = assemble(source_text)        # -> list[int]
    write_hex(words, "prog.hex")

CLI:
    python3 rv32i_asm.py prog.s prog.hex
"""
import re
import sys

# ------------------------------------------------------------------ registers
_ABI = {
    "zero": 0, "ra": 1, "sp": 2, "gp": 3, "tp": 4, "t0": 5, "t1": 6, "t2": 7,
    "s0": 8, "fp": 8, "s1": 9, "a0": 10, "a1": 11, "a2": 12, "a3": 13,
    "a4": 14, "a5": 15, "a6": 16, "a7": 17, "s2": 18, "s3": 19, "s4": 20,
    "s5": 21, "s6": 22, "s7": 23, "s8": 24, "s9": 25, "s10": 26, "s11": 27,
    "t3": 28, "t4": 29, "t5": 30, "t6": 31,
}


def reg(tok):
    tok = tok.strip().lower()
    if tok.startswith("x") and tok[1:].isdigit():
        n = int(tok[1:])
        if not 0 <= n <= 31:
            raise ValueError(f"bad register {tok}")
        return n
    if tok in _ABI:
        return _ABI[tok]
    raise ValueError(f"bad register {tok!r}")


def _imm(tok, labels, pc, bits, signed=True):
    """Resolve an immediate token that may be a number or a label."""
    tok = tok.strip()
    if tok in labels:
        val = labels[tok] - pc  # PC-relative for branches/jumps
    else:
        val = int(tok, 0)
    lo = -(1 << (bits - 1)) if signed else 0
    hi = (1 << (bits - 1)) - 1 if signed else (1 << bits) - 1
    if not lo <= val <= hi:
        raise ValueError(f"immediate {val} out of {bits}-bit range at pc={pc:#x}")
    return val & ((1 << bits) - 1)

# ------------------------------------------------------------------ encoders
_R = {  # funct3, funct7
    "add": (0x0, 0x00), "sub": (0x0, 0x20), "sll": (0x1, 0x00),
    "slt": (0x2, 0x00), "sltu": (0x3, 0x00), "xor": (0x4, 0x00),
    "srl": (0x5, 0x00), "sra": (0x5, 0x20), "or": (0x6, 0x00),
    "and": (0x7, 0x00),
}
_I = {  # funct3 for OP-IMM (non-shift)
    "addi": 0x0, "slti": 0x2, "sltiu": 0x3, "xori": 0x4, "ori": 0x6, "andi": 0x7,
}
_ISH = {"slli": (0x1, 0x00), "srli": (0x5, 0x00), "srai": (0x5, 0x20)}
_B = {"beq": 0x0, "bne": 0x1, "blt": 0x4, "bge": 0x5, "bltu": 0x6, "bgeu": 0x7}


def _enc_r(f3, f7, rd, rs1, rs2):
    return (f7 << 25) | (rs2 << 20) | (rs1 << 15) | (f3 << 12) | (rd << 7) | 0x33


def _enc_i(f3, rd, rs1, imm, opcode=0x13):
    return ((imm & 0xFFF) << 20) | (rs1 << 15) | (f3 << 12) | (rd << 7) | opcode


def _enc_s(f3, rs1, rs2, imm):
    imm &= 0xFFF
    return (((imm >> 5) & 0x7F) << 25) | (rs2 << 20) | (rs1 << 15) | \
           (f3 << 12) | ((imm & 0x1F) << 7) | 0x23


def _enc_b(f3, rs1, rs2, imm):
    imm &= 0x1FFF  # 13-bit, bit0 always 0
    b12 = (imm >> 12) & 1
    b11 = (imm >> 11) & 1
    b10_5 = (imm >> 5) & 0x3F
    b4_1 = (imm >> 1) & 0xF
    return (b12 << 31) | (b10_5 << 25) | (rs2 << 20) | (rs1 << 15) | \
           (f3 << 12) | (b4_1 << 8) | (b11 << 7) | 0x63


def _enc_j(rd, imm):
    imm &= 0x1FFFFF  # 21-bit, bit0 always 0
    b20 = (imm >> 20) & 1
    b10_1 = (imm >> 1) & 0x3FF
    b11 = (imm >> 11) & 1
    b19_12 = (imm >> 12) & 0xFF
    return (b20 << 31) | (b10_1 << 21) | (b11 << 20) | (b19_12 << 12) | \
           (rd << 7) | 0x6F


_MEM_RE = re.compile(r"\s*(-?\w+)\s*\(\s*(\w+)\s*\)\s*")  # imm(rs1)


def assemble(src):
    """Two-pass assembler. Returns list of 32-bit instruction words."""
    # Pass 1: strip comments, collect labels, build instruction list.
    lines = []
    for raw in src.splitlines():
        line = raw.split("#")[0].split("//")[0].strip()
        if line:
            lines.append(line)

    labels = {}
    prog = []  # (pc, mnemonic, [operands])
    pc = 0
    for line in lines:
        # labels (possibly multiple, and possibly followed by an instruction)
        while ":" in line:
            lbl, _, rest = line.partition(":")
            lbl = lbl.strip()
            if not re.fullmatch(r"[A-Za-z_.][\w.]*", lbl):
                break
            labels[lbl] = pc
            line = rest.strip()
        if not line:
            continue
        parts = line.replace(",", " ").split()
        prog.append((pc, parts[0].lower(), parts[1:]))
        pc += 4

    # Pass 2: encode.
    words = []
    for pc, m, ops in prog:
        w = _encode_one(pc, m, ops, labels)
        words.extend(w if isinstance(w, list) else [w])
    return words


def _encode_one(pc, m, ops, labels):
    if m == "nop":
        return _enc_i(0x0, 0, 0, 0)                       # addi x0,x0,0
    if m == "mv":
        return _enc_i(0x0, reg(ops[0]), reg(ops[1]), 0)   # addi rd,rs,0
    if m == "li":
        return _enc_i(0x0, reg(ops[0]), 0, _imm(ops[1], labels, pc, 12))
    if m == "j":
        return _enc_j(0, _imm(ops[0], labels, pc, 21))
    if m == "jr":
        return _enc_i(0x0, 0, reg(ops[0]), 0, opcode=0x67)
    if m == "beqz":
        return _enc_b(_B["beq"], reg(ops[0]), 0, _imm(ops[1], labels, pc, 13))
    if m == "bnez":
        return _enc_b(_B["bne"], reg(ops[0]), 0, _imm(ops[1], labels, pc, 13))

    if m in _R:
        f3, f7 = _R[m]
        return _enc_r(f3, f7, reg(ops[0]), reg(ops[1]), reg(ops[2]))
    if m in _I:
        return _enc_i(_I[m], reg(ops[0]), reg(ops[1]), _imm(ops[2], labels, pc, 12))
    if m in _ISH:
        f3, f7 = _ISH[m]
        sh = int(ops[2], 0) & 0x1F
        return _enc_i(f3, reg(ops[0]), reg(ops[1]), (f7 << 5) | sh)
    if m == "lw":
        mm = _MEM_RE.fullmatch(ops[1])
        imm = _imm(mm.group(1), labels, pc, 12)
        return _enc_i(0x2, reg(ops[0]), reg(mm.group(2)), imm, opcode=0x03)
    if m == "sw":
        mm = _MEM_RE.fullmatch(ops[1])
        imm = _imm(mm.group(1), labels, pc, 12)
        return _enc_s(0x2, reg(mm.group(2)), reg(ops[0]), imm)
    if m in _B:
        return _enc_b(_B[m], reg(ops[0]), reg(ops[1]), _imm(ops[2], labels, pc, 13))
    if m == "jal":
        if len(ops) == 1:                                 # jal label  -> rd=ra
            return _enc_j(1, _imm(ops[0], labels, pc, 21))
        return _enc_j(reg(ops[0]), _imm(ops[1], labels, pc, 21))
    if m == "jalr":
        if len(ops) == 1:                                 # jalr rs1
            return _enc_i(0x0, 1, reg(ops[0]), 0, opcode=0x67)
        # jalr rd, imm(rs1)  OR  jalr rd, rs1, imm
        mm = _MEM_RE.fullmatch(ops[1])
        if mm:
            return _enc_i(0x0, reg(ops[0]), reg(mm.group(2)),
                          _imm(mm.group(1), labels, pc, 12), opcode=0x67)
        return _enc_i(0x0, reg(ops[0]), reg(ops[1]),
                      _imm(ops[2], labels, pc, 12), opcode=0x67)

    raise ValueError(f"unknown mnemonic {m!r} at pc={pc:#x}")


def write_hex(words, path):
    with open(path, "w") as f:
        for w in words:
            f.write(f"{w & 0xFFFFFFFF:08x}\n")


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit("usage: rv32i_asm.py in.s out.hex")
    with open(sys.argv[1]) as f:
        words = assemble(f.read())
    write_hex(words, sys.argv[2])
    print(f"[asm] {len(words)} instructions -> {sys.argv[2]}")

#!/usr/bin/env python3
"""
RV32I Instruction Set Simulator (golden reference model).

Models ONLY architectural behaviour of the DUT's supported subset, matching
the DUT memory geometry:
  - Instruction/Data memory are 256 x 32-bit words (AW=8), word-addressed via
    address bits [9:2]  (i.e. index = (addr >> 2) & 0xFF), so accesses wrap.
  - x0 is hard-wired to zero.
  - Reset clears all registers and data memory to 0.

The ISS is pipeline-agnostic: it executes in program order and reports the
final architectural state plus a per-instruction commit trace. The scoreboard
compares the DUT's *final* architectural state (regfile + dmem) against this,
which is robust to the DUT's multi-stage commit latency.

Unsupported opcodes (LUI, AUIPC, sub-word LD/ST, FENCE, CSR, ECALL) execute as
NOP, mirroring the DUT's control-unit default.
"""
from dataclasses import dataclass, field

MEM_WORDS = 256
IDX = MEM_WORDS - 1          # (addr >> 2) & 0xFF
MASK32 = 0xFFFFFFFF


def _u32(x):
    return x & MASK32


def _s32(x):
    x &= MASK32
    return x - (1 << 32) if x & 0x80000000 else x


def _sext(val, bits):
    m = 1 << (bits - 1)
    return (val & ((1 << bits) - 1) ^ m) - m


@dataclass
class Commit:
    pc: int
    instr: int
    rd: int = 0          # 0 => no register write
    wdata: int = 0
    mem_addr: int = None  # set on store
    mem_data: int = None


@dataclass
class ISSResult:
    regs: list                       # final x0..x31
    dmem: dict = field(default_factory=dict)   # word_index -> value (writes only)
    trace: list = field(default_factory=list)  # list[Commit]
    retired: int = 0


def run(words, max_instr=200, start_pc=0):
    """Execute `words` (list of 32-bit ints). Returns ISSResult."""
    regs = [0] * 32
    dmem = [0] * MEM_WORDS
    dmem_writes = {}
    imem = [0x00000013] * MEM_WORDS      # NOP-fill, like the DUT
    for i, w in enumerate(words):
        if i < MEM_WORDS:
            imem[i] = _u32(w)

    trace = []
    pc = start_pc
    retired = 0
    while retired < max_instr:
        instr = imem[(pc >> 2) & IDX]
        c = Commit(pc=pc, instr=instr)
        npc = _u32(pc + 4)

        opcode = instr & 0x7F
        rd = (instr >> 7) & 0x1F
        f3 = (instr >> 12) & 0x7
        rs1 = (instr >> 15) & 0x1F
        rs2 = (instr >> 20) & 0x1F
        f7 = (instr >> 25) & 0x7F
        a = regs[rs1]
        b = regs[rs2]

        imm_i = _sext(instr >> 20, 12)
        imm_s = _sext(((instr >> 25) << 5) | ((instr >> 7) & 0x1F), 12)
        imm_b = _sext(((instr >> 31) << 12) | (((instr >> 7) & 1) << 11) |
                      (((instr >> 25) & 0x3F) << 5) | (((instr >> 8) & 0xF) << 1), 13)
        imm_j = _sext(((instr >> 31) << 20) | (((instr >> 12) & 0xFF) << 12) |
                      (((instr >> 20) & 1) << 11) | (((instr >> 21) & 0x3FF) << 1), 21)

        def wr(val):
            c.rd = rd
            c.wdata = _u32(val)
            if rd != 0:
                regs[rd] = _u32(val)

        if opcode == 0x33:                         # R-type
            if f3 == 0x0:
                wr(a - b if f7 == 0x20 else a + b)
            elif f3 == 0x1:
                wr(a << (b & 0x1F))
            elif f3 == 0x2:
                wr(1 if _s32(a) < _s32(b) else 0)
            elif f3 == 0x3:
                wr(1 if _u32(a) < _u32(b) else 0)
            elif f3 == 0x4:
                wr(a ^ b)
            elif f3 == 0x5:
                wr(_u32(a) >> (b & 0x1F) if f7 != 0x20
                   else _u32(_s32(a) >> (b & 0x1F)))
            elif f3 == 0x6:
                wr(a | b)
            elif f3 == 0x7:
                wr(a & b)
        elif opcode == 0x13:                       # OP-IMM
            sh = imm_i & 0x1F
            if f3 == 0x0:
                wr(a + imm_i)
            elif f3 == 0x1:
                wr(a << sh)
            elif f3 == 0x2:
                wr(1 if _s32(a) < imm_i else 0)
            elif f3 == 0x3:
                wr(1 if _u32(a) < _u32(imm_i) else 0)
            elif f3 == 0x4:
                wr(a ^ imm_i)
            elif f3 == 0x5:
                wr(_u32(a) >> sh if (f7 != 0x20)
                   else _u32(_s32(a) >> sh))
            elif f3 == 0x6:
                wr(a | imm_i)
            elif f3 == 0x7:
                wr(a & imm_i)
        elif opcode == 0x03:                       # LOAD (lw)
            addr = _u32(a + imm_i)
            wr(dmem[(addr >> 2) & IDX])
        elif opcode == 0x23:                       # STORE (sw)
            addr = _u32(a + imm_s)
            idx = (addr >> 2) & IDX
            dmem[idx] = _u32(b)
            dmem_writes[idx] = _u32(b)
            c.mem_addr = addr
            c.mem_data = _u32(b)
        elif opcode == 0x63:                       # BRANCH
            take = {
                0x0: a == b,
                0x1: a != b,
                0x4: _s32(a) < _s32(b),
                0x5: _s32(a) >= _s32(b),
                0x6: _u32(a) < _u32(b),
                0x7: _u32(a) >= _u32(b),
            }.get(f3, False)
            if take:
                npc = _u32(pc + imm_b)
        elif opcode == 0x6F:                       # JAL
            wr(pc + 4)
            npc = _u32(pc + imm_j)
        elif opcode == 0x67:                       # JALR
            target = _u32(a + imm_i) & 0xFFFFFFFE
            wr(pc + 4)
            npc = target
        # else: unsupported -> NOP (no state change)

        regs[0] = 0
        trace.append(c)
        retired += 1
        pc = npc

    return ISSResult(regs=regs, dmem=dmem_writes, trace=trace, retired=retired)


if __name__ == "__main__":
    import sys
    from rv32i_asm import assemble
    with open(sys.argv[1]) as f:
        words = assemble(f.read())
    n = int(sys.argv[2]) if len(sys.argv) > 2 else 100
    res = run(words, max_instr=n)
    print(f"[iss] retired {res.retired} instructions")
    for i in range(0, 32, 4):
        print("  " + "  ".join(f"x{j:<2}={res.regs[j]:#010x}" for j in range(i, i + 4)))
    if res.dmem:
        print("  dmem writes:", {f"[{k}]": hex(v) for k, v in sorted(res.dmem.items())})

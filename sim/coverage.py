#!/usr/bin/env python3
"""
Functional coverage database: defines the coverage plan, merges per-run
"COV <bin> <count>" files produced by tb_cov, and reports closure.

The coverage plan (COVER_PLAN) is the single source of truth for what "100%"
means; it mirrors the covergroup/coverpoint model in the verification plan.

Usage (library):
    db = CoverageDB(); db.merge_file("run.cov"); db.report()
"""
import os
import sys

# ----- coverage plan: every bin that must be hit for 100% closure -----------
COVER_PLAN = {
    "instruction_type": [
        "itype.R", "itype.IMM", "itype.LOAD", "itype.STORE",
        "itype.BRANCH", "itype.JAL", "itype.JALR",
    ],
    "alu_op": [
        "alu.ADD", "alu.SUB", "alu.AND", "alu.OR", "alu.XOR",
        "alu.SLL", "alu.SRL", "alu.SRA", "alu.SLT", "alu.SLTU",
    ],
    "branch_outcome": [
        "branch.BEQ.taken", "branch.BEQ.ntaken",
        "branch.BNE.taken", "branch.BNE.ntaken",
        "branch.BLT.taken", "branch.BLT.ntaken",
        "branch.BGE.taken", "branch.BGE.ntaken",
        "branch.BLTU.taken", "branch.BLTU.ntaken",
        "branch.BGEU.taken", "branch.BGEU.ntaken",
    ],
    "forwarding": [
        "fwdA.none", "fwdA.mem", "fwdA.wb",
        "fwdB.none", "fwdB.mem", "fwdB.wb",
    ],
    "hazard": [
        "hazard.load_use_stall", "hazard.pipeline_flush",
    ],
}

GREEN, RED, YEL, BOLD, RST = "\033[32m", "\033[31m", "\033[33m", "\033[1m", "\033[0m"


class CoverageDB:
    def __init__(self):
        self.counts = {b: 0 for grp in COVER_PLAN.values() for b in grp}

    def merge_file(self, path):
        with open(path) as f:
            for line in f:
                p = line.split()
                if len(p) == 3 and p[0] == "COV":
                    if p[1] in self.counts:
                        self.counts[p[1]] += int(p[2])

    def merge_dir(self, d):
        for fn in sorted(os.listdir(d)):
            if fn.endswith(".cov"):
                self.merge_file(os.path.join(d, fn))

    def report(self, verbose=True):
        total = hit = 0
        lines = []
        for grp, bins in COVER_PLAN.items():
            g_hit = sum(1 for b in bins if self.counts[b] > 0)
            total += len(bins)
            hit += g_hit
            pct = 100.0 * g_hit / len(bins)
            col = GREEN if g_hit == len(bins) else (YEL if g_hit else RED)
            lines.append(f"  {col}{grp:<18} {g_hit:>2}/{len(bins):<2} "
                         f"({pct:5.1f}%){RST}")
            if verbose:
                for b in bins:
                    c = self.counts[b]
                    mark = f"{GREEN}HIT {RST}" if c else f"{RED}MISS{RST}"
                    lines.append(f"      {mark} {b:<26} x{c}")
        pct = 100.0 * hit / total
        print(f"{BOLD}=== Functional Coverage Report ==={RST}")
        print("\n".join(lines))
        col = GREEN if hit == total else YEL
        print(f"{BOLD}{col}  OVERALL: {hit}/{total} bins ({pct:.1f}%){RST}")
        return hit, total

    def holes(self):
        return [b for b, c in self.counts.items() if c == 0]


if __name__ == "__main__":
    db = CoverageDB()
    for arg in sys.argv[1:]:
        if os.path.isdir(arg):
            db.merge_dir(arg)
        else:
            db.merge_file(arg)
    hit, total = db.report()
    sys.exit(0 if hit == total else 2)

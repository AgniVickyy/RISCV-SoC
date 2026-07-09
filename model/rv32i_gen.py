#!/usr/bin/env python3
"""
Constrained-random RV32I program generator (riscv-dv-style, in Python).

Since open-source simulators don't support SystemVerilog `rand`/`constraint`,
the randomization + constraint solving lives here. Each generated program is
LEGAL by construction so the ISS golden model is always a valid reference:

Constraints enforced:
  * Only the DUT-supported opcode subset is emitted.
  * Control-flow targets are word-aligned and stay inside the program body,
    and the program always ends in a self-spin, so execution is bounded and
    settles to a stable final state (robust final-state scoreboarding).
  * Loads/stores use base x0 + small aligned offset -> addresses stay in a
    small window (hits load-after-store correlation and load-use hazards).
  * Operand registers are biased toward recently-written destinations to
    manufacture RAW hazards (forwarding + load-use stalls).
  * Shift amounts and immediates are range-legal.

Knobs (weights) let coverage-closure add targeted seeds.
"""
import random

RTYPE = ["add", "sub", "and", "or", "xor", "sll", "srl", "sra", "slt", "sltu"]
ITYPE = ["addi", "andi", "ori", "xori", "slti", "sltiu"]
SHIFT = ["slli", "srli", "srai"]
BRANCH = ["beq", "bne", "blt", "bge", "bltu", "bgeu"]

DEFAULT_WEIGHTS = {
    "rtype": 30, "itype": 20, "shift": 8,
    "load": 10, "store": 10, "branch": 15, "jal": 5, "jalr": 2,
}


class Generator:
    def __init__(self, seed=0, n=48, weights=None, hazard_bias=0.7):
        self.rng = random.Random(seed)
        self.n = n
        self.w = dict(DEFAULT_WEIGHTS)
        if weights:
            self.w.update(weights)
        self.hazard_bias = hazard_bias
        self.recent = []            # recently-written destination registers

    # ---- register selection -------------------------------------------
    def _src(self):
        """Pick a source register, biased toward recent writes (RAW hazards)."""
        if self.recent and self.rng.random() < self.hazard_bias:
            return self.rng.choice(self.recent[-3:])
        return self.rng.randint(0, 31)

    def _dst(self):
        r = self.rng.randint(0, 31)          # x0 allowed: exercises x0 drop
        self.recent.append(r)
        if len(self.recent) > 6:
            self.recent.pop(0)
        return r

    def _simm12(self):
        return self.rng.randint(-2048, 2047)

    def _mem_off(self):
        return self.rng.randrange(0, 64, 4)   # aligned, base x0 -> addr in [0,60]

    # ---- program body -------------------------------------------------
    def generate(self):
        """Return assembly source text with labels L0..Ln."""
        lines = []
        kinds = list(self.w.keys())
        wts = [self.w[k] for k in kinds]
        for i in range(self.n):
            kind = self.rng.choices(kinds, weights=wts)[0]
            lines.append(f"L{i}: " + self._emit(i, kind))
        # terminating self-spin
        lines.append(f"L{self.n}: beq x0, x0, L{self.n}")
        return "\n".join(lines) + "\n"

    def _fwd_target(self, i):
        """A word-aligned forward target label strictly after i, within body."""
        hi = self.n
        return f"L{self.rng.randint(i + 1, hi)}"

    def _emit(self, i, kind):
        if kind == "rtype":
            return f"{self.rng.choice(RTYPE)} x{self._dst()}, x{self._src()}, x{self._src()}"
        if kind == "itype":
            return f"{self.rng.choice(ITYPE)} x{self._dst()}, x{self._src()}, {self._simm12()}"
        if kind == "shift":
            return f"{self.rng.choice(SHIFT)} x{self._dst()}, x{self._src()}, {self.rng.randint(0,31)}"
        if kind == "load":
            return f"lw x{self._dst()}, {self._mem_off()}(x0)"
        if kind == "store":
            return f"sw x{self._src()}, {self._mem_off()}(x0)"
        if kind == "branch":
            op = self.rng.choice(BRANCH)
            return f"{op} x{self._src()}, x{self._src()}, {self._fwd_target(i)}"
        if kind == "jal":
            return f"jal x{self._dst()}, {self._fwd_target(i)}"
        if kind == "jalr":
            # jalr rd, (4*t)(x0): word-aligned absolute forward target
            t = self.rng.randint(i + 1, self.n)
            return f"jalr x{self._dst()}, {4 * t}(x0)"
        return "nop"


def generate(seed=0, n=48, weights=None, hazard_bias=0.7):
    return Generator(seed, n, weights, hazard_bias).generate()


if __name__ == "__main__":
    import sys
    seed = int(sys.argv[1]) if len(sys.argv) > 1 else 0
    print(generate(seed))

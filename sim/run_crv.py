#!/usr/bin/env python3
"""
Constrained-Random Verification driver + scoreboard.

For each random seed:
  1. Generate a legal random RV32I program (model/rv32i_gen.py).
  2. Run the ISS golden model -> reference commit trace + final state.
  3. Run the DUT (tb_trace) -> DUT commit stream + final state.
  4. SCOREBOARD: compare the DUT commit stream instruction-by-instruction to
     the ISS trace, and compare final architectural state.
  5. Accumulate functional coverage (tb_cov).

Failing seeds have their program saved to tests/failing/ for debug/replay.

Usage:
    python3 sim/run_crv.py --seeds 200
    python3 sim/run_crv.py --seeds 50 --n 60 --hazard-bias 0.85
"""
import argparse
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(ROOT, "model"))

from rv32i_asm import assemble, write_hex           # noqa: E402
import rv32i_iss                                     # noqa: E402
import rv32i_gen                                     # noqa: E402
from coverage import CoverageDB                      # noqa: E402

RTL = os.path.join(ROOT, "rtl", "RV32i.v")
BUILD = os.path.join(ROOT, "sim", "build")
FAILDIR = os.path.join(ROOT, "tests", "failing")
GREEN, RED, YEL, BOLD, RST = "\033[32m", "\033[31m", "\033[33m", "\033[1m", "\033[0m"


def compile_tb(tb_name, src):
    out = os.path.join(BUILD, tb_name + ".vvp")
    r = subprocess.run(["iverilog", "-g2012", "-o", out, "-s", tb_name,
                        os.path.join(ROOT, "tb", src), RTL],
                       capture_output=True, text=True)
    if r.returncode:
        sys.exit(f"compile {src} failed:\n{r.stdout}{r.stderr}")
    return out


def dut_run(vvp, hexfile, cycles, trace, dump):
    subprocess.run(["vvp", vvp, f"+imem={hexfile}", f"+cycles={cycles}",
                    f"+trace={trace}", f"+dump={dump}"],
                   capture_output=True, text=True, check=True)
    commits = []
    for line in open(trace):
        m = re.match(r"COMMIT (\d+) ([0-9a-fA-F]+)", line)
        if m:
            commits.append((int(m.group(1)), int(m.group(2), 16)))
    regs = [0] * 32
    dmem = {}
    for line in open(dump):
        m = re.match(r"x(\d+)\s+([0-9a-fA-F]+)", line)
        if m:
            regs[int(m.group(1))] = int(m.group(2), 16)
        m = re.match(r"m(\d+)\s+([0-9a-fA-F]+)", line)
        if m:
            dmem[int(m.group(1))] = int(m.group(2), 16)
    return commits, regs, dmem


def scoreboard(iss, commits, regs, dmem):
    """Return (ok, message). Compares commit stream, then final state."""
    exp = [(c.rd, c.wdata) for c in iss.trace if c.rd != 0]
    # commit-stream comparison
    n = min(len(exp), len(commits))
    for k in range(n):
        if exp[k] != commits[k]:
            return False, (f"commit #{k} mismatch: "
                           f"ISS x{exp[k][0]}={exp[k][1]:#010x} vs "
                           f"DUT x{commits[k][0]}={commits[k][1]:#010x}")
    if len(exp) != len(commits):
        return False, (f"commit count mismatch: ISS={len(exp)} DUT={len(commits)}"
                       f" (first extra at #{n})")
    # final-state comparison
    for i in range(32):
        if iss.regs[i] != regs[i]:
            return False, f"final x{i}: ISS={iss.regs[i]:#010x} DUT={regs[i]:#010x}"
    keys = set(iss.dmem) | {k for k, v in dmem.items() if v}
    for k in sorted(keys):
        if iss.dmem.get(k, 0) != dmem.get(k, 0):
            return False, (f"final mem[{k}]: ISS={iss.dmem.get(k,0):#010x} "
                           f"DUT={dmem.get(k,0):#010x}")
    return True, f"{len(commits)} commits matched"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--seeds", type=int, default=100)
    ap.add_argument("--start", type=int, default=0)
    ap.add_argument("--n", type=int, default=48, help="instructions per program")
    ap.add_argument("--hazard-bias", type=float, default=0.7)
    ap.add_argument("--verbose-cov", action="store_true")
    args = ap.parse_args()

    os.makedirs(BUILD, exist_ok=True)
    os.makedirs(FAILDIR, exist_ok=True)
    covdir = os.path.join(BUILD, "crv_cov")
    os.makedirs(covdir, exist_ok=True)
    for f in os.listdir(covdir):
        os.remove(os.path.join(covdir, f))

    tb_trace = compile_tb("tb_trace", "tb_trace.sv")
    tb_cov = compile_tb("tb_cov", "tb_cov.sv")
    cycles = args.n * 6 + 60
    db = CoverageDB()

    print(f"{BOLD}=== CRV: {args.seeds} random seeds "
          f"(n={args.n}, hazard_bias={args.hazard_bias}) ==={RST}")
    passed, failed = 0, []
    for s in range(args.start, args.start + args.seeds):
        src = rv32i_gen.generate(seed=s, n=args.n, hazard_bias=args.hazard_bias)
        words = assemble(src)
        hexfile = os.path.join(BUILD, "crv.hex")
        write_hex(words, hexfile)
        iss = rv32i_iss.run(words, max_instr=args.n * 2 + 10)

        trace = os.path.join(BUILD, "crv.trace")
        dump = os.path.join(BUILD, "crv.dump")
        commits, regs, dmem = dut_run(tb_trace, hexfile, cycles, trace, dump)
        ok, msg = scoreboard(iss, commits, regs, dmem)

        covf = os.path.join(covdir, f"seed{s}.cov")
        subprocess.run(["vvp", tb_cov,
                        f"+imem={hexfile}", f"+cycles={cycles}", f"+cov={covf}"],
                       capture_output=True, text=True, check=True)
        db.merge_file(covf)

        if ok:
            passed += 1
        else:
            failed.append(s)
            fp = os.path.join(FAILDIR, f"seed{s}.s")
            with open(fp, "w") as fh:
                fh.write(f"# CRV failing seed {s}: {msg}\n" + src)
            print(f"{RED}[FAIL]{RST} seed {s}: {msg}  (saved {fp})")

    print(f"\n{BOLD}=== Scoreboard: {passed}/{args.seeds} passed ==={RST}")
    if failed:
        print(RED + f"FAILING SEEDS: {failed}" + RST)
    else:
        print(GREEN + BOLD + "ALL RANDOM SEEDS PASSED (DUT == ISS)" + RST)

    print()
    db.report(verbose=args.verbose_cov)
    holes = db.holes()
    if holes:
        print(YEL + f"[cov] {len(holes)} open bins: {holes}" + RST)
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()

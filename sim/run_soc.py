#!/usr/bin/env python3
"""
SoC-level co-simulation: run programs on soc_top (core + AXI-Lite bus + RAM +
peripherals) and scoreboard the commit stream + final state against the ISS.

Because every data access now traverses real AXI-Lite handshakes (and optional
wait states), this proves the memory-stall integration: identical architectural
results to the pipeline-level model, over more cycles.

Usage:
    python3 sim/run_soc.py                 # directed + 50 CRV seeds, WAIT=0
    python3 sim/run_soc.py --wait 3        # inject 3 memory wait states
    python3 sim/run_soc.py --seeds 100
"""
import argparse
import glob
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(ROOT, "model"))

from rv32i_asm import assemble, write_hex           # noqa: E402
import rv32i_iss                                     # noqa: E402
import rv32i_gen                                     # noqa: E402
from run_crv import scoreboard                       # noqa: E402  (reuse)

RTL = [os.path.join(ROOT, "rtl", f) for f in
       ("RV32i.v", "axil_bus.v", "axil_periph.v", "soc_top.v")]
TB = os.path.join(ROOT, "tb", "tb_soc.sv")
BUILD = os.path.join(ROOT, "sim", "build")
GREEN, RED, BOLD, RST = "\033[32m", "\033[31m", "\033[1m", "\033[0m"


def compile_soc(wait):
    os.makedirs(BUILD, exist_ok=True)
    out = os.path.join(BUILD, "tb_soc.vvp")
    cmd = ["iverilog", "-g2012", "-o", out, "-s", "tb_soc",
           f"-DRAM_WAIT={wait}", TB] + RTL
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode:
        sys.exit("iverilog tb_soc failed:\n" + r.stdout + r.stderr)
    return out


def run_soc(vvp, hexfile, cycles):
    trace = os.path.join(BUILD, "soc.trace")
    dump = os.path.join(BUILD, "soc.dump")
    subprocess.run(["vvp", vvp, f"+imem={hexfile}", f"+cycles={cycles}",
                    f"+trace={trace}", f"+dump={dump}"],
                   capture_output=True, text=True, check=True)
    import re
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


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--seeds", type=int, default=50)
    ap.add_argument("--n", type=int, default=40)
    ap.add_argument("--wait", type=int, default=0, help="RAM wait states")
    args = ap.parse_args()

    vvp = compile_soc(args.wait)
    # extra cycles to absorb bus latency + wait states
    per_access = 3 + args.wait
    passed, failed = 0, []

    print(f"{BOLD}=== SoC co-sim (RAM_WAIT={args.wait}) ==={RST}")

    # directed RAM-only tests
    directed = sorted(glob.glob(os.path.join(ROOT, "tests", "directed", "*.s")))
    directed += [os.path.join(ROOT, "tests", "smoke.s")]
    for src in directed:
        name = os.path.basename(src)
        words = assemble(open(src).read())
        h = os.path.join(BUILD, name + ".hex")
        write_hex(words, h)
        iss = rv32i_iss.run(words, max_instr=300)
        cyc = 300 * per_access + 100
        commits, regs, dmem = run_soc(vvp, h, cyc)
        ok, msg = scoreboard(iss, commits, regs, dmem)
        print(f"{GREEN+'[PASS]'+RST if ok else RED+'[FAIL]'+RST} {name}: {msg}")
        passed += ok
        if not ok:
            failed.append(name)

    # constrained-random
    for s in range(args.seeds):
        src = rv32i_gen.generate(seed=s, n=args.n)
        words = assemble(src)
        h = os.path.join(BUILD, "soc_crv.hex")
        write_hex(words, h)
        iss = rv32i_iss.run(words, max_instr=args.n * 2 + 10)
        cyc = args.n * per_access + 80
        commits, regs, dmem = run_soc(vvp, h, cyc)
        ok, msg = scoreboard(iss, commits, regs, dmem)
        if ok:
            passed += 1
        else:
            failed.append(f"seed{s}")
            print(f"{RED}[FAIL]{RST} seed {s}: {msg}")

    total = len(directed) + args.seeds
    print(f"\n{BOLD}=== SoC scoreboard: {passed}/{total} passed ==={RST}")
    if failed:
        print(RED + "FAILED: " + ", ".join(failed) + RST)
        sys.exit(1)
    print(GREEN + BOLD + f"ALL SoC TESTS PASSED (soc_top == ISS, WAIT={args.wait})" + RST)


if __name__ == "__main__":
    main()

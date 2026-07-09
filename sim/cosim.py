#!/usr/bin/env python3
"""
Co-simulation driver / scoreboard.

Flow:
  1. Assemble a .s program to a .hex.
  2. Run the Python ISS golden model -> expected final regfile + dmem.
  3. Compile + run the DUT (iverilog) with tb_dump -> actual final state.
  4. Compare. Print a PASS/FAIL scoreboard report.

This is the reference-model + scoreboard core reused by every later phase.

Usage:
    python3 sim/cosim.py tests/smoke.s              # single test
    python3 sim/cosim.py --hex prog.hex --cycles 800
"""
import argparse
import os
import re
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, os.path.join(ROOT, "model"))

from rv32i_asm import assemble, write_hex          # noqa: E402
import rv32i_iss                                    # noqa: E402

RTL = os.path.join(ROOT, "rtl", "RV32i.v")
TB = os.path.join(ROOT, "tb", "tb_dump.sv")
BUILD = os.path.join(ROOT, "sim", "build")
GREEN, RED, BOLD, RST = "\033[32m", "\033[31m", "\033[1m", "\033[0m"


def compile_dut():
    os.makedirs(BUILD, exist_ok=True)
    out = os.path.join(BUILD, "tb_dump.vvp")
    cmd = ["iverilog", "-g2012", "-o", out, "-s", "tb_dump", TB, RTL]
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode != 0:
        print(RED + "iverilog compile failed:" + RST)
        print(r.stdout + r.stderr)
        sys.exit(1)
    return out


def run_dut(vvp, hexfile, cycles):
    dump = os.path.join(BUILD, "state.txt")
    cmd = ["vvp", vvp, f"+imem={hexfile}", f"+cycles={cycles}", f"+dump={dump}"]
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode != 0:
        print(RED + "vvp run failed:" + RST)
        print(r.stdout + r.stderr)
        sys.exit(1)
    regs = [0] * 32
    dmem = {}
    with open(dump) as f:
        for line in f:
            line = line.strip()
            if line.startswith("x"):
                m = re.match(r"x(\d+)\s+([0-9a-fA-F]+)", line)
                regs[int(m.group(1))] = int(m.group(2), 16)
            elif line.startswith("m"):
                m = re.match(r"m(\d+)\s+([0-9a-fA-F]+)", line)
                dmem[int(m.group(1))] = int(m.group(2), 16)
    return regs, dmem


def compare(exp_regs, exp_dmem, act_regs, act_dmem):
    """Return list of mismatch strings (empty => match)."""
    diffs = []
    for i in range(32):
        if exp_regs[i] != act_regs[i]:
            diffs.append(f"  x{i:<2}  expected={exp_regs[i]:#010x}  got={act_regs[i]:#010x}")
    # only compare words the ISS actually wrote (dmem starts at 0)
    keys = set(exp_dmem) | {k for k, v in act_dmem.items() if v != 0}
    for k in sorted(keys):
        e = exp_dmem.get(k, 0)
        a = act_dmem.get(k, 0)
        if e != a:
            diffs.append(f"  mem[{k}]  expected={e:#010x}  got={a:#010x}")
    return diffs


def cosim(hexfile, words, cycles, name="test", max_instr=200, quiet=False):
    iss = rv32i_iss.run(words, max_instr=max_instr)
    vvp = compile_dut()
    act_regs, act_dmem = run_dut(vvp, hexfile, cycles)
    diffs = compare(iss.regs, iss.dmem, act_regs, act_dmem)
    if diffs:
        print(f"{RED}{BOLD}[FAIL]{RST} {name}: {len(diffs)} mismatch(es)")
        for d in diffs:
            print(RED + d + RST)
    elif not quiet:
        print(f"{GREEN}{BOLD}[PASS]{RST} {name}: DUT == ISS "
              f"({iss.retired} instrs, {cycles} cycles)")
    return not diffs


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("src", nargs="?", help=".s assembly source")
    ap.add_argument("--hex", help="pre-assembled hex (skip assembler)")
    ap.add_argument("--cycles", type=int, default=500)
    ap.add_argument("--max-instr", type=int, default=200)
    args = ap.parse_args()

    if args.src:
        with open(args.src) as f:
            words = assemble(f.read())
        hexfile = os.path.join(BUILD, os.path.basename(args.src) + ".hex")
        os.makedirs(BUILD, exist_ok=True)
        write_hex(words, hexfile)
        name = os.path.basename(args.src)
    elif args.hex:
        hexfile = args.hex
        words = [int(l.strip(), 16) for l in open(hexfile) if l.strip()]
        name = os.path.basename(hexfile)
    else:
        ap.error("provide a .s source or --hex file")

    ok = cosim(hexfile, words, args.cycles, name=name, max_instr=args.max_instr)
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""
Self-checking peripheral regression. Each SoC peripheral test drives its
peripheral through memory-mapped software; this runner assembles it, runs it on
soc_top via tb_periph, and checks the observable results (RAM words written by
the CPU, GPIO output pins, timer IRQ) against the expected outcome.

Usage:  python3 sim/run_periph.py
"""
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, os.path.join(ROOT, "model"))
from rv32i_asm import assemble, write_hex           # noqa: E402

RTL = [os.path.join(ROOT, "rtl", f) for f in
       ("RV32i.v", "axil_bus.v", "axil_periph.v", "soc_top.v")]
TB = os.path.join(ROOT, "tb", "tb_periph.sv")
BUILD = os.path.join(ROOT, "sim", "build")
GREEN, RED, BOLD, RST = "\033[32m", "\033[31m", "\033[1m", "\033[0m"

# test -> (source, gpio_in, cycles, expected-checks dict)
#   mem[i] compares a RAM word the program wrote; keys gpio_out / irq_seen too.
TESTS = [
    ("gpio",  dict(gpioin=0x000000A5, cycles=300,
                   expect={"m0": 0xA5, "m1": 0x5A, "gpio_out": 0x5A})),
    ("timer", dict(gpioin=0, cycles=400,
                   expect={"m0": 0x1, "irq_seen": 1})),
    ("uart",  dict(gpioin=0, cycles=2500,
                   expect={"m0": 0x41})),
    ("spi",   dict(gpioin=0, cycles=600,
                   expect={"m0": 0xB7})),
]


def compile_tb():
    os.makedirs(BUILD, exist_ok=True)
    out = os.path.join(BUILD, "tb_periph.vvp")
    r = subprocess.run(["iverilog", "-g2012", "-o", out, "-s", "tb_periph", TB] + RTL,
                       capture_output=True, text=True)
    if r.returncode:
        sys.exit("iverilog tb_periph failed:\n" + r.stdout + r.stderr)
    return out


def run(vvp, hexfile, gpioin, cycles):
    dump = os.path.join(BUILD, "periph.dump")
    subprocess.run(["vvp", vvp, f"+imem={hexfile}", f"+cycles={cycles}",
                    f"+gpioin={gpioin:08x}", f"+dump={dump}"],
                   capture_output=True, text=True, check=True)
    vals = {}
    for line in open(dump):
        p = line.split()
        if len(p) == 2:
            try:
                vals[p[0]] = int(p[1], 16)
            except ValueError:
                vals[p[0]] = int(p[1])
    return vals


def main():
    vvp = compile_tb()
    print(f"{BOLD}=== SoC peripheral self-checking tests ==={RST}")
    passed, failed = 0, []
    for name, cfg in TESTS:
        src = os.path.join(ROOT, "tests", "soc", f"{name}_test.s")
        words = assemble(open(src).read())
        h = os.path.join(BUILD, f"{name}_test.hex")
        write_hex(words, h)
        vals = run(vvp, h, cfg["gpioin"], cfg["cycles"])
        diffs = []
        for k, exp in cfg["expect"].items():
            got = vals.get(k, 0)
            if got != exp:
                diffs.append(f"{k}: expected {exp:#x} got {got:#x}")
        if diffs:
            failed.append(name)
            print(f"{RED}[FAIL]{RST} {name}_test: " + "; ".join(diffs))
        else:
            chk = ", ".join(f"{k}={v:#x}" for k, v in cfg["expect"].items())
            print(f"{GREEN}[PASS]{RST} {name}_test: {chk}")
            passed += 1

    print(f"\n{BOLD}=== Peripherals: {passed}/{len(TESTS)} passed ==={RST}")
    if failed:
        print(RED + "FAILED: " + ", ".join(failed) + RST)
        sys.exit(1)
    print(GREEN + BOLD + "ALL PERIPHERAL TESTS PASSED" + RST)


if __name__ == "__main__":
    main()

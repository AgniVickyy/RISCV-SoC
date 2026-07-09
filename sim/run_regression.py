#!/usr/bin/env python3
"""
Directed regression runner: assemble + co-simulate every tests/directed/*.s
against the ISS, print a per-test PASS/FAIL table and a summary.

Usage:  python3 sim/run_regression.py [--cycles N]
Exit code is non-zero if any test fails (CI-friendly).
"""
import argparse
import glob
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(ROOT, "model"))

import cosim                                         # noqa: E402
from rv32i_asm import assemble, write_hex           # noqa: E402

GREEN, RED, BOLD, RST = "\033[32m", "\033[31m", "\033[1m", "\033[0m"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--cycles", type=int, default=400)
    ap.add_argument("--dir", default=os.path.join(ROOT, "tests", "directed"))
    args = ap.parse_args()

    build = os.path.join(ROOT, "sim", "build")
    os.makedirs(build, exist_ok=True)
    cosim.compile_dut()   # compile once, reused

    srcs = sorted(glob.glob(os.path.join(args.dir, "*.s")))
    if not srcs:
        sys.exit(f"no tests in {args.dir}")

    print(f"{BOLD}=== Directed regression ({len(srcs)} tests) ==={RST}")
    passed = 0
    failed = []
    for src in srcs:
        name = os.path.basename(src)
        with open(src) as f:
            words = assemble(f.read())
        hexfile = os.path.join(build, name + ".hex")
        write_hex(words, hexfile)
        ok = cosim.cosim(hexfile, words, args.cycles, name=name, max_instr=300)
        if ok:
            passed += 1
        else:
            failed.append(name)

    print(f"\n{BOLD}=== Summary: {passed}/{len(srcs)} passed ==={RST}")
    if failed:
        print(RED + "FAILED: " + ", ".join(failed) + RST)
        sys.exit(1)
    print(GREEN + BOLD + "ALL DIRECTED TESTS PASSED" + RST)


if __name__ == "__main__":
    main()

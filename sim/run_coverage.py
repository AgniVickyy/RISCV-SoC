#!/usr/bin/env python3
"""
Run the coverage harness (tb_cov) over a set of programs, merge the results,
and print a functional-coverage report.

Usage:
    python3 sim/run_coverage.py                      # directed tests
    python3 sim/run_coverage.py --dir tests/random   # any dir of .s
    python3 sim/run_coverage.py --hexdir sim/build/rand  # dir of .hex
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
from coverage import CoverageDB                      # noqa: E402

RTL = os.path.join(ROOT, "rtl", "RV32i.v")
TB = os.path.join(ROOT, "tb", "tb_cov.sv")
BUILD = os.path.join(ROOT, "sim", "build")
COVDIR = os.path.join(BUILD, "cov")


def compile_cov():
    os.makedirs(BUILD, exist_ok=True)
    out = os.path.join(BUILD, "tb_cov.vvp")
    r = subprocess.run(["iverilog", "-g2012", "-o", out, "-s", "tb_cov", TB, RTL],
                       capture_output=True, text=True)
    if r.returncode:
        sys.exit("iverilog tb_cov compile failed:\n" + r.stdout + r.stderr)
    return out


def run_one(vvp, hexfile, covfile, cycles):
    subprocess.run(["vvp", vvp, f"+imem={hexfile}", f"+cycles={cycles}",
                    f"+cov={covfile}"], capture_output=True, text=True, check=True)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--dir", default=os.path.join(ROOT, "tests", "directed"))
    ap.add_argument("--hexdir", help="use pre-built .hex files instead of .s")
    ap.add_argument("--cycles", type=int, default=600)
    ap.add_argument("--quiet", action="store_true")
    args = ap.parse_args()

    os.makedirs(COVDIR, exist_ok=True)
    for f in glob.glob(os.path.join(COVDIR, "*.cov")):
        os.remove(f)
    vvp = compile_cov()

    if args.hexdir:
        hexes = sorted(glob.glob(os.path.join(args.hexdir, "*.hex")))
        items = [(os.path.basename(h), h) for h in hexes]
    else:
        srcs = sorted(glob.glob(os.path.join(args.dir, "*.s")))
        items = []
        for s in srcs:
            words = assemble(open(s).read())
            h = os.path.join(BUILD, os.path.basename(s) + ".hex")
            write_hex(words, h)
            items.append((os.path.basename(s), h))

    for name, h in items:
        cov = os.path.join(COVDIR, name + ".cov")
        run_one(vvp, h, cov, args.cycles)

    db = CoverageDB()
    db.merge_dir(COVDIR)
    hit, total = db.report(verbose=not args.quiet)
    print(f"\n[cov] merged {len(items)} runs")
    return db


if __name__ == "__main__":
    db = main()
    holes = db.holes()
    sys.exit(0 if not holes else 2)

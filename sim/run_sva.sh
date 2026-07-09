#!/usr/bin/env bash
#==============================================================================
# run_sva.sh : build the DUT + bound SVA under Verilator and run one program.
#
# Verilator's build (GNU make) cannot run in a directory containing spaces, and
# this project's path has one, so we stage sources into a temp build dir.
#
# Usage:  sim/run_sva.sh <program.hex> [cycles]
#==============================================================================
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HEX="${1:?usage: run_sva.sh <program.hex> [cycles]}"
CYCLES="${2:-500}"

# Resolve hex to an absolute path before we leave the directory.
HEX="$(cd "$(dirname "$HEX")" && pwd)/$(basename "$HEX")"

WS="$(mktemp -d)"
trap 'rm -rf "$WS"' EXIT
cp "$ROOT/rtl/RV32i.v" "$ROOT/tb/rv32i_sva.sv" "$ROOT/tb/tb_sva.sv" "$WS/"

cd "$WS"
verilator --binary --timing --assert \
  -Wno-fatal -Wno-WIDTH -Wno-UNOPTFLAT -Wno-CASEINCOMPLETE -Wno-DECLFILENAME \
  --top-module tb_sva tb_sva.sv rv32i_sva.sv RV32i.v > verilate.log 2>&1 \
  || { echo "VERILATE FAILED:"; cat verilate.log; exit 1; }

./obj_dir/Vtb_sva +imem="$HEX" +cycles="$CYCLES"

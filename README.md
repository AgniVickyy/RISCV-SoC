# RV32I 5-Stage Pipeline + AXI-Lite SoC — RTL & Verification

A synthesizable RV32I five-stage pipeline (IF/ID/EX/MEM/WB) with full
forwarding, load-use interlock, branch/jump redirect, and a **memory-stall**
path; wrapped in a small SoC with a real **AXI-Lite** interconnect and
functional **UART / GPIO / Timer / SPI** peripherals. Backed by a complete
open-source verification environment: golden reference model, directed
self-checking tests, SVA assertions, functional coverage, constrained-random
generation, and a commit-level scoreboard.

> Built and verified with **Icarus Verilog** + **Verilator** + **Python 3** —
> no commercial simulator or RISC-V toolchain required.

## Two levels of DUT (shared core)

| Level | Top | Data path | Used for |
|---|---|---|---|
| Pipeline | `full_pipeline` (`EXT_DMEM=0`) | internal single-cycle RAM | core verification (regress/CRV/SVA/coverage) |
| SoC | `soc_top` (`full_pipeline #(EXT_DMEM=1)`) | AXI-Lite bus + RAM + peripherals, with wait states | bus + stall + peripheral verification |

The **same core** feeds both, so pipeline-level sign-off carries into the SoC.

## Layout

```
rtl/
  RV32i.v            core: pipeline, hazard/forwarding, MEM-stage stall
  axil_bus.v         AXI-Lite master (LSU FSM) + interconnect + RAM slave
  axil_periph.v      UART, GPIO, Timer, SPI  (functional AXI-Lite slaves)
  soc_top.v          core + bus + RAM + peripherals
model/               Python: assembler, ISS reference model, CRV generator
tb/                  SystemVerilog testbenches + bound SVA checker
sim/                 co-sim / regression / CRV / coverage / SoC / peripheral runners
tests/               directed + SoC peripheral tests (+ failing/ CRV repros)
docs/                verification_plan.md
Makefile
```

## Quick start

```bash
# pipeline level
make lint regress sva crv closure
# SoC level
make soc          # co-sim vs ISS through AXI-Lite, with bus wait states
make periph       # self-checking UART/GPIO/Timer/SPI tests
make wave         # -> sim/build/soc.vcd  (gtkwave for stall/hazard waveforms)
make all          # everything
```

## SoC address map (compact; reachable from a 12-bit immediate)

| Region | Base | Registers |
|---|---|---|
| RAM   | `0x000` | 1 KB data memory |
| UART  | `0x400` | `0x0` DATA(tx/rx) · `0x4` STATUS · `0x8` BAUD |
| GPIO  | `0x500` | `0x0` DIR · `0x4` OUT · `0x8` IN |
| Timer | `0x600` | `0x0` CTRL · `0x4` PRESCALE · `0x8` COUNT · `0xC` COMPARE · `0x10` STATUS |
| SPI   | `0x700` | `0x0` CTRL(clkdiv) · `0x4` STATUS · `0x8` DATA |

## Results

* **Pipeline:** 6 directed tests + 200 constrained-random seeds pass (commit +
  final-state scoreboard vs ISS); **100% functional coverage** (37/37 bins).
* **SoC:** directed + 100+ random RAM programs pass through real AXI-Lite with
  0/1/3/7 memory wait states; 4 peripheral tests self-check (UART TX↔RX
  loopback, SPI full-duplex loopback, GPIO I/O, Timer compare + IRQ).
* **Assertions:** 7 SVA properties, validated by fault injection.
* **Lint:** clean under Icarus `-Wall` and Verilator `-Wall` (pipeline + SoC).

## A real bug the SoC verification caught

Adding AXI-Lite wait states exposed a pipeline bug invisible at the single-cycle
level: a global memory stall was **bubbling** the MEM/WB register, which
destroyed a write-back value that an instruction *frozen in EX* still needed to
forward from — so a store's `rs2` read as stale/zero. Fix: a global stall must
**freeze** every pipeline register (idempotent WB re-commit), not bubble it.
See `docs/verification_plan.md` §11 and reproduce the waveform with `make wave`.

## Reference-model workflow

```bash
python3 model/rv32i_asm.py my.s my.hex      # assemble
python3 model/rv32i_iss.py my.s 100         # run on the golden model
python3 sim/cosim.py my.s --cycles 300      # co-sim DUT vs ISS
```

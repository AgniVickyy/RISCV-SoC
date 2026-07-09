# RV32I 5-stage pipeline + AXI-Lite SoC — verification environment
# -----------------------------------------------------------------
# Requires: iverilog, verilator, python3   (no RISC-V toolchain needed)
#
#   Pipeline level (core with internal single-cycle RAM):
#     make lint       static lint of the RTL (iverilog + verilator)
#     make smoke      single directed co-simulation (sanity)
#     make regress    full directed self-checking regression
#     make sva        run SVA assertions under Verilator
#     make cov        functional coverage from the directed suite
#     make crv        constrained-random verification + scoreboard + coverage
#     make closure    directed + CRV; gate on 0 fails AND 100% coverage
#   SoC level (core + AXI-Lite bus + RAM + UART/GPIO/Timer/SPI):
#     make soc        SoC co-sim vs ISS (directed + CRV) with bus wait states
#     make periph     self-checking UART/GPIO/Timer/SPI peripheral tests
#     make wave       generate soc.vcd for a memory-stall waveform demo
#     make all        lint + regress + sva + closure + soc + periph
#   make clean

PY      := python3
SEEDS   ?= 200
CYCLES  ?= 400
WAIT    ?= 3
SMOKE_HEX := sim/build/smoke.s.hex
SOC_RTL := rtl/RV32i.v rtl/axil_bus.v rtl/axil_periph.v rtl/soc_top.v

.PHONY: all lint soc-lint smoke regress sva cov crv closure soc periph wave clean

all: lint regress sva closure soc periph

lint: soc-lint
	@echo "== iverilog lint =="
	iverilog -g2012 -tnull -Wall -s full_pipeline rtl/RV32i.v
	@echo "== verilator lint (strict) =="
	verilator --lint-only -Wall -Wno-DECLFILENAME -Wno-UNUSEDSIGNAL \
	  --top-module full_pipeline rtl/RV32i.v

soc-lint:
	@echo "== verilator SoC lint (strict) =="
	verilator --lint-only -Wall -Wno-DECLFILENAME -Wno-UNUSEDSIGNAL \
	  --top-module soc_top $(SOC_RTL)

smoke:
	$(PY) sim/cosim.py tests/smoke.s --cycles 200

regress:
	$(PY) sim/run_regression.py --cycles $(CYCLES)

# Build the smoke hex first, then drive the Verilator SVA build with it.
sva: smoke
	./sim/run_sva.sh $(SMOKE_HEX) 200

cov:
	$(PY) sim/run_coverage.py

crv:
	$(PY) sim/run_crv.py --seeds $(SEEDS)

closure:
	$(PY) sim/run_regression.py --cycles $(CYCLES)
	$(PY) sim/run_crv.py --seeds $(SEEDS)
	@echo "== coverage closure gate =="
	$(PY) sim/coverage.py sim/build/crv_cov && \
	  echo "CLOSURE: 100% functional coverage, all tests passed" || \
	  { echo "CLOSURE FAILED: coverage holes remain"; exit 1; }

soc:
	$(PY) sim/run_soc.py --seeds 100 --wait 0
	$(PY) sim/run_soc.py --seeds 60 --wait $(WAIT)

periph:
	$(PY) sim/run_periph.py

# Generate a waveform showing the core stalling on multi-cycle AXI-Lite
# accesses. View with: gtkwave sim/build/soc.vcd
wave:
	$(PY) -c "import sys;sys.path.insert(0,'model');\
from rv32i_asm import assemble,write_hex;\
write_hex(assemble(open('tests/soc/stall_demo.s').read()),'sim/build/stall_demo.hex')"
	iverilog -g2012 -o sim/build/tb_soc_w.vvp -s tb_soc -DRAM_WAIT=$(WAIT) \
	  tb/tb_soc.sv $(SOC_RTL)
	cd sim/build && vvp tb_soc_w.vvp +imem=stall_demo.hex +cycles=150 +vcd=1
	@echo "wrote sim/build/soc.vcd  (open with: gtkwave sim/build/soc.vcd)"

clean:
	rm -rf sim/build sim/obj_dir tests/failing dump.vcd soc.vcd

# RV32I 5-Stage Pipeline — Verification Plan

**DUT:** `rtl/RV32i.v` — classic IF/ID/EX/MEM/WB RV32I pipeline with full
forwarding, load-use hazard interlock, and branch/jump redirect.
**Goal:** functional sign-off of the supported ISA subset with a self-checking,
coverage-driven, constrained-random flow against an independent reference model.

---

## 1. DUT feature summary

| Area | Implementation |
|---|---|
| Stages | IF, ID, EX, MEM, WB (5) |
| Forwarding | EX/MEM → EX, MEM/WB → EX (`ForwardingUnit`) |
| RAW distance-3 | Register-file write-through bypass in `REGFILE` |
| Load-use hazard | 1-cycle stall + bubble (`HazardUnit`) |
| Control flow | Branch/JAL/JALR redirect; 2 wrong-path instructions flushed |
| Reset | Async active-high; clears regfile & PC |

### Supported ISA subset (in scope)
R-type ALU (`add sub and or xor sll srl sra slt sltu`), OP-IMM
(`addi andi ori xori slti sltiu slli srli srai`), `lw`, `sw`,
`beq bne blt bge bltu bgeu`, `jal`, `jalr`.

### Explicitly out of scope (documented, excluded from stimulus)
`lui`, `auipc`, sub-word loads/stores (`lb/lh/sb/sh`), `fence`, CSR ops,
`ecall`/`ebreak`. The control unit decodes these to NOP; the ISS mirrors that.

---

## 2. Verification architecture

```
        random / directed stimulus (.s)
                     │
        Python assembler (model/rv32i_asm.py)
                     │  hex
        ┌────────────┴─────────────┐
        │                          │
   ISS golden model          DUT (iverilog / verilator)
   (model/rv32i_iss.py)      tb_dump / tb_trace / tb_cov / tb_sva
        │  ref trace              │  commit stream + final state + coverage
        └────────────┬───────────┘
                 SCOREBOARD (sim/run_crv.py)
        commit-by-commit  +  final architectural state
                     │
        SVA assertions (tb/rv32i_sva.sv, bound)
        Functional coverage (sim/coverage.py) → closure gate
```

**Reference model:** `rv32i_iss.py` is an independent instruction-set simulator
(pipeline-agnostic, program-order). It matches the DUT memory geometry
(256×32-bit word memories, address bits [9:2], wrapping) and the x0 hard-wire.

**Scoreboard:** two checks per test — (a) the DUT write-back **commit stream**
(`rd`,`wdata` per retired writing instruction) equals the ISS trace in order;
(b) **final architectural state** (all 32 regs + data memory) equals the ISS.

---

## 3. Test plan (directed)

| Test | Intent / hazards targeted |
|---|---|
| `smoke.s` | end-to-end sanity: ALU, fwd, load-use, branch, jal, jalr |
| `alu_rtype.s` | every R-type op with signed/unsigned corner operands |
| `forwarding.s` | RAW at producer→consumer distance 1 (EX/MEM), 2 (MEM/WB), 3 (write-through) |
| `load_use.s` | load-use interlock; load→store; load→ALU |
| `branches.s` | all six branch types, taken + not-taken, backward loop |
| `jumps.s` | JAL/JALR call/return, nested calls, link-register writes |

Directed suite is self-checking (co-sim vs ISS) via `sim/run_regression.py`.

---

## 4. Assertion plan (SVA — `tb/rv32i_sva.sv`, bound into the DUT)

| ID | Property |
|---|---|
| A1 | `x0` is architecturally always zero |
| A2 | PC is always word-aligned (`pc[1:0]==0`) |
| A3 | Load-use hazard ⇒ stall **and** bubble asserted same cycle |
| A4 | A resolved redirect ⇒ IF/ID is flushed to NOP next cycle |
| A5 | Forwarding never selects an in-flight load's EX/MEM result |
| A6 | `branch_taken` in EX only for an actual branch/jal/jalr |
| A7 | `forwardA/forwardB` never take the illegal `2'b11` encoding |

Cover properties (`c_stall`, `c_flush`, `c_fwdA10/01`, `c_jal`, `c_jalr`) confirm
the stimulus actually exercised each mechanism.

**Assertion quality** was validated by fault injection: breaking the
`HazardUnit` interlock makes **A3 fire** (see `make`/mutation note in README),
proving the assertions are not vacuously passing.

---

## 5. Functional coverage plan

Model in `sim/coverage.py` (`COVER_PLAN`), sampled by `tb_cov`. 37 bins:

| Group | Bins |
|---|---|
| `instruction_type` | R, IMM, LOAD, STORE, BRANCH, JAL, JALR (7) |
| `alu_op` | ADD SUB AND OR XOR SLL SRL SRA SLT SLTU (10) |
| `branch_outcome` | {BEQ,BNE,BLT,BGE,BLTU,BGEU} × {taken, not-taken} (12) |
| `forwarding` | fwdA/fwdB × {none, EX/MEM, MEM/WB} (6) |
| `hazard` | load-use stall, pipeline flush (2) |

### SystemVerilog `covergroup` equivalent (for commercial tools)
```systemverilog
covergroup cg_ex @(posedge clk iff !rst);
  itype   : coverpoint instr_class;                 // 7 bins
  aluop   : coverpoint alu_ctl_ex { bins op[] = {[0:9]}; }
  br      : coverpoint {funct3_ex, branch_taken_ex} iff (branch_ex);
  fwdA    : coverpoint forwardA;  fwdB : coverpoint forwardB;
  x_fwd_it: cross itype, fwdA;                       // cross coverage
endgroup
```

---

## 6. Constrained-random verification

`model/rv32i_gen.py` is a Python constrained-random program generator
(riscv-dv style). Constraints, enforced by construction so the ISS is always a
valid reference:

* Only in-scope opcodes emitted.
* Control-flow targets word-aligned, forward, in-body ⇒ bounded execution that
  settles at a terminating self-spin (robust final-state scoreboarding).
* Loads/stores: base `x0` + small aligned offset ⇒ load-after-store correlation.
* Operand registers biased to recent destinations ⇒ manufactured RAW hazards.
* Immediates / shift amounts range-legal.

### `rand`/`constraint` equivalent (for commercial tools)
```systemverilog
class instr_item;
  rand bit [6:0] opcode; rand bit [4:0] rd, rs1, rs2; rand bit [11:0] imm;
  constraint c_legal { opcode inside {SUPPORTED_SET}; }
  constraint c_mem   { opcode == LW || opcode == SW -> imm inside {[0:60]}; }
  constraint c_hazard{ rs1 inside {recent_rd}; }      // soft, hazard biasing
endclass
```

---

## 7. Coverage closure

`make closure` runs the directed suite + `--seeds 200` CRV and gates on **0
scoreboard failures AND 100% functional coverage**.

**Closure history:**
| Stimulus | Coverage | Notes |
|---|---|---|
| Directed only | 32/37 (86.5%) | holes: 5 branch not-taken bins |
| + 30 random seeds | 35/37 (94.6%) | holes: BLT/BLTU **taken** |
| + 200 random seeds | **37/37 (100%)** | closed; BLT/BLTU-taken needs `rs1<rs2` which hazard-bias (equal regs) made rare |

The closure story itself is a coverage lesson: hazard-biased random stimulus
under-hits `rs1<rs2` branches because it reuses identical registers; volume
(or a targeted seed weight) closes it.

---

## 8. Bug history (fixed in current RTL)

Found by inspection + co-simulation while bringing the pipeline up:

| ID | Type | Bug |
|---|---|---|
| BUG-01 | syntax | `ID_EX_Reg` trailing comma in port list |
| BUG-02 | syntax | `MEM_WB_Reg` missing comma after `jal_in` |
| BUG-03 | functional | EX branch resolution used ID-stage `funct3` (wrong instr) |
| BUG-04 | functional | wrong-path instruction in ID escaped the branch flush |
| BUG-05 | functional | PC advanced during load-use stall → instruction lost |
| BUG-06 | functional | no regfile write-through bypass → distance-3 RAW fail |
| BUG-07 | functional | JAL/JALR never redirected the PC (fall-through) |

Plus one lint cleanup: removed the dead `reg_data2_out` output of `EX_stage`
(design uses the top-level forwarded operand), making Verilator `-Wall` clean.

---

## 9. Tooling notes

* **Simulators:** Icarus Verilog 13 (co-sim, coverage, CRV) and Verilator 5.048
  (concurrent SVA via `--assert`, static lint). No RISC-V toolchain required —
  the assembler and ISS are pure Python.
* **Spaces in path:** Verilator's generated build cannot run in a directory with
  spaces; `sim/run_sva.sh` stages sources into a temp dir to work around it.
* **Open-tool limits vs commercial:** covergroups and `rand`/`constraint` are
  emulated in Python (§5, §6). Under VCS/Questa/Xcelium + UVM the same intent
  maps to native `covergroup`/`class rand`/UVM scoreboard, shown above.

---

## 10. SoC integration (AXI-Lite bus + peripherals)

`soc_top` wraps the same core (`full_pipeline #(EXT_DMEM=1)`) with a real
AXI-Lite subsystem. The core's data-memory port is converted to full 5-channel
AXI-Lite by `axil_master` (an LSU FSM: IDLE → AW/W → B, IDLE → AR → R), routed
by `axil_interconnect` (combinational address decode, single outstanding) to
five slaves. Every data access now completes over multi-cycle handshakes, so
the core's **MEM-stage stall** (§ core `mem_stall`) is exercised on every
load/store; `axil_ram`'s `WAIT` parameter injects additional wait states.

### Address map
| Slave | Base | Decode | Registers |
|---|---|---|---|
| RAM   | `0x000` | `addr[10]==0` | 1 KB |
| UART  | `0x400` | `addr[10],[9:8]==1,00` | DATA/STATUS/BAUD |
| GPIO  | `0x500` | `1,01` | DIR/OUT/IN |
| TIMER | `0x600` | `1,10` | CTRL/PRESCALE/COUNT/COMPARE/STATUS |
| SPI   | `0x700` | `1,11` | CTRL/STATUS/DATA |

Compact so a base address fits a 12-bit `addi x_,x0,imm` (the ISA subset has no
LUI/AUIPC). A production map would place peripherals high and form the address
with LUI.

### SoC verification
* **RAM co-sim** (`sim/run_soc.py`): directed + constrained-random programs run
  on `soc_top` and are scoreboarded (commit stream + final state) against the
  ISS at RAM_WAIT ∈ {0,1,3,7}. Proves core+bus+stall preserve architectural
  behaviour regardless of bus latency.
* **Peripheral self-checking** (`sim/run_periph.py` + `tests/soc/*.s`): software
  drives each peripheral through its registers; `tb_periph` loops back UART
  (tx→rx) and SPI (mosi→miso), drives GPIO inputs, and latches the timer IRQ.
  Checks: GPIO out/in, Timer compare-match + IRQ, UART byte TX→RX, SPI
  full-duplex byte. All results are observed by the CPU (written to RAM) or on
  pins, then compared to expected.

---

## 11. Bug found by SoC verification + waveform debugging

**Symptom:** with AXI-Lite wait states, the *second* of two back-to-back stores
wrote 0 (and dependent loads read 0). Invisible at the single-cycle pipeline
level; the 200-seed pipeline CRV was clean.

**Debug:** the commit-stream scoreboard flagged the first divergent write;
cycle-by-cycle bus tracing showed `ram_wr=1` at the right index but with
`exmem_reg_data2 == 0` — the store's data operand was stale.

**Root cause:** during a global memory stall the design **bubbled** MEM/WB. But
the store was frozen in EX behind the stalling access, and its `rs2` producer
had already reached WB — bubbling MEM/WB destroyed that forwarding source, so
`forwardB` fell through to the stale ID/EX-latched value.

**Fix:** a whole-pipeline stall must **freeze** every register, including
MEM/WB (the WB instruction re-commits its unchanged result idempotently and
stays alive as a forwarding source) — not bubble it. The commit monitor is then
gated on `~mem_stall` so a re-committing WB instruction is logged as a single
retirement.

**Regression:** re-ran pipeline directed + 200 CRV (100%/100% unchanged) and
SoC co-sim at WAIT ∈ {0,1,3,7} (all pass).

### Waveform debugging (`make wave` → `sim/build/soc.vcd`)
`tests/soc/stall_demo.s` issues back-to-back loads/stores plus a load-use
hazard. In GTKWave, useful signals:
`core.pc`, `core.mem_stall`, `core.stall_if_id_sig`, `core.exmem_mem_read/write`,
`u_master.st`, `u_ram.awvalid/wvalid/bvalid/arvalid/rvalid`, `core.memwb_rd`.
Observe PC freezing while `mem_stall` is high across each AXI handshake, the
one-cycle load-use bubble, and the branch-flush redirect — i.e. following
"pipeline stalls, hazards, and instruction throughput" on the waves.

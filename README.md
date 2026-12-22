# p2-riscv-soc: a RISC-V SoC with C firmware, verified against a golden model

A small system-on-chip for the Digilent Nexys A7-100T (Artix-7 XC7A100T). It contains:
- a 5-stage pipelined RV32IM core with machine-mode CSRs, traps and
  interrupts;
- 64 KB of on-chip RAM;
- an OBI interconnect;
- an AMBA APB peripheral bus (UART, GPIO, timer, system control);
- the attention accelerator from p1 on AXI4-Lite, in its own clock domain;
- JTAG debug and a RAM BIST;
- C firmware built with clang.

Every instruction the RTL retires is checked against a Python
instruction-set simulator. The core is also taken through sky130 place and
route and scan insertion.

<p align="center">
<img src="docs/img/layout_rv32_core.png" width="46%" alt="rv32_core sky130 layout">
&nbsp;
<img src="docs/img/clock_tree_rv32_core.png" width="46%" alt="rv32_core clock tree">
</p>

<sub>The core in sky130 after OpenROAD place and route (left; 25.7k cells, 0.66 x 0.66 mm, 119.8 MHz, 0 DRC) and its clock tree (right; 0.06 ns skew). Not taped out.</sub>

![soc_top block diagram](docs/img/soc_block.svg)

SYSCTL (0x1000_3000) holds the core in reset for JTAG program loading. It
also starts the RAM BIST and gates the accelerator clock (docs/spec.md
section 13).

## Results

Numbers come from runs of the code in this repo: simulation on 2026-11-09,
board on 2026-12-22. The logs are
under `build/` (gitignored), and each doc says how to rerun.

### Design

| | Detail |
|---|---|
| ISA | RV32IM + Zicsr, M-mode: 11 CSR groups, 6 trap causes, timer and external interrupts. Multiply takes 4 cycles in EX, divide 34. |
| Pipeline | CPI 1.00 straight-line, 1.13 on the CRC-32 + matrix benchmark; load-use 1 stall, taken branch 2 |
| CoreMark | 2.267 CoreMark/MHz with M (141.7 iterations/s at 62.5 MHz), 0.962 without. Timed runs of 14 s and 17 s on the Nexys A7, CRCs correct; RTL simulation gives the same figures. Not an official score (docs/coremark.md). |
| Accelerator | p1's attention engine behind AXI4-Lite and gray-pointer async FIFOs, with clock gating (docs/spec.md sections 12-13) |
| Speedup | Same attention problem, same data, outputs identical: 22.3x faster than hand-optimized C on the core at N = 64 (69,563 vs 1,549,997 CPU cycles), 10.6x at N = 16. Wall time in CPU cycles (mcycle) on the Nexys A7, core at 62.5 MHz and accelerator at 50 MHz. The compute itself is 8,291 cycles (about 187x); 88% of the accelerator time is moving Q/K/V in and results out over AXI4-Lite one word at a time. The simulated SoC (100 and 73 MHz) gives 21.8x (`make speedup`). |
| Debug and test | JTAG TAP (IEEE 1149.1) with an OBI master behind a round-robin arbiter; core hold for program loading; March C- BIST of the 64 KB RAM |

![accelerator vs software cycle counts](docs/img/speedup.png)

### Verification

| Method | What it covers |
|---|---|
| Golden model | Python ISS, 289 pytest cases, including every M corner and deliberately broken variants that must fail |
| Lockstep, directed | 16 programs (ISA groups incl. muldiv, hello, timer interrupts, benchmark, accelerator and clock-gate tests), each at accelerator clocks of 73 and 137 MHz |
| Lockstep, random | `make rand`: 100 random programs of about 1,500 instructions, M mixed in; every retired instruction compared |
| Core tests | 53 cocotb tests, including random bus latency and interrupts during multiply/divide |
| riscv-formal | All 52 RV32IM checks pass, 0 fail (bounded model checking on the RVFI trace, free OBI memory with any grant/response timing). Covers every instruction including M, plus reg, pc_fwd, pc_bwd, unique, causal, ill and cover. Depths are 20 for instructions, 45 for divide/remainder, 15 to 25 for the consistency checks (`formal/riscv-formal/checks.cfg`). M results use riscv-formal's ALTOPS substitute functions; the arithmetic is checked by the ISS lockstep. |
| Core formal (SymbiYosys) | BMC depth 30: x0 invariant, retire order, OBI rules, forward progress, M unit progress |
| Bus, peripherals, CDC | cocotb with OBI/APB protocol checkers (SVA) and negative tests; unbounded two-clock proof of the async FIFO with four broken FIFOs caught; arbiter BMC with three seeded bugs caught |
| UVM (APB subsystem) | 11 runs pass, merged covergroup bins 337/337 (ignore_bins not counted as targets); random runs exposed a UART TX stall after a divisor drop (seen in run statistics, fixed in RTL); three injected bugs caught |
| SoC debug | JTAG traffic while `bench` runs in lockstep, JTAG program load and boot, BIST pass and stuck-at fail, accelerator clock stopped mid-run with an unchanged result |

### Implementation

| Flow | Result |
|---|---|
| sky130 place and route (core) | OpenROAD RTL-to-GDS at 10 ns: 119.8 MHz signoff, 25.7k cells, 0.43 mm^2 die, 22.5 mW; 0 DRC, antenna or slew/cap violations (pd/README.md) |
| DFT | Scan chain plus SAT-based stuck-at ATPG on the core, 98.4% of 117,684 collapsed faults with 3,881 patterns; peripherals 93.6 to 99.3%; chains verified in simulation (dft/README.md) |
| Performance model | C++ model, calibrated on directed tests. It predicts held-out programs and CoreMark within 0.6% of RTL cycles at about 70 M instructions/s (docs/perf_model.md). |
| Nexys A7-100T (Vivado 2026.1) | Full SoC with the accelerator (`ACCEL=1`) meets timing: SoC clock 62.5 MHz with +1.05 ns (about 67 MHz), accelerator clock 50 MHz with +4.42 ns, JTAG met, hold met; 0 DRC errors. On the board, `attn_test` passes: 0 mismatches at N = 4, 16 and 64, and the accelerator takes the same cycle counts as in simulation (173, 881, 6,593). 14.5k LUTs (23%), 8.8k FFs, 56 of 240 DSP48, 21 BRAM tiles (evidence/vivado_nexys_a7_accel/). |
| Nexys A7-100T (openXC7: yosys + nextpnr) | Full SoC with the accelerator (`ACCEL=1 bash fpga/openxc7/build.sh`, xc7a100tcsg324-1, 2026-12-07): routes, nextpnr timing met at SoC 62.5 MHz (74.1 MHz max) and accelerator 50 MHz; 20.7k LUTs (16%), 8.7k FFs, 88 of 240 DSP48, 22 BRAM; 3.8 MB bitstream. nextpnr estimate only. |

<p align="center"><img src="docs/img/fpga_floorplan_nexys_a7.png" width="640" alt="Vivado placement on the Nexys A7-100T coloured by block"></p>

<sub>Vivado placement of the full SoC on the Nexys A7-100T: logic slices, DSPs (diamonds) and block RAMs coloured by the block that uses them (`scripts/fpga_floorplan.tcl`, `scripts/fpga_floorplan.py`).</sub>

The board firmware (`make board`) runs on the Nexys A7-100T and prints this on
the USB serial port (evidence/vivado_nexys_a7_accel/board_uart.txt):

```
attn_test: N=4 poll, 64 bytes, 0 mismatches, 173 accel cycles (expected 173)
attn_test: N=16 irq, 256 bytes, 0 mismatches, 881 accel cycles (expected 881)
attn_test: N=64 poll, 1024 bytes, 0 mismatches, 6593 accel cycles (expected 6593)
attn_test: PASS
```

Simulation checks the same text by decoding the UART pin. `fpga/jtag_debug.tcl`
tests the rest on the board: the JTAG debug port through BSCANE2 (bus reads and
writes while the core runs), the March C- BIST of the 64 KB RAM, and loading
CoreMark and the speedup test over JTAG with every word read back. The BUFGCE
clock gate has not been switched off on the board. Vivado estimates 0.28 W
on-chip power (default activity, low confidence); it was not measured. Nothing
here is taped out.

## Reproducing the results

Tools:
- Verilator, Yosys and SymbiYosys (OSS CAD Suite);
- Verible, cocotb, and a RISC-V clang (lowRISC toolchain in `~/tools/riscv`);
- for `pd/` and `dft/`, Docker with the `openroad/orfs` and
  `ghcr.io/aucohl/fault` images;
- for `formal/riscv-formal/`, a clone of YosysHQ/riscv-formal.
- for the accelerator tests, [p1-attention](https://github.com/saadafsy/p1-attention) cloned next to this repo (or `P1_ROOT=<path>`).

```
make sw       # build ISA tests and C programs, run each on the ISS
make model    # ISS unit tests
make core     # core tests, lint, formal
make periph   # bus/peripheral tests, protocol-checker negatives, formal
make soc      # full SoC vs the ISS on every program
make rand N=100
make socdbg   # JTAG / core hold / BIST / clock gate: lint, latch check, formal, SoC tests
make board    # Board firmware (Nexys A7): accelerator results decoded off the UART pin in simulation
make speedup  # accelerator vs software cycle counts on the SoC (mcycle)
python3 scripts/speedup_plot.py [log]  # the speedup chart in docs/img
make -C sw coremark            # then see docs/coremark.md
vivado -mode batch -source fpga/jtag_debug.tcl -tclargs soc.bit prog.hex 20  # board: JTAG, BIST, load and run
make perf                      # C++ model, refit and compare against the RTL
make dft                       # scan chain + ATPG for the peripherals and the core
bash pd/run_orfs.sh rv32_core  # place and route
bash formal/riscv-formal/run.sh -j8
```

## Where things are

| Path | Contents |
|---|---|
| `rtl/core/` | rv32_core: fetch, decoder, ALU, multiply/divide, regfile, CSRs, hazard unit |
| `rtl/bus/` | OBI decoder, 2-master arbiter, OBI-to-APB and OBI-to-AXI4-Lite bridges, checkers |
| `rtl/periph/` | UART, GPIO, timer, system control (SYSCTL), simulation control |
| `rtl/mem/` | dual-port RAM (BRAM template) |
| `rtl/accel/` | attention accelerator (from p1) as an AXI4-Lite peripheral |
| `rtl/debug/` | JTAG TAP and debug transport (OBI master) |
| `rtl/dft/` | March C- memory BIST, RAM port mux |
| `rtl/clk/` | clock gate (sky130 ICG cell, BUFGCE, or behavioral model) |
| `rtl/soc.f` | SoC source list outside rtl/core (used by every flow) |
| `model/` | instruction-set simulator, random program generator, perf/ (C++ model) |
| `sw/` | crt0, linker script, drivers, ISA tests, C programs, CoreMark port |
| `third_party/` | CoreMark sources (EEMBC, see docs/coremark.md) |
| `tb/` | core/, periph/, soc/ (lockstep), accel/, debug/, dft/, socdbg/, uvm/ |
| `formal/` | SymbiYosys setups, riscv-formal wrapper |
| `pd/` | OpenROAD place and route |
| `dft/` | scan insertion and ATPG |
| `synth/` | sky130 synthesis + STA, Artix-7 resource count |
| `fpga/` | Board top (`board_top`), Nexys A7-100T constraints, Vivado and openXC7 build scripts |
| `docs/` | spec.md (the contract between blocks), coremark.md, perf_model.md |

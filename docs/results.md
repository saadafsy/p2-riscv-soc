# Detailed results

Numbers come from runs of the code in this repo: simulation on 2026-11-09,
board on 2026-12-22. The logs are
under `build/` (gitignored), and each doc says how to rerun.

## Design

| | Detail |
|---|---|
| ISA | RV32IM + Zicsr, M-mode: 11 CSR groups, 6 trap causes, timer and external interrupts. Multiply takes 4 cycles in EX, divide 34. |
| Pipeline | CPI 1.00 straight-line, 1.13 on the CRC-32 + matrix benchmark; load-use 1 stall, taken branch 2 |
| CoreMark | 2.267 CoreMark/MHz with M (141.7 iterations/s at 62.5 MHz), 0.962 without. Timed runs of 14 s and 17 s on the Nexys A7, CRCs correct; RTL simulation gives the same figures. Not an official score (docs/coremark.md). |
| Accelerator | p1's attention engine behind AXI4-Lite and gray-pointer async FIFOs, with clock gating (docs/spec.md sections 12-13) |
| Speedup | Same attention problem, same data, outputs identical: 22.3x faster than hand-optimized C on the core at N = 64 (69,563 vs 1,549,997 CPU cycles), 10.6x at N = 16. Wall time in CPU cycles (mcycle) on the Nexys A7, core at 62.5 MHz and accelerator at 50 MHz. The compute itself is 8,291 cycles (about 187x); 88% of the accelerator time is moving Q/K/V in and results out over AXI4-Lite one word at a time. The simulated SoC (100 and 73 MHz) gives 21.8x (`make speedup`). |
| Debug and test | JTAG TAP (IEEE 1149.1) with an OBI master behind a round-robin arbiter; core hold for program loading; March C- BIST of the 64 KB RAM |

![accelerator vs software cycle counts](img/speedup.png)

## Verification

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

## Implementation

| Flow | Result |
|---|---|
| sky130 place and route (core) | OpenROAD RTL-to-GDS at 10 ns: 119.8 MHz signoff, 25.7k cells, 0.43 mm^2 die, 22.5 mW; 0 DRC, antenna or slew/cap violations (pd/README.md) |
| DFT | Scan chain plus SAT-based stuck-at ATPG on the core, 98.4% of 117,684 collapsed faults with 3,881 patterns; peripherals 93.6 to 99.3%; chains verified in simulation (dft/README.md) |
| Performance model | C++ model, calibrated on directed tests. It predicts held-out programs and CoreMark within 0.6% of RTL cycles at about 70 M instructions/s (docs/perf_model.md). |
| Nexys A7-100T (Vivado 2026.1) | Full SoC with the accelerator (`ACCEL=1`) meets timing: SoC clock 62.5 MHz with +1.05 ns (about 67 MHz), accelerator clock 50 MHz with +4.42 ns, JTAG met, hold met; 0 DRC errors. On the board, `attn_test` passes: 0 mismatches at N = 4, 16 and 64, and the accelerator takes the same cycle counts as in simulation (173, 881, 6,593). 14.5k LUTs (23%), 8.8k FFs, 56 of 240 DSP48, 21 BRAM tiles (evidence/vivado_nexys_a7_accel/). |
| Nexys A7-100T (openXC7: yosys + nextpnr) | Full SoC with the accelerator (`ACCEL=1 bash fpga/openxc7/build.sh`, xc7a100tcsg324-1, 2026-12-07): routes, nextpnr timing met at SoC 62.5 MHz (74.1 MHz max) and accelerator 50 MHz; 20.7k LUTs (16%), 8.7k FFs, 88 of 240 DSP48, 22 BRAM; 3.8 MB bitstream. nextpnr estimate only. |

<p align="center"><img src="img/fpga_floorplan_nexys_a7.png" width="640" alt="Vivado placement on the Nexys A7-100T coloured by block"></p>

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

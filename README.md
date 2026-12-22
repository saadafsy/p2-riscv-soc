# p2-riscv-soc

A small RISC-V system-on-chip in SystemVerilog, running on a Nexys A7-100T. It
has a 5-stage RV32IM core I designed, the usual peripherals, and my
[attention accelerator](https://github.com/saadafsy/p1-attention) attached over
AXI4-Lite.

![block diagram](docs/img/soc_block.svg)

- RV32IM + Zicsr, machine mode, timer and external interrupts
- 64 KB RAM, UART, GPIO and timer on APB
- Accelerator on its own clock, crossing through async FIFOs
- JTAG debug port for reading memory and loading programs
- March C- self-test for the RAM
- C firmware, built with clang

## Results

| | |
|---|---|
| CoreMark | 2.27 CoreMark/MHz on the board (not an official score) |
| FPGA clock | 62.5 MHz core, 50 MHz accelerator |
| FPGA area | 14.5k LUTs, 8.8k FFs, 56 DSPs, 21 BRAMs |
| sky130 core | 119.8 MHz, 25.7k cells, 0.43 mm² |
| Scan test | 98.4% stuck-at coverage on the core |

Running one attention head at N = 64 takes 1.55M cycles in optimized C and 70k
with the accelerator, about 22x faster. The accelerator is only computing for
8k of those cycles. The rest is the CPU copying data in and out one word at a
time, so a DMA engine would help the most.

![cycle counts for software and the accelerator](docs/img/speedup.png)

<p align="center">
<img src="docs/img/layout_rv32_core.png" width="42%" alt="rv32_core layout in sky130">
&nbsp;
<img src="docs/img/fpga_floorplan_nexys_a7.png" width="50%" alt="SoC placed on the Nexys A7">
</p>

Left: the core in sky130 after OpenROAD (not taped out). Right: the whole SoC
placed on the FPGA. The full set of numbers is in
[docs/results.md](docs/results.md).

## Verification

A Python instruction-set simulator runs next to the RTL, and every retired
instruction is compared, for both the directed tests and 100 random programs.
The core also passes all 52 RV32IM checks in riscv-formal. The peripherals have
a UVM environment, which turned up a real bug: the UART transmitter could stall
if the baud divisor was lowered.

CoreMark, the accelerator tests, the RAM self-test and the JTAG port have also
been run on the board.

## Running it

You need the [OSS CAD Suite](https://github.com/YosysHQ/oss-cad-suite-build),
Verible, cocotb and a RISC-V clang in `~/tools/riscv`. Clone
[p1-attention](https://github.com/saadafsy/p1-attention) next to this repo for
the accelerator.

```
make sw         # build the programs and run them on the simulator
make core       # core tests, lint, formal
make periph     # bus and peripheral tests
make soc        # full SoC against the simulator
make rand N=100 # random programs
make socdbg     # JTAG, RAM self-test, clock gate
make speedup    # accelerator against software
```

Other flows have their own notes: [pd/](pd/README.md) for place and route,
[dft/](dft/README.md) for scan, [docs/coremark.md](docs/coremark.md) and
[docs/perf_model.md](docs/perf_model.md). `fpga/jtag_debug.tcl` loads and runs a
program on the board.

## Layout

```
rtl/      core, bus, peripherals, accelerator wrapper, debug
sw/       C programs, drivers, ISA tests, CoreMark port
model/    instruction-set simulator, C++ performance model
tb/       cocotb and UVM tests
formal/   SymbiYosys and riscv-formal
pd/       OpenROAD
dft/      scan insertion and ATPG
synth/    sky130 synthesis and timing
fpga/     board top level, constraints, build scripts
docs/     spec and results
```

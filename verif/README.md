# Certification tests for QDSP

Runs the RISC-V Architectural Certification Tests on the RTL in simulation. The tests check
themselves; their expected values come from the Sail reference model. They are directed tests,
not a full verification. Results are in `results/`, each with the commit it belongs to.

| Path | Purpose |
|---|---|
| `tb/` | The core with a 16 MB clocked RAM (read data one cycle after the address) and test devices (character output, exit, timer, software and external interrupt), an ELF loader and an instruction trace |
| `act/mkconfig.py` | Describes the core to the test suite: the list of its architectural choices |
| `act/run.sh` | Runs every compiled test and counts the results |

The suite itself is not copied here. Needed: riscv-arch-test
`ff048d2af0f435591255c37d2cd07a2f4b2b7c26` with its Python packages in an active virtual
environment, the Sail RISC-V model 0.17.1, GCC 15 and Verilator. `$W` is a work directory on a
file system that can execute files, `$ACT` the riscv-arch-test checkout.

```bash
verif/tb/build.sh . $W/vt                                                    # add -GIRQ_EN=0 for a core without interrupts
python3 verif/act/mkconfig.py $ACT $W/cfg <gcc prefix> <sail_riscv_sim>      # add 0 for a core built with IRQ_EN=0
(cd $ACT && CONFIG_FILES=$W/cfg/test_config.yaml WORKDIR=$W/actwork make)
verif/act/run.sh $W/vt/obj/vtop $W/actwork/qdsp/elfs $W/results
```

The DSP instructions have no tests in this suite.

## Random programs against Spike

`spike/` runs random programs on the RTL and on Spike (linked as a library) at the same time.
Spike executes everything except the DSP instructions. Those are executed by `dspref.h`, a program
written from the instruction list with 64-bit and 128-bit whole numbers, on Spike's registers and memory;
it also applies the hardware loop. Compared for every instruction: address, encoding, trap, destination
register, stored words, the RVFI report of the source registers and the next address, `mstatus`, `mie`, `mtvec`,
`mscratch`, `mepc`, `mcause`, `mtval`, `minstret` and all 15 DSP state registers. The core chooses the
moment of an interrupt; Spike must take the same interrupt at the same address, and an enabled interrupt
must be taken at once. One seed in four runs without interrupts.

| File | Purpose |
|---|---|
| `spike/dut.sv` | Core with one clocked memory; `-GBTB_BITS`/`-GBTB_TAG` shrink the target buffer |
| `spike/cosim.cpp` | The comparison; every accepted difference is counted and printed with its reason |
| `spike/dspref.h` | Model of the DSP instructions and the hardware loop |
| `spike/core.h` | ISA string, CSR lists, accepted differences |
| `spike/gen.h` | Program generator: DSP instructions with values at the limits, pointers at any alignment, hardware loops with any last instruction, compressed code, misaligned accesses, atomics, traps, CSR accesses, interrupt windows, encodings that do not exist, self-modifying code with `FENCE.I` |
| `spike/ref.h` | Spike as a library |
| `spike/plant.py`, `spike/plant.sh` | Planted bugs: a list of errors, each switched on alone; the comparison has to find it |

Needed: Spike `7d673bd` built from source (`$S` source, `$B` build directory).

```bash
verif/spike/run.sh   $S $B $W/spike <first seed> <seeds> <instructions per seed>
verif/spike/plant.sh $S $B $W/plant <parallel jobs>
```

## Comparison with the first QDSP

`oldcore/` runs the nine DSP instructions of the first version on its RTL (commit `1b519b0` of this repository)
and on this RTL, and compares every register write and store.

```bash
verif/oldcore/run.sh $W/old <first seed> <programs>
```

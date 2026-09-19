# Naada

**DSP-class RV32IM core**. Part of the OR5 Labs AstraV core family.

[![CI](https://github.com/OR5-LABS/naada/actions/workflows/ci.yml/badge.svg)](https://github.com/OR5-LABS/naada/actions/workflows/ci.yml)

> **Status: research prototype.** It builds and passes its own self-checking simulations and the official riscv-tests suites listed under [ISA test results](#isa-test-results). It has not been through RISCOF architectural compliance testing, formal verification or silicon, and is not yet production-ready.

## Purpose

The family's signal-processing core: integer DSP with an architectural accumulator and saturation.

| | |
|---|---|
| ISA | RV32IM, plus the A and C extensions and the custom-0/custom-1 DSP instructions. **No CSRs (no Zicsr) and no traps** — see [Known limitations](#known-limitations). |
| Specialty | Multiply-accumulate with saturation for DSP loops. |
| License | MIT |

## Microarchitecture

- Two-phase in-order pipeline: IF, then a combined decode/execute/memory/writeback stage.
- Dedicated signed 32-bit accumulator with sticky saturation, driven by custom-0 instructions.
- Multi-cycle M-extension ops stall via a busy handshake.
- Misaligned loads and stores complete in hardware as two aligned beats; no exception is raised.

## Build and test

Requirements: Icarus Verilog 12, Python 3 and a RISC-V GCC. Scripts look for `riscv-none-elf-gcc` on `PATH`, or in the directory given by `RISCV_TC`. On Ubuntu, `gcc-riscv64-unknown-elf` works once aliased to the `riscv-none-elf-` prefix (see `.github/workflows/ci.yml`).

```bash
./run_tests.sh             # run every test and compare with tests/expected.txt
./run_tests.sh --baseline  # re-record the baseline after an intended change
./run_isa.sh               # official riscv-tests: rv32ui + rv32um (+ the rv32mi skip list)
./run_isa.sh rv32ua rv32uc # the A and C suites the datapath also implements
```

`run_tests.sh` compares each script's exit code and PASS/FAIL verdict counts with the recorded baseline, because most testbenches end with `$finish` and exit 0 even on failure. Each test script also checks the testbench verdict itself and exits non-zero on a FAIL, TIMEOUT or missing verdict. `run_debug.sh` contains a deliberate negative control: it fails unless the healthy run passes **and** the control run fails, so its baseline contains expected FAIL lines.

## Test status

Recorded in an Ubuntu 24.04 container (Icarus Verilog 12, GCC 13.2 for RISC-V) on 20 September 2026.

| Script | Exit | PASS lines | FAIL lines | Result |
|---|---|---|---|---|
| `build.sh` | 0 | 1 | 0 | Pass (DSP/RV32IM smoke) |
| `run_acs.sh` | 0 | 1 | 0 | Pass (Viterbi ACS directed test) |
| `run_debug.sh` | 0 | 2 | 2 | Pass (debug flow, bus-quiet-while-halted check, and a negative control that must fail) |
| `run_isa.sh` | 0 | 50 | 0 | Pass (official riscv-tests, see below) |
| `run_rvfi.sh` | 0 | 1 | 0 | Pass (RVFI invariants over the smoke program) |

## ISA test results

Official [riscv-tests](https://github.com/riscv-software-src/riscv-tests) (commit `34e6b6d`, vendored unmodified in `third_party/riscv-tests/`) built with GCC 13.2 and run on the real `naada_core` through `isa/naada_isa_soc.sv`, same container and date as above:

| Suite | Passed | Failed | Skipped | Command |
|---|---|---|---|---|
| `rv32ui` | 42 | 0 | 0 | `./run_isa.sh` (default) |
| `rv32um` | 8 | 0 | 0 | `./run_isa.sh` (default) |
| `rv32mi` | 0 | 0 | 16 | `./run_isa.sh` (default) |
| `rv32ua` | 10 | 0 | 0 | `./run_isa.sh rv32ua rv32uc` |
| `rv32uc` | 1 | 0 | 0 | `./run_isa.sh rv32ua rv32uc` |

The default run reports `50 passed, 0 failed, 16 skipped (of 66)`; the A/C run reports `11 passed, 0 failed, 0 skipped (of 11)`.

All 16 `rv32mi` tests are **skipped, not dropped**: `run_isa.sh` prints each one with its reason. They all depend on machine-mode CSRs and a trap handler reached through `mtvec`, which Naada does not implement (`breakpoint`, `csr`, `illegal`, `instret_overflow`, `mcsr`, `pmpaddr`, `sbreak`, `scall`, `shamt`, `zicntr`), or they expect a misaligned-access exception that Naada never raises because it completes misaligned accesses in hardware (`lh-misaligned`, `lw-misaligned`, `sh-misaligned`, `sw-misaligned`, `ma_addr`, `ma_fetch`).

Because the tests link their code and data contiguously at `0x8000_0000`, `run_isa.sh` runs them on `isa/naada_isa_soc.sv` — the same `naada_core`, but with one unified RAM instead of the product SoC's split IMEM/DRAM map, and with the core's new `RESET_PC` parameter set to that base. `isa/env/` holds Naada's own bare-metal replacement for the upstream `env/p`, which needs the CSRs and trap handler Naada lacks.

## Fixed in this repository

- **Debug halt could issue bogus memory writes.** While the hart is parked in debug mode the abstract command hijacks register-file read port 1, so any address the datapath derives from `rs1` is meaningless — but the data-memory strobes were not suppressed while halted. Halting on the store beat of an `AMOADD.W` (or any AMO read-modify-write) made the core write to the hijacked address every other cycle for as long as it stayed parked, and the halting instruction's own write was issued even though the instruction did not retire. `rtl/naada_core.sv` now gates `dmem_we`/`dmem_re` with the same debug suppression as the register writeback, and freezes the misaligned/AMO beat sequencer while parked so the instruction resumes on the beat it was on. `tb/tb_naada_debug_mem.sv` (run by `run_debug.sh`) halts an `AMOADD.W` loop and a misaligned-store loop at 16 different phases each and fails if any data-memory write happens while `dbg_halted` is high; before the fix it flagged a bogus write in 11 of the 32 halts (all in the AMO phase); after it, none.

## Known limitations

- **No CSRs and no traps.** The core implements no control and status registers: `csrrw`/`csrrs`/`csrrc` and friends decode to a silent no-op that writes no destination register, and there is no `mtvec`, `mepc`, `mcause` or counter CSR. Nothing raises an exception either — `ecall`, `ebreak` (outside a `-DRISCV_DEBUG` build) and illegal encodings also execute as no-ops rather than trapping. This is why every `rv32mi` test is skipped, and why the core cannot run code that expects machine-mode software (interrupt handling, `mret`, PMP, timers).
- Misaligned loads and stores complete silently in hardware instead of raising an exception, so software cannot detect them.
- Custom DSP instructions need hand-written assembly or intrinsics.
- No riscv-arch-test (RISCOF) results, riscv-formal proofs, coverage data, FPGA timing closure or ASIC results are published yet. The RVFI testbench checks invariants over a simulation run; it is not a formal proof.

## Vendored dependencies

- Stateless datapath leaf cells from the AstraV-era Gandiva (ALU, multiply/divide, register file, immediate generator and related packages) are vendored in `shared/gandiva/rtl/`. They are an older snapshot and are **not** kept in sync with [OR5-LABS/gandiva](https://github.com/OR5-LABS/gandiva).
- Common test programs, linker script and `bin2hex.py` from the AstraV tree are vendored in `shared/sw/`.
- The official riscv-tests sources needed by `run_isa.sh` are vendored unmodified in `third_party/riscv-tests/` (BSD 3-clause, see `third_party/riscv-tests/LICENSE` and the README next to it for what was taken and from which commit).

## Design notes

The original author notes are in [`docs/design-notes.md`](docs/design-notes.md). They have not been re-verified; where they disagree with this README, this README and the tests are authoritative.

## The AstraV family

See [or5.org](https://or5.org) and the other OR5-LABS repositories. Each core has a distinct role; pick the one whose purpose matches your workload.

## License

MIT. See [LICENSE](LICENSE).

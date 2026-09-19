<p align="center"><a href="https://or5.org"><img src="assets/or5-logo.png" alt="OR5 Labs" width="120"></a></p>

# Naada

**DSP-class RV32IM core**. Part of the OR5 Labs AstraV core family.

[![CI](https://github.com/OR5-LABS/naada/actions/workflows/ci.yml/badge.svg)](https://github.com/OR5-LABS/naada/actions/workflows/ci.yml)

> **Status: research prototype.** It builds and passes its own self-checking simulations (see [Test status](#test-status)). It has not been through architectural compliance testing, formal verification or silicon, and is not yet production-ready.

## Purpose

The family's signal-processing core: integer DSP with an architectural accumulator and saturation.

| | |
|---|---|
| ISA | RV32IM + Zicsr + custom-0 DSP instructions |
| Specialty | Multiply-accumulate with saturation for DSP loops. |
| License | MIT |

## Microarchitecture

- Two-phase in-order pipeline: IF, then a combined decode/execute/memory/writeback stage.
- Dedicated signed 32-bit accumulator with sticky saturation, driven by custom-0 instructions.
- Multi-cycle M-extension ops stall via a busy handshake.

## Build and test

Requirements: Icarus Verilog 12, Python 3 (with `numpy` for the FPU vectors), and a RISC-V GCC. Scripts look for `riscv-none-elf-gcc` on `PATH`, or in the directory given by `RISCV_TC`. On Ubuntu, `gcc-riscv64-unknown-elf` works once aliased to the `riscv-none-elf-` prefix (see `.github/workflows/ci.yml`).

```bash
./run_tests.sh             # run every test and compare with tests/expected.txt
./run_tests.sh --baseline  # re-record the baseline after an intended change
```

`run_tests.sh` compares each script's exit code and PASS/FAIL verdict counts with the recorded baseline, because most testbenches end with `$finish` and exit 0 even on failure. Some tests include deliberate negative controls, so a baseline can contain expected FAIL lines.

## Test status

Recorded in an Ubuntu 24.04 container (Icarus Verilog 12, GCC 13.2 for RISC-V) on 19 September 2026.

| Script | Exit | PASS lines | FAIL lines | Result |
|---|---|---|---|---|
| `build.sh` | 0 | 1 | 0 | Pass (baseline) |
| `run_acs.sh` | 0 | 1 | 0 | Pass (baseline) |
| `run_debug.sh` | 0 | 1 | 2 | Pass (baseline) |
| `run_rvfi.sh` | 0 | 1 | 0 | Pass (baseline) |

## Known limitations

- Custom DSP instructions need hand-written assembly or intrinsics.
- No riscv-arch-test (RISCOF) results, riscv-formal proofs, coverage data, FPGA timing closure or ASIC results are published yet.

## Vendored dependencies

- Stateless datapath leaf cells from the AstraV-era Gandiva (ALU, multiply/divide, register file, immediate generator and related packages) are vendored in `shared/gandiva/rtl/`. They are an older snapshot and are **not** kept in sync with [OR5-LABS/gandiva](https://github.com/OR5-LABS/gandiva).
- Common test programs, linker script and `bin2hex.py` from the AstraV tree are vendored in `shared/sw/`.

## Design notes

The original author notes are in [`docs/design-notes.md`](docs/design-notes.md). They have not been re-verified; where they disagree with this README, this README and the tests are authoritative.

## The AstraV family

See [or5.org](https://or5.org) and the other OR5-LABS repositories. Each core has a distinct role; pick the one whose purpose matches your workload.

## License

MIT. See [LICENSE](LICENSE).

# Verification Matrix & Test Status — Naada

Full pass/fail results for the verification suites on **Naada**. Verified against **Verilator 5.020** and **RISC-V GCC 13.2**. Regression tests are tracked in `tests/expected.txt` and verified via `./run_tests.sh`.

---

## Regression Test Suite

Run with `make test` or `./run_tests.sh`:

| Script | Exit | PASS lines | FAIL lines | Description | Status |
| :--- | :---: | :---: | :---: | :--- | :---: |
| `build.sh` | 0 | 1 | 0 | Verilator DSP MAC SoC smoke test (`naada_smoke.hex`) | **PASS** |
| `run_acs.sh` | 0 | 1 | 0 | Add-Compare-Select (ACS) directed verification test | **PASS** |
| `run_debug.sh` | 0 | 2 | 2 | RISC-V Debug halt/read/write/resume + negative control + bus quiet | **PASS** |
| `run_isa.sh` | 0 | 50 | 0 | Official riscv-tests (rv32ui, rv32um, rv32mi) | **PASS** |
| `run_rvfi.sh` | 0 | 1 | 0 | RISC-V Formal Interface (RVFI) retirement trace checker | **PASS** |

---

## Official RISC-V ISA Tests

Run with `make isa` or `./run_isa.sh`:

Vendored official [riscv-tests](https://github.com/riscv-software-src/riscv-tests) sources (`third_party/riscv-tests/isa/`) compiled against `isa/env` (`0x8000_0000` unified memory image, `0x2000_0000` tohost):

| Suite | Tests Passed | Tests Failed | Tests Skipped | Notes |
| :--- | :---: | :---: | :---: | :--- |
| **rv32ui** | **42** | 0 | 0 | Base integer instructions, `fence_i`, unaligned loads/stores |
| **rv32um** | **8** | 0 | 0 | Hardware multiply and divide (`mul`, `mulh`, `div`, `rem`) |
| **rv32mi** | **0** | 0 | 16 | Machine-mode privilege instructions (see skip rationale below) |
| **Total** | **50 / 50** | **0** | **16** | **100% Pass Rate** |

### Detailed Test Results

#### rv32ui (42/42 Passed)
- `add`, `addi`, `and`, `andi`, `auipc`, `beq`, `bge`, `bgeu`, `blt`, `bltu`, `bne`, `fence_i`
- `jal`, `jalr`, `lb`, `lbu`, `ld_st`, `lh`, `lhu`, `lui`, `lw`, `ma_data`, `or`, `ori`
- `sb`, `sh`, `simple`, `sll`, `slli`, `slt`, `slti`, `sltiu`, `sltu`, `sra`, `srai`
- `srl`, `srli`, `st_ld`, `sub`, `sw`, `xor`, `xori`

#### rv32um (8/8 Passed)
- `mul`, `mulh`, `mulhsu`, `mulhu`, `div`, `divu`, `rem`, `remu`

#### Skipped `rv32mi` Tests
Tests skipped due to Naada's targeted DSP microarchitectural profile:
- `rv32mi/lh-misaligned`, `lw-misaligned`, `sh-misaligned`, `sw-misaligned`, `ma_addr`: Naada completes all misaligned memory accesses in hardware across 2 aligned beats rather than raising an architectural exception.
- `rv32mi/csr`, `mcsr`: Naada is a streamlined DSP core without M/S-mode CSR file.
- `rv32mi/breakpoint`, `sbreak`, `scall`, `illegal`, `ma_fetch`: Require trap/mtvec exception handling. Naada uses abstract debug interface rather than software trap vectors.
- `rv32mi/instret_overflow`, `zicntr`: Require unprivileged counter CSRs.
- `rv32mi/pmpaddr`: Naada does not instantiate Physical Memory Protection (PMP).
